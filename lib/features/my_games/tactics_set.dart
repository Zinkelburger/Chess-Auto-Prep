import 'dart:math';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/chapter_edit.dart';
import '../../chess/pgn/chapter_line.dart';
import '../../chess/tactics/mined_set.dart' show withoutReviews;
import '../../chess/tactics/mistake_counts.dart';
import '../../chess/tactics/puzzle.dart';
import '../../chess/tactics/puzzle_edits.dart';
import '../../chess/tactics/puzzle_queue.dart';
import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/edit_scope.dart';
import '../../storage/pending_writes.dart';
import '../../storage/pgn_document_store.dart';
import '../../storage/settings_store.dart';
import '../../workspace/document/document_session.dart';
import '../../workspace/latest.dart';

/// Where the set's puzzles stand.
sealed class SetState {
  const SetState();
}

final class SetLoading extends SetState {
  const SetLoading();
}

/// No set file yet: nothing has been mined.
final class SetMissing extends SetState {
  const SetMissing();
}

/// The file is there and could not be read; [detail] is for the screen.
final class SetUnreadable extends SetState {
  const SetUnreadable(this.detail);

  final String detail;
}

final class SetReady extends SetState {
  const SetReady(this.puzzles);

  final List<Puzzle> puzzles;
}

/// The tactics set — `Documents/tactics_sets/Default.pgn`, one game per puzzle
/// — and which of its puzzles the filter lets through, in the order a session
/// plays them.
///
/// While the set is the document in the workspace, its puzzles are read from
/// the session, so a result written a moment ago is already in the list;
/// otherwise this reads the file itself. Either way the file has one reader
/// and one writer at a time, and the writer is the session.
final class TacticsSet extends ChangeNotifier {
  TacticsSet({
    required this._documents,
    required this._session,
    required this._settings,
    required this.ref,
    this.pendingWrites,
    this._now = DateTime.now,
    Random? random,
  }) : _random = random ?? Random() {
    _seed = _random.nextInt(_seeds);
    _session.addListener(_documentChanged);
    _settings.addListener(_settingsChanged);
  }

  /// What the app waits for at exit: a deletion written here, while the
  /// set is not the workspace's document.
  final PendingWrites? pendingWrites;
  final PgnDocumentStore _documents;
  final DocumentSession _session;
  final SettingsStore _settings;
  final DateTime Function() _now;
  final Random _random;

  /// The set's file.
  final ChapterRef ref;

  /// What Random order shuffles by. It stays for the set's life, so the
  /// attempt written after each puzzle does not shuffle the list again, and
  /// changes when Random is picked again, which is asking for a new order.
  int _seed = 0;
  static const _seeds = 1 << 32;

  SetState _state = const SetLoading();
  List<ChapterLine>? _readFrom;
  final _mistakes = ValueNotifier<Map<String, MistakeCounts>>(const {});
  ({
    List<Puzzle> puzzles,
    PuzzleFilter filter,
    DateTime day,
    int seed,
    Map<Fen, PuzzleStanding> held,
    List<Puzzle> queue,
  })?
  _queued;
  final _loads = Latest();
  bool _disposed = false;

  SetState get state => _state;

  List<Puzzle> get puzzles => switch (_state) {
    SetReady(:final puzzles) => puzzles,
    _ => const [],
  };

  String _query = '';
  String get query => _query;

  void search(String value) {
    if (_query == value) return;
    _query = value;
    notifyListeners();
  }

  /// Text search and filter controls describe the same playable scope.
  List<Puzzle> get queue => _query.isEmpty
      ? filteredQueue
      : filteredQueue.where((puzzle) => puzzle.matches(_query)).toList();

  /// What Play plays of [queue]: the puzzles not solved yet, or every one
  /// again once they all are.
  List<Puzzle> get toPlay {
    final open = [
      for (final puzzle in queue)
        if (standingOf(puzzle) != PuzzleStanding.solved) puzzle,
    ];
    return open.isEmpty ? queue : open;
  }

