import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';

import 'package:collection/collection.dart' show mergeSort;
import 'package:crypto/crypto.dart';
import 'package:dartchess/dartchess.dart' show Side;

import '../../chess/fen.dart';
import '../../chess/opening_index.dart';
import '../../chess/pgn/chapter.dart' show readOffThreadFrom;
import '../../chess/pgn/collection_player.dart'
    show collectionPlayer, playerCounts;
import '../../chess/pgn/game_text.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/pgn_reader.dart';
import '../../chess/pgn/shown_names.dart';
import '../../chess/players/master_names.dart';
import '../../chess/players/player.dart';
import '../../chess/tactics/game_ids.dart';
import '../../storage/document_ref.dart';
import 'master_player_games.dart' show MasterRecord;

final class PlayerGame {
  const PlayerGame({
    required this.file,
    required this.index,
    required this.text,
  });
  final DocumentRef file;
  final int index;
  final String text;
}

final class AnalyzedGame {
  const AnalyzedGame(this.source, this.tags, this.side, this.result);
  final PlayerGame source;
  final List<PgnHeader> tags;
  final Side side;
  final String result;
  String tag(String key) => tagValue(tags, key) ?? '';
  String get title => '${tag('White')} – ${tag('Black')}';
  String get date => tag('UTCDate').isEmpty ? tag('Date') : tag('UTCDate');

  /// When it was played, to be compared: unknown days and months are the
  /// earliest they can be.
  String get played => date.replaceAll('?', '0');
  String get search =>
      '$title $date ${tag('Event')} ${tag('ECO')} ${tag('Opening')}'
          .toLowerCase();
}

final class PlayerPosition {
  PlayerPosition({
    required this.fen,
    required this.side,
    required this.line,
    required this.ply,
    this.start = Fen.initial,
  });
  final Fen fen;
  final Side side;

  /// The moves from [start], the position the game they were first seen in
  /// began at, to [fen].
  final List<String> line;
  final Fen start;
  final int ply;
  final Set<int> _games = {};
  final Map<String, int> _moves = {};
  int _wins = 0, _draws = 0, _losses = 0, _unknown = 0;

  Set<int> get games => UnmodifiableSetView(_games);
  Map<String, int> get moves => UnmodifiableMapView(_moves);
  int get wins => _wins;
  int get draws => _draws;
  int get losses => _losses;
  int get unknown => _unknown;
  int get count => _games.length;

  /// Each game contributes once, from the player's side. Both corpus
  /// construction and filtered statistics use this same scoring rule.
  void addGame(int index, String result, {String? move}) {
    if (!_games.add(index)) return;
    if (move != null) _moves.update(move, (n) => n + 1, ifAbsent: () => 1);
    if (result == '1/2-1/2') {
      _draws++;
    } else if (result == (side == Side.white ? '1-0' : '0-1')) {
      _wins++;
    } else if (result == (side == Side.white ? '0-1' : '1-0')) {
      _losses++;
    } else {
      _unknown++;
    }
  }

  /// This position over the games of [corpus] in [kept] alone.
  PlayerPosition among(Set<int> kept, List<AnalyzedGame> corpus) {
    final only = PlayerPosition(
      fen: fen,
      side: side,
      line: line,
      ply: ply,
      start: start,
    );
    for (final index in _games) {
      if (kept.contains(index)) only.addGame(index, corpus[index].result);
    }
    return only;
  }

  double? get score => wins + draws + losses == 0
      ? null
      : (wins + draws / 2) / (wins + draws + losses);
  String get key => '${side.name}:${fen.position}';

  /// Plies counted from White's move of the start's move number, so a game
  /// set up with Black to move reads `1... e5 2. Nf3`.
  int get _firstPly => (start.fullMove - 1) * 2 + (start.whiteToMove ? 0 : 1);

