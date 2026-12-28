import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:path/path.dart' as p;

import '../../chess/pgn/chapter.dart' show readOffThreadFrom;
import '../../chess/pgn/game_text.dart';
import '../../chess/pgn/game_tree.dart' show MoveNode;
import '../../chess/pgn/games_written.dart';
import '../../chess/pgn/pgn_reader.dart';
import '../../chess/players/master_names.dart';
import '../../chess/players/player.dart';
import '../../diagnostics/log.dart';
import '../../storage/disk_problems.dart';
import '../../storage/document_ref.dart';
import '../../storage/edit_scope.dart';
import '../../storage/master_corpus.dart';
import '../../storage/master_players.dart';
import '../../storage/pending_writes.dart';
import '../../storage/pgn_document_store.dart';
import '../../ui/file_names.dart';

/// Who a player could be in the master games.
sealed class MasterSearch {
  const MasterSearch();
}

final class MasterFound extends MasterSearch {
  const MasterFound(this.people, this.chosen);

  final List<MasterPerson> people;

  /// The ones to add unless the user says otherwise: those chosen last time,
  /// else those certain to be the player, else the only one there is.
  final Set<MasterPerson> chosen;
}

final class MasterNotFound extends MasterSearch {
  const MasterNotFound(this.sentence, {this.noDatabase = false});

  final String sentence;

  /// There are no master games on this computer to look in.
  final bool noDatabase;
}

/// What adding a player's master games came to.
sealed class MasterAdded {
  const MasterAdded();
}

final class MasterGamesKept extends MasterAdded {
  const MasterGamesKept(this.player, {required this.added});

  /// The player's record as saved, with the file linked and who is in it.
  final Player player;

  /// How many games the file did not have before.
  final int added;
}

final class MasterGamesNotKept extends MasterAdded {
  const MasterGamesNotKept(this.sentence);
  final String sentence;
}

/// Saves [next] over [expected]; what went wrong, or null when it is saved.
typedef SavePlayer =
    Future<String?> Function(Player next, {required Player expected});

/// A player's games from the master games database, kept as one PGN file of
/// theirs under `pgn_collections/master games/` and linked like any other
/// PGN file. Adding again brings the same file up to date: games it has stay
/// as they are, notes included, and those of a person no longer chosen go.
///
/// The record remembers the file and who was chosen (`master_games`), since
/// a name alone does not say which Smith was meant.
final class MasterPlayerGames {
  MasterPlayerGames({
    required this.corpus,
    required this.database,
    required this.documents,
    required this.folder,
    required this.pending,
  });

  final MasterCorpus corpus;

  /// `<support>/master_games.db`; null where there is none to keep.
  final String? database;
  final PgnDocumentStore documents;

  /// `Documents/pgn_collections/master games`.
  final String folder;
  final PendingWrites pending;

  /// Who [player] could be, by their name, the names they have in PGN files
  /// and their FIDE ID.
  Future<MasterSearch> find(Player player) async {
    const none = MasterNotFound(
      'There are no master games on this computer. Download TWIC or import a '
      'PGN in Databases.',
      noDatabase: true,
    );
    final database = this.database;
    if (database == null) return none;
    switch (await corpus.size(database)) {
      case CorpusFailure(:final detail):
        return MasterNotFound(detail);
      case CorpusRead(:final value) when value.games == 0:
        return none;
      case CorpusRead():
    }
    final names = [player.name, ...player.strings('aliases')];
    switch (await corpus.people(
      database,
      names,
      fide: fideIdOf(player.fields['fide_id']),
    )) {
      case CorpusFailure(:final detail):
        return MasterNotFound(detail);
      case CorpusRead(value: []):
        return MasterNotFound(
          [
            'No master games by ${names.join(' or ')}.',
            if (fideIdOf(player.fields['fide_id']) == null)
              'A FIDE ID is searched for too; add it in Edit player.',
          ].join(' '),
        );
      case CorpusRead(value: final people):
        return MasterFound(people, _chosenOf(player, people));
    }
  }

  static Set<MasterPerson> _chosenOf(Player player, List<MasterPerson> people) {
    final before = {for (final key in player.masterNames) key};
    final again = people.where((person) => person.keys.any(before.contains));
    if (again.isNotEmpty) return again.toSet();
    final certain = people.where((person) => person.match == NameMatch.exact);
    // Two people of one name: which is meant is the user's to say.
    if (certain.length == 1) return {certain.single};
    return people.length == 1 ? {people.single} : const {};
  }

