// The master games database against the PGN Viewer's filter and a plain
// reading of the rules, over the same random games: the same rules keep the
// same games. And the explorer's two indexes, TWIC's `book` table and the
// one over an open file, against counting the games one by one. And a player's
// names: looking them up finds every name that is said to fit.
import 'dart:io';

import 'package:chess_auto_prep/chess/explorer_answer.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/chess/opening_index.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/main_line.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:chess_auto_prep/chess/players/master_names.dart';
import 'package:chess_auto_prep/storage/master_book.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_games_import.dart';
import 'package:chess_auto_prep/storage/master_players.dart';
import 'package:chess_auto_prep/storage/master_reads.dart';
import 'package:chess_auto_prep/storage/master_search.dart';
import 'package:dartchess/dartchess.dart' hide File;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../support/props.dart';

/// One game: the seed its moves are drawn from, how many, and its headers.
final class _Game {
  _Game(this.seed, this.plies, this.headers);

  final int seed;
  final int plies;
  final Map<String, String> headers;

  late final String text = () {
    final r = Rand(seed);
    Position at = Chess.initial;
    final out = StringBuffer();
    for (var ply = 0; ply < plies; ply++) {
      final move = _move(r, at, ply);
      if (move == null) break;
      final (next, san) = at.makeSan(move);
      out.write(ply.isEven ? '${ply ~/ 2 + 1}. $san ' : '$san ');
      if (r.chance(4)) out.write('{a note} ');
      if (r.chance(4)) {
        final (_, other) = at.makeSan(_moves(at).first);
        out.write('(${ply ~/ 2 + 1}${ply.isEven ? '.' : '...'} $other) ');
        // The move number a black move needs after a variation.
        if (ply.isEven) out.write('${ply ~/ 2 + 1}... ');
      }
      at = next;
    }
    return '${[for (final MapEntry(:key, :value) in headers.entries) PgnTag(key, value).text].join('\n')}'
        '\n\n$out${headers['Result']}\n';
  }();

  late final read = readGame(text);
  late final List<MoveNode> line = read.tree!.mainLine.toList();

  /// Shuffles of pieces beside a few pawn moves, so games transpose into
  /// one another and repeat positions; anything legal later on.
  static Move? _move(Rand r, Position at, int ply) {
    final all = _moves(at);
    if (all.isEmpty) return null;
    const known = [
      'e2e4', 'e7e5', 'd2d4', 'd7d5', 'g1f3', 'g8f6', 'b1c3', 'b8c6', //
      'f3g1', 'f6g8', 'c3b1', 'c6b8', 'f1c4', 'f8c5', 'e1g1', 'e8g8',
    ];
    final usual = [
      for (final move in all)
        if (known.contains(move.uci)) move,
    ];
    if (usual.isNotEmpty && r.chance(ply < 34 ? 88 : 20)) return r.pick(usual);
    final takes = [
      for (final move in all)
        if (move is NormalMove && at.board.pieceAt(move.to) != null) move,
    ];
    if (takes.isNotEmpty && r.chance(50)) return r.pick(takes);
    return r.pick(all);
  }

  static List<Move> _moves(Position at) => [
    for (final MapEntry(key: from, value: tos) in at.legalMoves.entries)
      for (final to in tos.squares)
        if (at.board.roleAt(from) == Role.pawn &&
            (to.rank == Rank.first || to.rank == Rank.eighth))
          NormalMove(from: from, to: to, promotion: Role.queen)
        else if (at.board.roleAt(from) == Role.king &&
            at.board.pieceAt(to)?.color == at.turn)
          NormalMove(from: from, to: Square(from + (to > from ? 2 : -2)))
        else
          NormalMove(from: from, to: to),
  ];

  @override
  String toString() => text;
}

const _names = [
  'Carlsen,M', 'Carlsen, Magnus', 'carlsen,m', 'Smith, J', 'Smith_J%', //
  'Élise', 'Ánand', 'O\'Brien', 'Smith', ' Padded, P ', '?', '',
];
const _pools = {
  'Event': ['World Cup', 'Club Rapid', 'Titled Tue', 'Wörld Blitz', '?', ''],
  'Site': ['Paris FRA', 'chess.com INT', 'Oslo NOR', 'lichess.org int ', '?'],
  'Date': [
    '2024.05.01', '2024.??.??', '????.??.??', '2023.12.31', '2023.1.5', //
    '2024', '', ' 2024.05.02',
  ],
  'Round': ['1', '10', '2.3', '3', '?', '-', ''],
  'White': _names,
  'Black': _names,
  'WhiteElo': ['2500', '2600', '999', '', ' 2650 ', '0'],
  'BlackElo': ['2500', '2600', '999', '', '2400'],
  'ECO': ['C41', 'B90', 'a00', '', 'C4'],
};