  /// The moves here as the lists write them, `1.e4 c5 2.Nf3`, then the same
  /// with fewer and fewer in the middle, for a column with less room: the
  /// first ones say which opening it is, the last ones where in it.
  List<String> get shortLabels {
    String moves(int from, int to) => [
      for (final (i, move) in line.indexed.take(to).skip(from))
        switch (_firstPly + i) {
          final ply when ply.isEven => '${ply ~/ 2 + 1}.$move',
          final ply when i == from => '${ply ~/ 2 + 1}...$move',
          _ => move,
        },
    ].join(' ');
    if (line.isEmpty) return const [];
    return [
      moves(0, line.length),
      for (final head in [_openingPlies, 1])
        for (var from = head + 1; from < line.length; from++)
          '${moves(0, head)} … ${moves(from, line.length)}',
    ];
  }

  /// How many of the first moves say which opening it is.
  static const _openingPlies = 3;

  String get label {
    if (line.isEmpty) return 'Starting position';
    final first = _firstPly;
    return [
      for (final (i, move) in line.indexed)
        switch (first + i) {
          final ply when ply.isEven => '${ply ~/ 2 + 1}. $move',
          final ply when i == 0 => '${ply ~/ 2 + 1}... $move',
          _ => move,
        },
    ].join(' ');
  }
}

/// The linked files in which nobody is the player, and who is in them: those
/// whose name could be the player's first, then whoever is in most games.
/// [names] is empty when every file names them.
typedef Strangers = ({List<String> files, List<(String, int)> names});

final class PlayerCorpus {
  PlayerCorpus(
    this.games,
    this.positions,
    this.openings, {
    required this.unmatched,
    required this.unread,
    this.strangers = (files: const [], names: const []),
  }) : _byKey = {for (final at in positions) at.key: at};
  final List<AnalyzedGame> games;
  final OpeningIndex openings;
  final List<PlayerPosition> positions;
  final int unmatched, unread;

  /// Whose games the files that do not name the player hold: one of these is
  /// the name the player goes by there.
  final Strangers strangers;

  final Map<String, PlayerPosition> _byKey;

  /// What the people of the games are called in their lists.
  late final names = PlayerNames([
    for (final game in games) ...[game.tag('White'), game.tag('Black')],
  ]);

  /// Where their games with [side] came to [fen], or null when none did.
  PlayerPosition? at(Fen fen, Side side) =>
      _byKey['${side.name}:${fen.position}'];
}

/// What FIDE IDs say of a player: the ones that are theirs, and in their
/// master games file the names chosen there that carry none.
final class PlayerIds {
  const PlayerIds({
    this.fide = const {},
    this.masterFile,
    this.unnumbered = const {},
  });

  factory PlayerIds.of(Player player) => PlayerIds(
    fide: {
      ?fideIdOf(player.fields['fide_id']),
      for (final name in player.masterNames) ?name.fide,
    },
    masterFile: player.masterFile,
    unnumbered: {
      for (final (:name, :fide) in player.masterNames)
        if (fide == null) name.trim().toLowerCase(),
    },
  );

  final Set<int> fide;
  final String? masterFile;
  final Set<String> unnumbered;
}

Future<PlayerCorpus> analyzePlayerGames(Player player, List<PlayerGame> games) {
  final ids = PlayerIds.of(player);
  final names = player.names
      .map((s) => s.trim().toLowerCase())
      .where((s) => s.isNotEmpty)
      .toSet();
  if (games.fold<int>(0, (n, g) => n + g.text.length) < readOffThreadFrom) {
    return Future.value(buildPlayerCorpus(names, games, ids: ids));
  }
  return Isolate.run(() => buildPlayerCorpus(names, games, ids: ids));
}