  /// Which part of the list [puzzle] is in: where it stands, or stood when
  /// the sitting under way began.
  PuzzleStanding standingOf(Puzzle puzzle) =>
      _held[puzzle.fen] ?? puzzle.stats.standing;

  /// Where the puzzles stood when a sitting began, so a solved one does not
  /// move down the list under the solver.
  Map<Fen, PuzzleStanding> _held = const {};

  /// Keeps the list in the order it has while [on]: a sitting is under way.
  void hold({required bool on}) {
    if (on == _held.isNotEmpty) return;
    _held = on
        ? {for (final puzzle in puzzles) puzzle.fen: puzzle.stats.standing}
        : const {};
    if (!on) notifyListeners();
  }

  PuzzleFilter get filter => _settings.value.puzzles;

  /// How many of the user's moves the review marked in each game it went
  /// through, by game id, as the set's heading keeps them — the one owner
  /// of the counts, which My games shows on its rows too. It changes with
  /// every read of the set, including an unsaved edit in the workspace.
  ValueListenable<Map<String, MistakeCounts>> get mistakes => _mistakes;

  /// [puzzle]'s own game as the file has it, or null when the set no longer
  /// holds it where the list saw it.
  String? textOf(Puzzle puzzle) {
    final lines = _readFrom;
    if (lines == null || puzzle.index >= lines.length) return null;
    final line = lines[puzzle.index];
    return puzzleOf(line, puzzle.index)?.fen == puzzle.fen ? line.text : null;
  }

  /// The puzzles a session plays, in its order. Worked out again only when
  /// the puzzles, the filter or the day changes.
  List<Puzzle> get filteredQueue {
    final now = _now();
    final day = DateTime(now.year, now.month, now.day);
    final memo = _queued;
    if (memo != null &&
        identical(memo.puzzles, puzzles) &&
        memo.filter == filter &&
        memo.day == day &&
        memo.seed == _seed &&
        identical(memo.held, _held)) {
      return memo.queue;
    }
    final queue = queueOf(
      puzzles,
      filter,
      today: day,
      seed: _seed,
      held: _held,
    );
    _queued = (
      puzzles: puzzles,
      filter: filter,
      day: day,
      seed: _seed,
      held: _held,
      queue: queue,
    );
    return queue;
  }

  /// The puzzles of the user's game [gameId], in the order they came up in
  /// it, whatever their date: but only of the kinds the filters let through,
  /// and not one the user hid with a single star while those are hidden.
  List<Puzzle> ofGame(String gameId) {
    if (gameId.isEmpty) return const [];
    final held = puzzles;
    if (!identical(_byGame.$1, held)) {
      final byGame = <String, List<Puzzle>>{};
      for (final puzzle in held) {
        (byGame[puzzle.gameId] ??= []).add(puzzle);
      }
      for (final game in byGame.values) {
        mergeSort(game, compare: (a, b) => a.moveNumber - b.moveNumber);
      }
      _byGame = (held, byGame);
    }
    return [
      for (final puzzle in _byGame.$2[gameId] ?? const <Puzzle>[])
        if (filter.kinds.contains(puzzle.kind) &&
            !(filter.hideOneStar && puzzle.stats.stars == 1))
          puzzle,
    ];
  }

  (List<Puzzle>, Map<String, List<Puzzle>>) _byGame = (const [], const {});

  /// The puzzle at [index] of the file, or null when there is none.
  Puzzle? at(int index) =>
      puzzles.where((puzzle) => puzzle.index == index).firstOrNull;

  /// Whether the workspace has the set open.
  bool get isOpen => _session.source == ref;