/// [g] with fewer moves or fewer headers.
Iterable<_Game> _smaller(_Game g) sync* {
  for (final plies in {1, g.plies ~/ 2, g.plies - 1}) {
    if (plies > 0 && plies < g.plies) yield _Game(g.seed, plies, g.headers);
  }
  for (final key in g.headers.keys) {
    if (key == 'Event' || key == 'Result') continue;
    yield _Game(g.seed, g.plies, {...g.headers}..remove(key));
  }
}

final _games = listOf(
  Generator(
    (r) => _Game(
      r.nextInt(1 << 30),
      r.chance(15) ? r.between(1, 3) : r.between(1, 60),
      {
        // Some games leave a header out.
        for (final MapEntry(:key, value: pool) in _pools.entries)
          if (key == 'Event' || !r.chance(12)) key: r.pick(pool),
        'Result': r.pick(const ['1-0', '0-1', '1/2-1/2']),
      },
    ),
  ),
  min: 1,
  max: 12,
);

const _values = {
  playerField: [
    'carlsen',
    'Carlsen,M',
    'smith;Élise',
    'é',
    '_',
    '%',
    'Padded, P',
    '; ',
    'S.*h',
    'n',
  ],
  'White': [
    'carlsen',
    'CARLSEN,M',
    'élise',
    'Smith_J%',
    'n',
    'Padded, P',
    '^S',
  ],
  'Black': ['Carlsen, Magnus', 'Smith', 'ánand', "O'B", r'\'],
  'Event': ['world', 'Wörld', 'rapid', 'M', 'World Cup', '2'],
  'Site': ['INT', 'paris fra', 'lichess.org int', 'P'],
  'Date': ['2024', '2024.05', '2024.05.01', '2023', '2023.12.31', '2025'],
  'Round': ['1', '2', '2.3', '10', 'x'],
  'Result': ['1-0', '1/2-1/2', '0-1', '1'],
  'ECO': ['C4', 'c41', 'B', 'A00', '['],
  'WhiteElo': ['2500', '25', '2600.0', '0', '^2[56]', '999'],
  'BlackElo': ['2400', '2500', '9', '1'],
  ratingField: ['2500', '2400', '1000', '0', '26'],
  gameTypeField: ['Classical', 'online', 'Rapid or blitz', 'i', 'C'],
  movesField: [
    '1.e4 e5 2.Nf3', 'e4 e5', 'Nf3 … Nc6', 'Nf3 Nf6 Ng1 Ng8', 'O-O', '0-0', //
    'Bc4 … O-O',
    'Nxe5',
    '10',
    '15',
    '2.5',
    '1',
    'e4 \$',
    'Q.*x',
    'd4 d5 ... Nc3',
    '1-0',
  ],
  materialField: ['QRRBBNN vs QRRBBNN', 'QRRBN vs QRRBN', 'x'],
  imbalanceField: ['N vs B', 'P vs', 'Q vs'],
  bishopsField: ['opposite colours', 'same colour', 'x'],
  castlingField: ['opposite sides', 'same side', 'both short', 'both long'],
};

final _rules = Generator<HeaderRule>((r) {
  final field = r.pick(_values.keys.toList());
  return HeaderRule(
    field: field,
    rule: r.pick(rulesOf(field)),
    value: r.pick(_values[field]!),
  );
});

final _filters = Generator<GameFilter>(
  (r) => GameFilter(
    rules: [
      for (var n = r.pick(const [1, 1, 1, 2, 3]); n > 0; n--) _rules.sample(r),
    ],
    any: r.nextBool(),
  ),
  shrinker: (f) sync* {
    if (f.rules.length > 1) {
      for (final rule in f.rules) {
        yield GameFilter(rules: [rule]);
      }
    }
  },
);

final _searches = Generator<(List<_Game>, List<GameFilter>)>(
  (r) => (_games.sample(r), [for (var i = 0; i < 25; i++) _filters.sample(r)]),
  shrinker: (c) sync* {
    if (c.$2.length > 1) {
      for (final filter in c.$2) {
        yield (c.$1, [filter]);
      }
    }
    for (final games in _games.shrink(c.$1)) {
      yield (games, c.$2);
    }
    for (final (i, game) in c.$1.indexed) {
      for (final smaller in _smaller(game)) {
        yield ([...c.$1]..[i] = smaller, c.$2);
      }
    }
    for (final filter in _filters.shrink(c.$2.first)) {
      yield (c.$1, [filter]);
    }
  },
);

/// What [rule] says of a game, read from the page rather than the code; null
/// for a rule this does not read (material and bishops).
bool? _plainly(HeaderRule rule, _Game game) {
  String of(String key) => (game.headers[key] ?? '').trim();
  final want = rule.value.trim();
  bool says(String have, String want, {bool date = false}) {
    final (a, b) = (have.toLowerCase(), want.toLowerCase());
    int against(String have) {
      final (x, y) = (num.tryParse(have), num.tryParse(want));
      return x != null && y != null ? x.compareTo(y) : have.compareTo(want);
    }

    final known = have.isNotEmpty && have[0] != '?';
    return switch (rule.rule) {
      FilterRule.contains => a.contains(b),
      FilterRule.excludes => !a.contains(b),
      FilterRule.equals => a == b,
      FilterRule.startsWith => a.startsWith(b),
      FilterRule.regex => _regex(want)?.hasMatch(have) ?? false,
      FilterRule.atLeast => known && against(have) >= 0,
      FilterRule.atMost =>
        known &&
            against(
                  date && have.length > want.length
                      ? have.substring(0, want.length)
                      : have,
                ) <=
                0,
    };
  }

  switch (rule.field) {
    case playerField:
      final names = rule.value.split(';').map((n) => n.trim());
      final asked = names.where((name) => name.isNotEmpty);
      bool one(String name) =>
          says(of('White'), name) || says(of('Black'), name);
      return rule.rule == FilterRule.excludes
          ? asked.every((n) => says(of('White'), n) && says(of('Black'), n))
          : asked.any(one);
    case ratingField:
      return says(of('WhiteElo'), want) && says(of('BlackElo'), want);
    case gameTypeField:
      final online = of('Site').toUpperCase().endsWith('INT');
      final fast = RegExp('rapid|blitz|titled', caseSensitive: false);
      return says(
        online
            ? 'Online'
            : fast.hasMatch(of('Event'))
            ? 'Rapid or blitz'
            : 'Classical',
        want,
      );
    case castlingField:
      String? side(int turn) => [
        for (final (ply, move) in game.line.indexed)
          if (ply % 2 == turn && move.san.startsWith('O-O'))
            move.san.startsWith('O-O-O') ? 'long' : 'short',
      ].firstOrNull;
      final (white, black) = (side(0), side(1));
      final both = white != null && black != null;
      final passes = switch (want) {
        'opposite sides' => both && white != black,
        'same side' => both && white == black,
        'both short' => white == 'short' && black == 'short',
        _ => white == 'long' && black == 'long',
      };
      return passes == (rule.rule == FilterRule.equals);
    case movesField:
      return _playsPlainly(rule, want, game);
    case materialField || imbalanceField || bishopsField:
      return null;
    default:
      return says(of(rule.field), want, date: rule.field == 'Date');
  }
}

bool _playsPlainly(HeaderRule rule, String want, _Game game) {
  final sans = [
    for (final move in game.line) move.san.replaceAll(RegExp('[+#]'), ''),
  ];
  final written = sans.join(' ');
  if (rule.rule == FilterRule.regex) {
    return _regex(want)?.hasMatch(written) ?? false;
  }
  if (rule.rule case FilterRule.atLeast || FilterRule.atMost) {
    final moves = (sans.length + 1) ~/ 2;
    final asked = num.tryParse(want);
    final order = asked == null
        ? '$moves'.compareTo(want)
        : moves.compareTo(asked);
    return rule.rule == FilterRule.atLeast ? order >= 0 : order <= 0;
  }
  // The sequence as a pattern over the moves written out: a gap is any
  // number of moves.
  final parts = want
      .replaceAll('0-0', 'O-O')
      .replaceAll(RegExp(r'(?<=^|\s)(…|\.\.\.)(?=\s|$)'), '|')
      .replaceAll(RegExp(r'(?<=^|\s)(\d+\.+|1-0(?=$))'), '')
      .split('|')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .map((part) => part.split(RegExp(r'\s+')).map(RegExp.escape).join(' '));
  if (parts.isEmpty) return rule.rule == FilterRule.excludes;
  final middle = parts.join(r'(?: \S+)* ');
  final pattern = switch (rule.rule) {
    FilterRule.contains || FilterRule.excludes => '(?:^| )$middle(?: |\$)',
    FilterRule.startsWith => '^$middle(?: |\$)',
    _ => '^$middle\$',
  };
  return RegExp(pattern).hasMatch(written) !=
      (rule.rule == FilterRule.excludes);
}

RegExp? _regex(String source) {
  try {
    return RegExp(source, caseSensitive: false);
  } on FormatException {
    return null;
  }
}

/// The games with every rule of [filter] kept, or any one.
bool? _keptPlainly(GameFilter filter, _Game game) {
  final said = [for (final rule in filter.rules) _plainly(rule, game)];
  if (said.contains(null)) return null;
  return filter.any ? said.contains(true) : !said.contains(false);
}

/// Every move the games play from [fen]'s position within [plies], with
/// the results of the games that play it. A game is counted once a move.
Map<String, List<int>> _counted(
  Iterable<_Game> games,
  Fen fen, {
  required int plies,
  bool firstVisitOnly = false,
}) {
  final counts = <String, List<int>>{};
  for (final game in games) {
    final played = <String>{};
    var at = Fen.initial;
    for (final move in game.line.take(plies)) {
      if (at.position == fen.position) {
        if (played.isEmpty || !firstVisitOnly) played.add(move.uci);
      }
      at = move.fen;
    }
    for (final uci in played) {
      final results = counts[uci] ??= [0, 0, 0];
      results[const [
        '1-0',
        '1/2-1/2',
        '0-1',
      ].indexOf(game.headers['Result']!)]++;
    }
  }
  return counts;
}

Map<String, List<int>> _answered(ExplorerAnswer answer) => {
  for (final move in answer.moves)
    move.uci: [move.white, move.draws, move.black],
};

bool _classical(_Game game) => _plainly(
  const HeaderRule(
    field: gameTypeField,
    rule: FilterRule.equals,
    value: 'Classical',
  ),
  game,
)!;

/// Each case writes a database, which waits its turn at a busy disk.
const _busyMachine = Timeout(Duration(minutes: 9));

void main() {
  late Directory folder;
  var files = 0;
  setUp(() => folder = Directory.systemTemp.createTempSync('cap-agree-'));
  tearDown(() => folder.deleteSync(recursive: true));

  /// The games imported as a PGN file; game i has id i + 1.
  String imported(List<_Game> games) {
    final n = files++;
    final source = p.join(folder.path, '$n.pgn');
    File(source).writeAsStringSync(games.map((g) => g.text).join('\n'));
    final path = p.join(folder.path, '$n.db');
    expect(importMasterPgn(path, source), (games.length, 0));
    return path;
  }

  forAll(
    'the database, the viewer and a plain reading keep the same games',
    _searches,
    (c) {
      final (games, filters) = c;
      final path = imported(games);
      final db = sqlite3.open(path);
      try {
        for (final filter in filters) {
          final query = GameQuery(MasterReads(db), filter);
          final stored = <int>{};
          query.walk((sql: '1', args: const []), stored.add);
          if (query.condition case (:final sql, :final args)?) {
            final asked = db.select('SELECT id FROM games WHERE $sql', args);
            expect({for (final row in asked) row['id']}, stored);
          }
          for (final (i, game) in games.indexed) {
            final viewer = filter.keeps(
              (name) => tagValue(game.read.tags, name),
              moves: mainLineSans(game.read.tree),
              shape: mainLineShape(game.read.tree),
            );
            final why =
                '${[for (final rule in filter.rules) '${rule.field} ${rule.rule.label} "${rule.value}"'].join(filter.any ? ' or ' : ' and ')}\n$game';
            expect(stored.contains(i + 1), viewer, reason: 'database: $why');
            expect(viewer, _keptPlainly(filter, game) ?? viewer, reason: why);
          }
        }
      } finally {
        db.close();
        Directory(folder.path).listSync().forEach((f) => f.deleteSync());
      }
    },
    runs: 60,
    // `WhiteElo is 2600.0` kept a 2600 in the database and not in a file.
    regressionSeeds: const [15],
    timeout: _busyMachine,
  );

  forAllAsync(
    'the explorer counts what the games play, once a game',
    _positions,
    (c) async {
      final (games, picks) = c;
      final path = imported(games);
      final index = OpeningIndex.of([for (final game in games) game.text]);
      final book = SqliteMasterBook(path);
      for (final (which, ply) in picks) {
        final line = games[which % games.length].line;
        final at = ply % (line.length + 1);
        final fen = at == 0 ? Fen.initial : line[at - 1].fen;
        expect(
          _answered(index.answer(fen)),
          _counted(games, fen, plies: indexedPlies, firstVisitOnly: true),
          reason: 'this file, after $at plies',
        );
        final classicalOnly = (which + ply).isOdd;
        final counted = [
          for (final game in games)
            if (!classicalOnly || _classical(game)) game,
        ];
        final found = await book.lookup(fen, classicalOnly: classicalOnly);
        final answer = (found as BookFound).answer;
        expect(
          _answered(answer),
          _counted(counted, fen, plies: bookPlies),
          reason: 'TWIC, after $at plies, classical only: $classicalOnly',
        );
        _checkListed(answer, games, counted, fen);
      }
      Directory(folder.path).listSync().forEach((f) => f.deleteSync());
    },
    runs: 25,
    timeout: _busyMachine,
  );

  forAllAsync(
    'a position finds the games the viewer finds there, and their moves',
    _positions,
    (c) async {
      final (games, picks) = c;
      final path = imported(games);
      const corpus = SqliteMasterCorpus();
      for (final (which, ply) in picks) {
        final line = games[which % games.length].line;
        final at = ply % (line.length + 1);
        final fen = at == 0 ? Fen.initial : line[at - 1].fen;
        // Beside a rule on the headers every other time.
        final rules = GameFilter(
          rules: [
            if ((which + ply).isOdd)
              const HeaderRule(field: 'Result', value: '1-0'),
          ],
        );
        final found = switch (await corpus.reaching(path, fen)) {
          CorpusRead(:final value) => value,
          CorpusFailure(:final detail) => fail(detail),
        };
        final here = {
          for (final (i, game) in games.indexed)
            if (game.read.tree!.mainLineTo(fen) case final to?)
              i + 1: to.indexes.length,
        };
        expect({
          for (final id in found.games.ids) id: found.games.plyIn(id),
        }, here);
        final kept = [
          for (final id in here.keys)
            if (rules.keeps((name) => games[id - 1].headers[name])) id,
        ];
        final filter = CorpusFilter(rules: rules);
        final page = await corpus.search(path, filter, among: found.games);
        final listed = (page as CorpusRead<CorpusPage>).value.games;
        expect([for (final game in listed) game.id]..sort(), kept);
        final count = await corpus.count(path, filter, among: found.games);
        final counted = (count as CorpusRead<CorpusCount>).value;
        expect(counted.games, kept.length);
        final played = _counted(
          [for (final id in kept) games[id - 1]],
          fen,
          plies: 1000,
          firstVisitOnly: true,
        );
        expect(_answered(counted.answer!), played);
        final answer = counted.answer!;
        expect(
          answer.whiteTotal + answer.drawTotal + answer.blackTotal,
          kept.length,
        );
        if (rules.isEmpty) expect(_answered(found.answer), played);
      }
      Directory(folder.path).listSync().forEach((f) => f.deleteSync());
    },
    runs: 25,
    timeout: _busyMachine,
  );

  forAll(
    'looking a player up finds every name that fits, and no other',
    _lookups,
    (c) {
      final (written, asked) = c;
      final path = p.join(folder.path, 'names.db');
      withMasterGames(path, (db) {
        db
          ..execute('BEGIN')
          ..execute('DELETE FROM games');
        for (final (i, name) in written.indexed) {
          db.execute(
            'INSERT INTO games (white, black, movetext) VALUES (?, ?, ?)',
            i.isEven ? [name, 'zz', ''] : ['zz', name, ''],
          );
        }
        db.execute('COMMIT');
        final found = {
          for (final person in masterPeople(db, [asked])) ...person.names,
        };
        for (final name in written) {
          final fits = matchName(asked, name);
          expect(
            found.contains(name),
            fits != NameMatch.none,
            reason: '"$name" is ${fits.name} for "$asked"',
          );
        }
      });
    },
    runs: 150,
    timeout: _busyMachine,
  );
}

/// Words that share letters, accents and apostrophes, so that names made of
/// them often fit.
const _nameWords = [
  "O'Donnell", 'ODonnell', 'O’Donnell', "D'Costa", 'dcosta', 'Müller', //
  'Muller', 'MUELLER', 'Øster', 'Oester', 'Aesir', 'Æsir', 'Şahin', 'sahin',
  "'t", 'Hart', 'van', 'Van', 'M', 'm', 'J', 'Jan', 'Ján', 'Conor', 'C', 'Co',
  'Đukić', 'Dukic', 'Łukasz', 'L', 'Жуков', 'жуков', 'İnan', 'ßan', 'Ssan', '王',
  'Þór', 'Thor', 'É', 'E', '`Ali', 'Ali', '',
];

final _writtenNames = Generator<String>((r) {
  String words(int n) => [
    for (var i = 0; i < n; i++) r.pick(_nameWords),
  ].join(r.pick(const [' ', ' ', '-', '. ', '‐']));
  final name = switch (r.nextInt(4)) {
    0 => words(r.between(1, 3)),
    1 => '${words(1)},${words(1)}',
    _ => '${words(r.between(1, 2))}, ${words(r.between(0, 2))}',
  };
  return r.chance(5) ? ' -$name ' : name;
});

final _lookups = Generator<(List<String>, String)>(
  (r) => (
    {for (var i = 0; i < 40; i++) _writtenNames.sample(r)}.toList(),
    _writtenNames.sample(r),
  ),
  shrinker: (c) sync* {
    if (c.$1.length > 1) {
      for (final name in c.$1) {
        yield ([name], c.$2);
      }
    }
  },
);

/// The games under TWIC's table: each once, each one that plays from here,
/// the strongest and the newest of them among them.
void _checkListed(
  ExplorerAnswer answer,
  List<_Game> games,
  List<_Game> counted,
  Fen fen,
) {
  final here = [
    for (final game in counted)
      if (_counted([game], fen, plies: bookPlies).isNotEmpty) game,
  ];
  final ids = [for (final game in answer.games) int.parse(game.id)];
  expect(ids.toSet(), hasLength(ids.length), reason: 'listed twice');
  final listed = [for (final id in ids) games[id - 1]];
  expect(here, containsAll(listed));
  expect(listed.length, lessThanOrEqualTo(twicGamesListed));
  if (here.isEmpty) return;
  int best(_Game game) => [
    for (final key in const ['WhiteElo', 'BlackElo'])
      int.tryParse((game.headers[key] ?? '').trim()) ?? 0,
  ].reduce((a, b) => a > b ? a : b);
  int highest(Iterable<_Game> games) =>
      games.map(best).reduce((a, b) => a > b ? a : b);
  expect(highest(listed), highest(here), reason: 'the strongest is listed');
  // Classical only cannot promise the newest: the book names one a move,
  // which may be a faster game.
  if (counted.length < games.length) return;
  String day(_Game game) {
    final date = (game.headers['Date'] ?? '').trim().replaceAll('?', '0');
    return date.length < 4 || date.startsWith('0') ? '' : date;
  }

  String latest(Iterable<_Game> games) =>
      games.map(day).reduce((a, b) => a.compareTo(b) > 0 ? a : b);
  expect(latest(listed), latest(here), reason: 'the newest is listed');
}

final _positions = Generator<(List<_Game>, List<(int, int)>)>(
  (r) => (
    _games.sample(r),
    [
      for (var i = 0; i < 6; i++)
        (r.nextInt(12), r.nextInt(r.chance(50) ? 8 : 61)),
    ],
  ),
  shrinker: (c) sync* {
    if (c.$2.length > 1) {
      for (final pick in c.$2) {
        yield (c.$1, [pick]);
      }
    }
    for (final games in _games.shrink(c.$1)) {
      yield (games, c.$2);
    }
    for (final (i, game) in c.$1.indexed) {
      for (final smaller in _smaller(game)) {
        yield ([...c.$1]..[i] = smaller, c.$2);
      }
    }
  },
);