/// Count each game once at a position, even after repetition or transposition.
/// Unmatched identities are excluded, never attributed to both colours.
PlayerCorpus buildPlayerCorpus(
  Set<String> names,
  List<PlayerGame> sources, {
  PlayerIds ids = const PlayerIds(),
}) {
  final read = <(AnalyzedGame, GameTree, String?)>[];
  final seen = <String>{};
  final known = <String, _NamesOf>{};
  final others = _Others(names, ids);
  var unmatched = 0, unread = 0;
  for (final source in sources) {
    final game = readGame(source.text);
    final tree = game.tree;
    if (tree == null || tree.isEmpty || !isStandardChess(game.tags)) {
      unread++;
      continue;
    }
    final side = _sideOf(
      game.tags,
      source.file,
      known[source.file.path] ??= _NamesOf(names, [
        for (final other in sources)
          if (other.file.path == source.file.path) other,
      ]),
      ids,
    );
    if (side == null) {
      unmatched++;
      others.add(source.file.path, game.tags);
      continue;
    }
    others.theirs.add(source.file.path);
    if (!seen.add(_identity(source, game.tags, tree))) continue;
    final end = game.terminator;
    final result = tagValue(game.tags, 'Result') ?? end ?? '*';
    read.add((AnalyzedGame(source, game.tags, side, result), tree, end));
  }
  // The newest first, as what they play now is what to prepare for; games
  // of one day, or of none, stay as their files have them.
  mergeSort(read, compare: (a, b) => b.$1.played.compareTo(a.$1.played));
  final positions = <String, PlayerPosition>{};
  final openings = OpeningIndexBuilder();
  for (final (index, (game, tree, terminator)) in read.indexed) {
    openings.add(tags: game.tags, tree: tree, terminator: terminator);
    final side = game.side;
    var fen = tree.rootFen;
    MoveNode? node = tree.children.firstOrNull;
    final line = <String>[];
    final visited = <String>{};
    for (var ply = 0; ply <= 40; ply++) {
      final key = '${side.name}:${fen.position}';
      if (visited.add(key)) {
        final at = positions.putIfAbsent(
          key,
          () => PlayerPosition(
            fen: fen,
            side: side,
            line: List.of(line),
            ply: ply,
            start: tree.rootFen,
          ),
        );
        at.addGame(index, game.result, move: node?.uci);
      }
      if (node == null) break;
      line.add(node.san);
      fen = node.fen;
      node = node.children.firstOrNull;
    }
  }
  return PlayerCorpus(
    [for (final (game, _, _) in read) game],
    positions.values.toList(),
    openings.build(),
    unmatched: unmatched,
    unread: unread,
    strangers: others.strangers,
  );
}

/// Who is in the games that are not the player's, a file at a time.
final class _Others {
  _Others(this._names, this._ids);

  final Set<String> _names;
  final PlayerIds _ids;

  /// The files that name the player in some game.
  final theirs = <String>{};
  final _files = <String, List<List<PgnHeader>>>{};

  void add(String path, List<PgnHeader> tags) =>
      (_files[path] ??= []).add(tags);

  Strangers get strangers {
    final files = [
      for (final path in _files.keys)
        if (!theirs.contains(path)) path,
    ];
    final counts = playerCounts([
      for (final path in files)
        for (final tags in _files[path]!)
          [
            // One with another FIDE ID is somebody else for certain.
            for (final colour in const ['White', 'Black'])
              if (_ids.fide.isEmpty ||
                  fideIdOf(tagValue(tags, '${colour}FideId')) == null)
                PgnTag(colour, tagValue(tags, colour) ?? ''),
          ],
    ]);
    final ranked = [
      for (final MapEntry(:key, :value) in counts.entries) (key, value),
    ];
    mergeSort(ranked, compare: (a, b) => _like(b.$1).compareTo(_like(a.$1)));
    return (files: files, names: ranked);
  }

  /// How far [written] could be the player: the name with an initial, then
  /// the same surname.
  int _like(String written) => _likes[written] ??= _names.fold(0, (best, name) {
    final like = matchName(name, written) != NameMatch.none
        ? 2
        : spellingOf(name, written).sameSurname
        ? 1
        : 0;
    return like > best ? like : best;
  });
  final _likes = <String, int>{};
}