  /// Writes the games of [chosen] into [player]'s file of them and links it,
  /// answering their record as it was saved. [linkedElsewhere] says whether
  /// another player has a file.
  ///
  /// The record says which file is theirs and whose games may be in it
  /// before any are written there. A save refused half way, or the app
  /// ending there, then leaves nothing the next try does not know: it goes on
  /// with the same file and takes out the games of whoever is no longer
  /// chosen. A file no record names is somebody else's, as one left by a
  /// removed player of the same name, and is never touched.
  Future<MasterAdded> keep(
    Player player,
    Iterable<MasterPerson> chosen, {
    required bool Function(String path) linkedElsewhere,
    required SavePlayer save,
  }) async {
    final database = this.database;
    if (database == null) return const MasterGamesNotKept('No master games.');
    final keys = {for (final person in chosen) ...person.keys};
    final List<String> games;
    switch (await corpus.gamesOf(database, keys.toList())) {
      case CorpusFailure(:final detail):
        return MasterGamesNotKept(detail);
      case CorpusRead(value: []):
        return const MasterGamesNotKept('No games could be read.');
      case CorpusRead(:final value):
        games = value;
    }
    var owner = player;
    for (var attempt = 1; ; attempt++) {
      final isNew = owner.masterFile == null;
      final path = owner.masterFile ?? await _freePath(player, linkedElsewhere);
      final claimed = {...player.masterNames, ...keys};
      if (isNew || !owner.masterNames.toSet().containsAll(claimed)) {
        final claim = owner.withMaster(path, claimed);
        if (await save(claim, expected: owner) case final problem?) {
          return MasterGamesNotKept(problem);
        }
        owner = claim;
      }
      final writing = _write(
        DocumentRef(path),
        games,
        isNew: isNew,
        dropped: claimed.difference(keys),
        kept: keys,
      );
      pending.watch(this, writing);
      final (:taken, :added, :problem) = await writing;
      if (taken) {
        // Whoever has it, the record must not go on calling it theirs.
        final freed = owner.edited({'master_games': null});
        if (await save(freed, expected: owner) case final problem?) {
          return MasterGamesNotKept(problem);
        }
        owner = freed;
        if (attempt < _attempts) continue;
      }
      if (problem != null) {
        return MasterGamesNotKept(
          failedWithDetail('Could not save the games.', problem),
        );
      }
      if (owner.files.contains(path) &&
          setEquals(owner.masterNames.toSet(), keys)) {
        return MasterGamesKept(owner, added: added);
      }
      final linked = owner.withStrings('pgn_files', [path]);
      final next = linked.withMaster(path, keys);
      if (await save(next, expected: owner) case final problem?) {
        return MasterGamesNotKept(problem);
      }
      return MasterGamesKept(next, added: added);
    }
  }

  static const _attempts = 3;
  static const _names = 100;

  /// The first name for [player]'s file that nothing has. It gives up on
  /// finding one after a while, as in a folder that cannot be read; creating
  /// the file then says what is wrong.
  Future<String> _freePath(
    Player player,
    bool Function(String path) linkedElsewhere,
  ) async {
    final name = safeFileName(player.name, fallback: 'Player-${player.id}');
    for (var n = 1; ; n++) {
      final path = p.join(folder, '$name${n == 1 ? '' : ' ($n)'}.pgn');
      if (n < _names && linkedElsewhere(path)) continue;
      final there = await documents.open(DocumentRef(path));
      if (there is Absent || n >= _names) return path;
    }
  }

  /// [games] into the file at [ref]. A new file [isNew] must not be there:
  /// one that is, is somebody else's and `taken`.
  Future<({bool taken, int added, String? problem})> _write(
    DocumentRef ref,
    List<String> games, {
    required bool isNew,
    required Set<MasterName> dropped,
    required Set<MasterName> kept,
  }) async {
    try {
      for (var attempt = 1; ; attempt++) {
        if (isNew) {
          return switch (await documents.create(ref, games.join('\n'))) {
            Created() => (taken: false, added: games.length, problem: null),
            Collision() => (
              taken: true,
              added: 0,
              problem: 'another file has the name',
            ),
            IoFailure(:final detail) => (
              taken: false,
              added: 0,
              problem: detail,
            ),
          };
        }
        final (raced, added, problem) = await _writeOnce(
          ref,
          games,
          dropped,
          kept,
        );
        if (raced && attempt < _attempts) continue;
        return (taken: false, added: added, problem: problem);
      }
    } on Object catch (error) {
      log.w('keep master games', error);
      return (taken: false, added: 0, problem: '$error');
    }
  }

