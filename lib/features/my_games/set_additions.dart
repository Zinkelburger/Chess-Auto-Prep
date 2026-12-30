import 'dart:convert';

import 'package:dartchess/dartchess.dart' show Side;

import '../../chess/fen.dart';
import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/chapter_edit.dart';
import '../../chess/pgn/chapter_line.dart';
import '../../chess/pgn/game_text.dart';
import '../../chess/tactics/analyzed_games.dart';
import '../../chess/tactics/mined_set.dart';
import '../../chess/tactics/mining.dart';
import '../../chess/tactics/mistake_counts.dart';
import '../../chess/tactics/puzzle.dart';
import '../../chess/tactics/reviewed_game.dart';
import '../../diagnostics/log.dart';
import '../../storage/edit_scope.dart';
import '../../storage/pending_writes.dart';
import '../../storage/pgn_document_store.dart';
import '../../workspace/document/document_saver.dart' show DocumentSaver;
import '../../workspace/document/document_session.dart';
import 'tactics_set.dart';

/// What adding a reviewed game's puzzles came to.
sealed class Addition {
  const Addition();
}

/// The puzzles are on disk and the game is marked done. [added] leaves out
/// puzzles whose position the set already had.
final class Added extends Addition {
  const Added(this.added);

  final int added;
}

/// Publication was not confirmed; [reason] explains the retained retry.
final class NotAdded extends Addition {
  const NotAdded(this.reason);

  final String reason;
}

/// Adds mined puzzles to the tactics set, and says which games are done.
///
/// The set has one writer at a time. While it is the document in the
/// workspace — a puzzle is up — the session is that writer: the puzzles go
/// in through [DocumentSession.apply] and out through its saver, which the
/// addition waits for, so an attempt the solver is recording and the new
/// puzzles are one queue of saves and neither overwrites the other. While
/// it is not open, this writes it through the store against the revision it
/// read, reading again when the file changed before publication.
///
/// Accepted writes hold the session's document-access barrier through their
/// publication, so a concurrent open waits for the resulting file.
final class SetAdditions {
  SetAdditions({
    required this._documents,
    required this._session,
    required this._saver,
    required this._set,
    PendingWrites? pendingWrites,
  }) : pendingWrites = pendingWrites ?? PendingWrites();

  final PendingWrites pendingWrites;
  final _commands = <String, _MinedCheckpoint>{};
  final PgnDocumentStore _documents;
  final DocumentSession _session;
  final DocumentSaver _saver;
  final TacticsSet _set;

  /// How many times a write that lost a race with another writer is tried.
  static const _attempts = 3;

  /// The games already reviewed; null when the set cannot be read, which is
  /// no answer: mining then would mine again what was mined before.
  Future<Set<String>?> analyzed() async {
    return switch (await _documents.open(_set.ref)) {
      Absent() => const {},
      Opened(:final text) => _idsIn(
        (await readChapter(name: _set.ref.name, text: text)).preamble,
      ),
      Unreadable(:final detail) => _unreadable(detail),
    };
  }

  /// The positions the set has a puzzle of now.
  Future<Set<Fen>> positions() async {
    await _set.load();
    return {for (final puzzle in _set.puzzles) puzzle.fen};
  }

  /// Makes [games], by id, games no review has done, without the puzzles of
  /// the side each names. Answers why that is not on disk, or null.
  Future<String?> forget(Map<String, Side?> games) async {
    if (games.isEmpty) return null;
    final problem = await _set.forget(games);
    if (problem != null || !_set.isOpen) return problem;
    await _saver.flush();
    return _saver.settled ? null : 'the set could not be saved';
  }

  /// How many puzzles added since the set held [known] its filters hide.
  Future<int> hidden(Set<Fen> known) async {
    final added = (await positions()).difference(known);
    final listed = {for (final puzzle in _set.filteredQueue) puzzle.fen};
    return added.difference(listed).length;
  }

  /// An accepted checkpoint is retained until its caller consumes its receipt.
  /// This includes a registry retry that finished after its view went away.
  bool retained(String gameId) => _commands.containsKey(gameId);

  Future<Addition?> retry(String gameId) async {
    final command = _commands[gameId];
    return command == null ? null : _runInOrder(command);
  }

  void acknowledge(String gameId) {
    if (_commands[gameId]?.write.committed ?? false) _commands.remove(gameId);
  }

  /// Freezes this game's puzzles and its [counts] (null for a game that was
  /// not the user's to judge) before awaiting any read. The obligation and
  /// its count outlive the reviewing owner; retry performs no engine work.
  Future<Addition> add(
    String gameId,
    List<MinedPuzzle> puzzles, {
    MistakeCounts? counts,
  }) => _accept(gameId, _MinedCheckpoint(gameId, puzzles, counts));