/// What makes a game the same one in two files: its site's id, else its
/// players, day, round, result and moves.
String _identity(PlayerGame source, List<PgnHeader> tags, GameTree tree) {
  final id = gameIdIn(source.text);
  if (id.isNotEmpty) return id;
  final said = [
    for (final key in ['White', 'Black', 'Date', 'Round', 'Result'])
      tagValue(tags, key),
    // The same moves from another set-up position are another game.
    tree.rootFen.position,
    _moves(tree).join(' '),
  ].join('|');
  return sha256.convert(utf8.encode(said)).toString();
}

/// The names in one file that are the player's.
///
/// `Oskar Lindqvist` and `Lindqvist, Oskar` are one name. A file four games
/// in five of which could be theirs, as `Lindqvist,O` could, is their
/// collection, so that spelling is them there; elsewhere it may be a
/// namesake. So is the player of a file that is all one person's games and
/// has nobody by their name: it was added for them.
final class _NamesOf {
  _NamesOf(this.names, List<PlayerGame> games) {
    if (games.length < _collectionFrom) return;
    final headers = [for (final game in games) readHeaders(game.text)];
    bool like(String? name, NameMatch least) =>
        name != null && _likeness(name).index >= least.index;
    final theirs = headers.where(
      (tags) =>
          like(tagValue(tags, 'White'), NameMatch.possible) ||
          like(tagValue(tags, 'Black'), NameMatch.possible),
    );
    _least = theirs.length >= (games.length * 0.8).ceil()
        ? NameMatch.possible
        : NameMatch.exact;
    if (theirs.isEmpty) _owner = collectionPlayer(headers)?.toLowerCase();
  }

  /// The fewest games that say whose collection a file is.
  static const _collectionFrom = 5;

  final Set<String> names;
  NameMatch _least = NameMatch.exact;
  String? _owner;
  final _matches = <String, NameMatch>{};

  NameMatch _likeness(String written) =>
      _matches[written] ??= names.fold(NameMatch.none, (best, name) {
        final match = matchName(name, written);
        return match.index > best.index ? match : best;
      });

  bool have(String written) =>
      written.isNotEmpty &&
      (names.contains(written.toLowerCase()) ||
          _likeness(written).index >= _least.index ||
          written.toLowerCase() == _owner);
}

/// Which side the player had, or null when neither is them.
///
/// A FIDE ID in the headers decides: one of theirs is them whatever the
/// name, and another is not, however like them the name is. A side without
/// one is known by its name. Where both sides could be them, as when a file
/// gives their ID to both, the name more like theirs is, and White when
/// neither is.
Side? _sideOf(
  List<PgnHeader> tags,
  DocumentRef file,
  _NamesOf names,
  PlayerIds ids,
) {
  String nameOf(String colour) => tagValue(tags, colour)?.trim() ?? '';
  int claimOf(String colour) {
    final id = fideIdOf(tagValue(tags, '${colour}FideId'));
    if (id != null && ids.fide.isNotEmpty) return ids.fide.contains(id) ? 2 : 0;
    final name = nameOf(colour);
    return names.have(name) ||
            file.path == ids.masterFile &&
                ids.unnumbered.contains(name.toLowerCase())
        ? 1
        : 0;
  }

  final (white, black) = (claimOf('White'), claimOf('Black'));
  if (white == 0 && black == 0) return null;
  if (white != black) return white > black ? Side.white : Side.black;
  int likeness(String colour) => names._likeness(nameOf(colour)).index;
  return likeness('Black') > likeness('White') ? Side.black : Side.white;
}

Iterable<String> _moves(GameTree tree) sync* {
  MoveNode? node = tree.children.firstOrNull;
  while (node != null) {
    yield node.uci;
    node = node.children.firstOrNull;
  }
}