  Future<(bool raced, int added, String? problem)> _writeOnce(
    DocumentRef ref,
    List<String> games,
    Set<MasterName> dropped,
    Set<MasterName> kept,
  ) async {
    switch (await documents.open(ref)) {
      case Unreadable(:final detail):
        return (false, 0, detail);
      case Opened(:final readOnly?):
        return (false, 0, readOnly);
      case Absent():
        return switch (await documents.create(ref, games.join('\n'))) {
          Created() => (false, games.length, null),
          Collision() => (true, 0, 'the file appeared while it was read'),
          IoFailure(:final detail) => (false, 0, detail),
        };
      case Opened(:final text, :final revision):
        final merged = await _merge(text, games, dropped, kept);
        if (merged == null) return (false, 0, null);
        return switch (await documents.save(
          ref,
          merged.text,
          expected: revision,
          scope: GamesRearranged(merged.arranged),
        )) {
          Saved() => (false, merged.added, null),
          Conflict() => (true, 0, 'the file changed while it was read'),
          SaveDidNotLand(:final detail) => (false, 0, detail),
        };
    }
  }
}

/// What a player's record says of their master games file; a value of
/// another type reads as none.
extension MasterRecord on Player {
  Map<Object?, Object?> get _master => switch (fields['master_games']) {
    final Map<Object?, Object?> map => map,
    _ => const {},
  };

  String? get masterFile => switch (_master['file']) {
    final String path when path.isNotEmpty => path,
    _ => null,
  };

  /// This player with [path] as their master games file, and in it the games
  /// of [people].
  Player withMaster(String path, Iterable<MasterName> people) => edited({
    'master_games': {
      'file': path,
      'players': [
        for (final (:name, :fide) in people) {'name': name, 'fide_id': ?fide},
      ],
    },
  });

  List<MasterName> get masterNames => switch (_master['players']) {
    final List<Object?> players => [
      for (final player in players)
        if (player case {'name': final String name})
          (
            name: name,
            fide: switch (player['fide_id']) {
              final int id => fideIdOf(id),
              _ => null,
            },
          ),
    ],
    _ => const [],
  };
}

typedef MergedGames = ({String text, GamesArranged arranged, int added});

Future<MergedGames?> _merge(
  String file,
  List<String> games,
  Set<MasterName> dropped,
  Set<MasterName> kept,
) => file.length < readOffThreadFrom
    ? Future.value(mergedMasterGames(file, games, dropped: dropped, kept: kept))
    : Isolate.run(
        () => mergedMasterGames(file, games, dropped: dropped, kept: kept),
      );

/// [file] with the [games] it does not have before those it does, as they
/// are the later ones and a file starts with its newest, and without the
/// games of a [dropped] player that none of [kept] played; null when
/// that changes nothing. A game the file has is known by its players, date,
/// round, result and moves, so one with notes in it is left alone.
MergedGames? mergedMasterGames(
  String file,
  List<String> games, {
  Set<MasterName> dropped = const {},
  Set<MasterName> kept = const {},
}) {
  final (:preamble, games: spans) = splitChapterText(file);
  final fresh = {for (final game in games) game.trimRight()};
  final had = <String>{};
  final order = <int>[];
  final there = StringBuffer();
  for (final (index, span) in spans.indexed) {
    if (dropped.isNotEmpty) {
      final players = _playersOf(readGame(span.text));
      if (players.any(dropped.contains) && !players.any(kept.contains)) {
        continue;
      }
    }
    // Only a game changed since it was added needs reading to be known.
    if (!fresh.remove(span.text)) had.add(_identityOf(readGame(span.text)));
    order.add(index);
    there
      ..write(span.text)
      ..write(span.trailer.contains('\n\n') ? span.trailer : '\n\n');
  }
  final added = [
    for (final text in fresh)
      if (had.add(_identityOf(readGame(text)))) text,
  ];
  if (added.isEmpty && order.length == spans.length) return null;
  final text = [
    preamble,
    for (final game in added) '$game\n\n',
    there,
  ].join().trimRight();
  return (
    text: '$text\n',
    arranged: GamesArranged(
      order: [for (final _ in added) null, ...order],
      before: spans.length,
    ),
    added: added.length,
  );
}

List<MasterName> _playersOf(GameRead game) => [
  for (final colour in const ['White', 'Black'])
    (
      name: tagValue(game.tags, colour) ?? '',
      fide: fideIdOf(tagValue(game.tags, '${colour}FideId')),
    ),
];

String _identityOf(GameRead game) {
  final moves = <String>[];
  MoveNode? node = game.tree?.children.firstOrNull;
  while (node != null) {
    moves.add(node.uci);
    node = node.children.firstOrNull;
  }
  return sha256
      .convert(
        utf8.encode(
          [
            for (final key in const [
              'White',
              'Black',
              'Date',
              'Round',
              'Result',
            ])
              tagValue(game.tags, key) ?? '',
            moves.join(' '),
          ].join('\n'),
        ),
      )
      .toString();
}