  /// Adds what the user asked for by hand: [game]'s mistakes by one side,
  /// though the game is marked done, since that says nothing of the other
  /// side. Nor do the opponent's in a game of the user's, not [counted],
  /// mark it done. A position the set has is still not added twice.
  Future<Addition> addAsked(ReviewedMistakes game, {bool counted = true}) =>
      _accept(
        askedKey(game),
        _MinedCheckpoint(
          game.id,
          game.puzzles,
          counted ? game.counts : null,
          asked: true,
          marks: counted,
        ),
      );

  /// What [addAsked] keeps [game]'s checkpoint under, for [acknowledge].
  static String askedKey(ReviewedMistakes game) =>
      '${game.side.name} ${game.id}';

  /// Puts the mistakes a review marked in [games] into the puzzles, one
  /// write a game, as the review of the downloaded games does. [others] are
  /// the opponent's in a game of the user's: they become puzzles too, but
  /// are not counted as what the user did there. Answers how
  /// many puzzles were new, how many of those the list's filters hide, and
  /// what went wrong when a game was not saved.
  Future<({int added, int hidden, String? problem})> addReviewed(
    List<ReviewedMistakes> games, {
    Set<ReviewedMistakes> others = const {},
  }) async {
    var added = 0;
    final known = await positions();
    for (final game in games) {
      switch (await addAsked(game, counted: !others.contains(game))) {
        case Added(added: final more):
          added += more;
          acknowledge(askedKey(game));
        case NotAdded(:final reason):
          return (added: added, hidden: 0, problem: reason);
      }
    }
    return (added: added, hidden: await hidden(known), problem: null);
  }

  Future<Addition> _accept(String key, _MinedCheckpoint asked) {
    final command = _commands.putIfAbsent(key, () {
      final accepted = asked;
      accepted.write = pendingWrites.accept<Addition>(
        resource: this,
        label: 'Mined tactics set',
        work: () => _perform(accepted),
        problem: (result) => result is NotAdded ? result.reason : null,
        blocked: () => const NotAdded('An earlier game is not saved.'),
      );
      return accepted;
    });
    return _runInOrder(command);
  }

  /// Runs [command] after trying again every earlier game still unsaved,
  /// in the order they came: a game the caller no longer holds, such as one
  /// a new download left out of the queue, would otherwise block it for
  /// good. Stops at the first that still does not save, which blocks this.
  Future<Addition> _runInOrder(_MinedCheckpoint command) async {
    if (!command.write.committed) {
      final earlier = pendingWrites
          .unfinished(this)
          .takeWhile((entry) => entry != command.write);
      for (final entry in earlier) {
        await entry.run().then<void>((_) {}, onError: (Object _) {});
        if (!entry.committed) break;
      }
    }
    return command.write.run();
  }

  Future<Addition> _perform(_MinedCheckpoint command) async {
    try {
      return await _session.access.changing(_set.ref.path, () => _add(command));
    } on Object catch (error) {
      return NotAdded('$error');
    }
  }

  Future<Addition> _add(_MinedCheckpoint command) async {
    if (_set.isOpen) return _addInSession(command);
    for (var attempt = 1; attempt <= _attempts; attempt++) {
      final written = await _addOnDisk(command);
      if (written != null) {
        if (written is Added) await _set.load();
        return written;
      }
    }
    return const NotAdded('the set kept changing while it was written');
  }

  Future<Addition> _addInSession(_MinedCheckpoint command) async {
    if (command.applied && !_holds(_session.chapter!, command)) {
      command.applied = false;
    }
    if (!command.applied) {
      final refused = _session.apply((set) {
        final edit = _edit(set, command);
        if (edit is ChapterEdited) {
          command.remember(set, edit.chapter);
        }
        return edit;
      });
      if (refused != null) return NotAdded(refused);
      command.applied = true;
    }
    await _saver.flush();
    // A marker in a failed draft is not a completed checkpoint. In particular,
    // an unknown save acknowledgement must not discard unrelated editor words.
    if (!_saver.settled) return const NotAdded('the set could not be saved');
    final read = await _documents.open(_set.ref);
    if (read is! Opened) {
      return const NotAdded('the mined game could not be read');
    }
    final persisted = await readChapter(name: _set.ref.name, text: read.text);
    if (!_holds(persisted, command) || !command.matches(persisted)) {
      return const NotAdded(
        'the mined puzzles were changed or removed before their checkpoint was confirmed',
      );
    }
    return Added(command.added ?? 0);
  }

  /// Whether [set] has what [command] put in it: its game as done, or where
  /// it leaves that open its puzzles.
  static bool _holds(Chapter set, _MinedCheckpoint command) => command.marks
      ? _idsIn(set.preamble)?.contains(command.id) ?? false
      : command.matches(set);

