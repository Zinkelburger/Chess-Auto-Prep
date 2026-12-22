import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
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

  /// The player's record with the file and the names in it.
  final Player player;

  /// How many games the file did not have before.
  final int added;
}

final class MasterGamesNotKept extends MasterAdded {
  const MasterGamesNotKept(this.sentence);
  final String sentence;
}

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
      fide: int.tryParse(player.text('fide_id').trim()),
    )) {
      case CorpusFailure(:final detail):
        return MasterNotFound(detail);
      case CorpusRead(value: []):
        return MasterNotFound(
          'No master games by ${names.join(' or ')}. Names used in PGN files '
          'and the FIDE ID are searched too; add them in Edit player.',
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

  /// Writes the games of [chosen] into [player]'s file and answers their
  /// record with it linked and the names it uses among theirs, for the
  /// caller to save. [linkedElsewhere] says whether another player has a
  /// file.
  Future<MasterAdded> keep(
    Player player,
    Iterable<MasterPerson> chosen, {
    required bool Function(String path) linkedElsewhere,
  }) async {
    final database = this.database;
    if (database == null) return const MasterGamesNotKept('No master games.');
    final keys = [for (final person in chosen) ...person.keys];
    final List<String> games;
    switch (await corpus.gamesOf(database, keys)) {
      case CorpusFailure(:final detail):
        return MasterGamesNotKept(detail);
      case CorpusRead(value: []):
        return const MasterGamesNotKept('No games could be read.');
      case CorpusRead(:final value):
        games = value;
    }
    final writing = _write(
      player,
      games,
      dropped: {...player.masterNames}..removeAll(keys),
      kept: keys.toSet(),
      linkedElsewhere: linkedElsewhere,
    );
    pending.watch(this, writing);
    switch (await writing) {
      case (:final String path, :final added, problem: null):
        final known = {for (final name in player.names) name.toLowerCase()};
        final next = player
            .withStrings('pgn_files', [path])
            .withStrings('aliases', [
              for (final key in keys)
                if (known.add(key.name.toLowerCase())) key.name,
            ])
            .edited({
              'master_games': {
                'file': path,
                'players': [
                  for (final (:name, :fide) in keys)
                    {'name': name, 'fide_id': ?fide},
                ],
              },
            });
        return MasterGamesKept(next, added: added);
      case (:final problem, added: _, path: _):
        return MasterGamesNotKept(
          failedWithDetail('Could not save the games.', problem ?? ''),
        );
    }
  }

  static const _attempts = 3;

  Future<({String path, int added, String? problem})> _write(
    Player player,
    List<String> games, {
    required Set<MasterName> dropped,
    required Set<MasterName> kept,
    required bool Function(String path) linkedElsewhere,
  }) async {
    var path = player.masterFile;
    try {
      for (var attempt = 1, n = 1; ; attempt++) {
        final at = path ?? _path(player, n);
        if (path == null && linkedElsewhere(at)) {
          n++;
          attempt--;
          continue;
        }
        final ref = DocumentRef(at);
        final (raced, added, problem) = await _writeOnce(
          ref,
          games,
          dropped,
          kept,
        );
        if (raced && attempt < _attempts) continue;
        return (path: at, added: added, problem: problem);
      }
    } on Object catch (error) {
      log.w('keep master games', error);
      return (path: path ?? '', added: 0, problem: '$error');
    }
  }

  String _path(Player player, int n) {
    final name = safeFileName(player.name, fallback: 'Player-${player.id}');
    return p.join(folder, '$name${n == 1 ? '' : ' ($n)'}.pgn');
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

  List<MasterName> get masterNames => switch (_master['players']) {
    final List<Object?> players => [
      for (final player in players)
        if (player case {'name': final String name})
          (
            name: name,
            fide: switch (player['fide_id']) {
              final int id => id,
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
      fide: int.tryParse(tagValue(game.tags, '${colour}FideId') ?? ''),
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