  /// Reads the file, unless the workspace has it open and it is read there.
  Future<void> load() async {
    if (isOpen) return _documentChanged();
    final ticket = _loads.begin();
    final read = await _documents.open(ref);
    if (ticket.overtaken || isOpen) return;
    switch (read) {
      case Opened(:final text):
        final chapter = await readChapter(name: ref.name, text: text, game: 0);
        if (ticket.overtaken || isOpen) return;
        _show(chapter);
      case Absent():
        _become(const SetMissing());
      case Unreadable(:final detail):
        log.w('read ${ref.path}', detail);
        _become(SetUnreadable(detail));
    }
  }

  /// Takes [puzzle] out of the set; the version replaced is kept with the
  /// file's backups, and its game stays reviewed, so it is not mined again.
  /// Answers why it was not taken out, or null.
  Future<String?> delete(Puzzle puzzle) => _change(
    (set) => deletePuzzle(set, index: puzzle.index, fen: puzzle.fen),
    absent: 'That puzzle is no longer in the set.',
  );

  /// Makes [games], by id, games no review has done, and takes out their
  /// puzzles for the side each names ([withoutReviews]). Answers why that
  /// did not happen, or null.
  Future<String?> forget(Map<String, Side?> games) =>
      _change((set) => withoutReviews(set, games));

  /// While the set is the workspace's document the session makes the edit
  /// and saves it; otherwise it is written here against the version read.
  Future<String?> _change(
    ChapterEdit Function(Chapter) edit, {
    String? absent,
  }) async {
    if (isOpen) return _session.apply(edit);
    try {
      final changing = _session.access.changing(
        ref.path,
        () => _changeOnDisk(edit, absent),
      );
      pendingWrites?.watch(this, changing);
      return await changing;
    } on Object catch (error) {
      log.w('take puzzles out of ${ref.path}', error);
      return '$error';
    }
  }

  Future<String?> _changeOnDisk(
    ChapterEdit Function(Chapter) edit,
    String? absent,
  ) async {
    final read = await _documents.open(ref);
    if (read is! Opened) return read is Unreadable ? read.detail : absent;
    if (read.readOnly case final reason?) return reason;
    final set = await readChapter(name: ref.name, text: read.text, game: 0);
    final edited = edit(set);
    if (edited is! ChapterEdited) {
      return edited is ChapterEditRefused ? edited.reason : null;
    }
    final saved = await _documents.save(
      ref,
      writeChapter(edited.chapter),
      expected: read.revision,
      scope: GamesRearranged(edited.games),
    );
    switch (saved) {
      case Saved():
        // A load that read the file before this write must not put the
        // puzzle back.
        _loads.cancel();
        if (!_disposed) _show(edited.chapter);
        return null;
      case Conflict():
        return 'The puzzles changed on disk. Try again.';
      case SaveDidNotLand(:final detail):
        log.w('take puzzles out of ${ref.path}', detail);
        return detail;
    }
  }

  /// Keeps [next] as the filter, for this list and the next launch.
  void setFilter(PuzzleFilter next) =>
      _settings.update(_settings.value.copyWith(puzzles: next));

  void _documentChanged() {
    if (!isOpen) return;
    final chapter = _session.chapter;
    if (chapter == null) return;
    _loads.cancel();
    _show(chapter);
  }

  void _show(Chapter set) {
    final lines = set.lines;
    // The same games again say nothing new, unless they could not be read in
    // between.
    if (identical(lines, _readFrom) && _state is SetReady) return;
    _readFrom = lines;
    _mistakes.value = mistakesIn(set.preamble);
    _become(SetReady(puzzlesOf(lines)));
  }

  void _become(SetState state) {
    _state = state;
    notifyListeners();
  }

  /// The filter lives in the settings, so a change to it is heard here.
  void _settingsChanged() {
    final was = _queued?.filter;
    if (was == filter) return;
    if (filter.random && !(was?.random ?? false)) {
      _seed = _random.nextInt(_seeds);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _loads.close();
    _session.removeListener(_documentChanged);
    _settings.removeListener(_settingsChanged);
    _mistakes.dispose();
    super.dispose();
  }
}