  /// One attempt; null when the file changed before publication. Navigation
  /// cannot adopt an old read while this command owns the access barrier.
  Future<Addition?> _addOnDisk(_MinedCheckpoint command) async {
    final ref = _set.ref;
    switch (await _documents.open(ref)) {
      case Absent():
        final set = parseChapter(name: ref.name, text: '');
        final edit = _edit(set, command);
        if (edit is! ChapterEdited) return _notEdited(edit);
        command.remember(set, edit.chapter);
        return switch (await _documents.create(ref, command.text!)) {
          Created() => Added(command.added!),
          Collision() => null,
          IoFailure(:final detail) => NotAdded(detail),
        };
      case Opened(:final readOnly?):
        return NotAdded(readOnly);
      case Opened(:final text, :final revision):
        if (text == command.text && command.added != null) {
          return Added(command.added!);
        }
        final set = await readChapter(name: ref.name, text: text);
        if (_set.isOpen) return _addInSession(command);
        final done = _idsIn(set.preamble);
        if (done == null) {
          return const NotAdded('the analyzed-games line is unreadable');
        }
        if (isAnalyzed(done, command.id) || !command.marks) {
          // The file moved on since this checkpoint landed unconfirmed; its
          // own puzzles still in the set confirm it, as in the session.
          final landed = command.text != null && command.matches(set);
          if (landed) return Added(command.added!);
          if (!command.asked) {
            return command.text == null
                ? const Added(0)
                : const NotAdded(
                    'the set changed after an unconfirmed checkpoint',
                  );
          }
        }
        final edit = _edit(set, command);
        if (edit is! ChapterEdited) return _notEdited(edit);
        command.remember(set, edit.chapter);
        return switch (await _documents.save(
          ref,
          command.text!,
          expected: revision,
          scope: GamesRearranged(edit.games),
        )) {
          Saved() => Added(command.added!),
          Conflict() => null,
          SaveDidNotLand(:final detail) => NotAdded(detail),
        };
      case Unreadable(:final detail):
        return NotAdded(detail);
    }
  }

  static ChapterEdit _edit(Chapter set, _MinedCheckpoint command) {
    final gameId = command.id;
    final Set<String> done;
    try {
      done = {
        ...analyzedIn(set.preamble),
        if (command.marks && gameId.isNotEmpty) gameId,
      };
    } on FormatException catch (error) {
      return ChapterEditRefused('its analysed-games line: ${error.message}');
    }
    final counts = command.counts;
    return withMined(
      set,
      command.puzzles,
      analyzed: done,
      mistakes: {if (counts != null && gameId.isNotEmpty) gameId: counts},
    );
  }

  static Addition _notEdited(ChapterEdit edit) => switch (edit) {
    ChapterEditRefused(:final reason) => NotAdded(reason),
    _ => const Added(0),
  };

  static Set<String>? _idsIn(String preamble) {
    try {
      return analyzedIn(preamble);
    } on FormatException catch (error) {
      return _unreadable(error.message);
    }
  }

  static Set<String>? _unreadable(String detail) {
    log.w('read the analysed games of the tactics set', detail);
    return null;
  }
}

/// Frozen input and the one publication receipt still owed to the caller.
final class _MinedCheckpoint {
  _MinedCheckpoint(
    this.id,
    List<MinedPuzzle> puzzles,
    this.counts, {
    this.asked = false,
    this.marks = true,
  }) : puzzles = List.unmodifiable([
         for (final puzzle in puzzles)
           MinedPuzzle(
             fen: puzzle.fen,
             played: puzzle.played,
             kind: puzzle.kind,
             answer: List.unmodifiable(puzzle.answer),
             engineLine: List.unmodifiable(puzzle.engineLine),
             note: puzzle.note,
             right: puzzle.right,
             refutation: puzzle.refutation,
             game: puzzle.game,
           ),
       ]);

  final String id;
  final List<MinedPuzzle> puzzles;
  final MistakeCounts? counts;

  /// Asked for by hand, so the game being marked done does not stop it.
  final bool asked;

  /// Whether the game counts as reviewed with it.
  final bool marks;
  late final PendingObligation<Addition> write;
  String? text;
  int? added;
  bool applied = false;
  List<String> _appended = const [];

  void remember(Chapter before, Chapter after) {
    text = writeChapter(after);
    added = after.lines.length - before.lines.length;
    _appended = [
      for (final line in after.lines.skip(before.lines.length)) _proof(line),
    ];
  }

  /// Whether every puzzle this appended is in [persisted]. Each is ticked off
  /// against one game there ([List.remove] says whether it found one), so two
  /// alike need two games.
  bool matches(Chapter persisted) {
    final present = [for (final line in persisted.lines) _proof(line)];
    return _appended.every(present.remove);
  }

  /// Puzzle identity includes its source and solution, while review headers,
  /// comments and unrelated display metadata can change independently.
  static String _proof(ChapterLine line) => jsonEncode([
    for (final key in [
      'GameId',
      'FEN',
      'UserMove',
      'MistakeType',
      'OpponentBestResponse',
      'SolutionPv',
      'SourceMovetext',
    ])
      tagValue(line.tags, key),
    puzzleOf(line, 0)?.answer,
  ]);
}
