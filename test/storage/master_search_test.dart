import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/chess/game_shape.dart';
import 'package:chess_auto_prep/chess/move_sequence.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/main_line.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_games_import.dart';
import 'package:chess_auto_prep/storage/master_index.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';
import 'package:chess_auto_prep/storage/master_reads.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

/// Morphy's Opera game: White castles long, Black never does, and from
/// move 5 White has the two bishops against bishop and knight.
const opera =
    '1. e4 e5 2. Nf3 d6 3. d4 Bg4 4. dxe5 Bxf3 5. Qxf3 dxe5 6. Bc4 Nf6 '
    '7. Qb3 Qe7 8. Nc3 c6 9. Bg5 b5 10. Nxb5 cxb5 11. Bxb5+ Nbd7 12. O-O-O '
    'Rd8 13. Rxd7 Rxd7 14. Rd1 Qe6 15. Bxd7+ Nxd7 16. Qb8+ Nxb8 17. Rd8#';

/// An exchange Ruy Lopez: the queens come off on move 8, White castles
/// short and Black long.
const exchange =
    '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Bxc6 dxc6 5. O-O f6 6. d4 exd4 '
    '7. Nxd4 c5 8. Nb3 Qxd1 9. Rxd1 Bd7 10. Nc3 O-O-O 11. Be3 b6 12. a4 Ne7';

/// Both sides castle short and nothing is ever taken.
const quiet =
    '1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. O-O Nf6 5. d3 O-O 6. c3 d6 7. h3 h6';

const scholar = '1. e4 e5 2. Bc4 Nc6 3. Qh5 Nf6 4. Qxf7#';

String pgn(
  String moves, {
  String white = 'Morphy, Paul',
  String black = 'Duke Karl',
  String event = 'Paris',
  String site = 'Paris FRA',
  String date = '1858.11.02',
  String? whiteElo = '2690',
  String? blackElo = '2300',
  String eco = 'C41',
  String result = '1-0',
}) =>
    '''
[Event "$event"]
[Site "$site"]
[Date "$date"]
[Round "1"]
[White "$white"]
[Black "$black"]
[Result "$result"]
${whiteElo == null ? '' : '[WhiteElo "$whiteElo"]\n'}${blackElo == null ? '' : '[BlackElo "$blackElo"]\n'}[ECO "$eco"]

$moves $result
''';

final games = [
  pgn(opera),
  pgn(
    exchange,
    white: 'Fischer, Robert J',
    black: 'Spassky, Boris V',
    event: 'World Championship',
    site: 'Reykjavik ISL',
    date: '1972.08.10',
    whiteElo: '2785',
    blackElo: '2660',
    eco: 'C69',
    result: '1/2-1/2',
  ),
  pgn(
    quiet,
    white: 'Carlsen,M',
    black: 'Nakamura,Hi',
    event: 'Titled Tue 4th Mar',
    site: 'chess.com INT',
    date: '2025.03.04',
    whiteElo: '2833',
    blackElo: '2802',
    eco: 'C54',
    result: '1/2-1/2',
  ),
  pgn(
    scholar,
    white: 'Élise',
    black: 'bob_100%',
    event: 'Club Rapid',
    site: 'Lyon FRA',
    date: '????.??.??',
    whiteElo: null,
    blackElo: '1500',
    eco: 'C20',
  ),
  pgn(
    quiet,
    white: 'Nakamura,Hi',
    black: 'Carlsen,M',
    event: 'Norway Chess',
    site: 'Stavanger NOR',
    date: '2023.06.01',
    whiteElo: '2775',
    blackElo: '2853',
    eco: 'C54',
    result: '0-1',
  ),
];

const fields = [
  playerField,
  movesField,
  'White',
  'Black',
  ratingField,
  'WhiteElo',
  'BlackElo',
  'Date',
  'Event',
  'Site',
  'Result',
  'ECO',
  'Round',
  'Opening',
  gameTypeField,
];

const values = [
  'carlsen',
  'Carlsen,M',
  'Carlsen,M; Morphy',
  'élise',
  '%',
  '_',
  r'^C\w+',
  '2700',
  '2300',
  '26',
  '2023',
  '2023.06.01',
  '1972.08',
  'C',
  'C54',
  'C5',
  '1/2-1/2',
  '1-0',
  'rapid',
  'Classical',
  'Online',
  'INT',
  'e4 e5 Nf3',
  '1. e4 e5 … O-O',
  'Qh5',
  // Played with a check and a mate mark, typed without and with.
  'Bxb5 Nbd7',
  'Qxf7#',
  'O-O-O',
  '0-0 … Nb3',
  '8',
  '13',
  '1',
  '?',
];

void main() {
  late Directory temp;
  late String database;
  const corpus = SqliteMasterCorpus();

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('master-search-');
    database = p.join(temp.path, 'master_games.db');
    final source = File(p.join(temp.path, 'games.pgn'));
    await source.writeAsString(games.join('\n'));
    expect(importMasterPgn(database, source.path), (games.length, 0));
  });
  tearDown(() async => temp.delete(recursive: true));

  Future<List<int>> found(GameFilter rules) async {
    final page =
        await corpus.search(database, CorpusFilter(rules: rules))
            as CorpusRead<CorpusPage>;
    final count =
        await corpus.count(database, CorpusFilter(rules: rules))
            as CorpusRead<CorpusCount>;
    expect(
      count.value.games,
      page.value.games.length,
      reason: 'count and page',
    );
    return [for (final game in page.value.games) game.id]..sort();
  }

  Future<List<int>> one(String field, String value, [FilterRule? rule]) =>
      found(
        GameFilter(
          rules: [
            HeaderRule(
              field: field,
              rule: rule ?? FilterRule.equals,
              value: value,
            ),
          ],
        ),
      );

  /// What the PGN Viewer's filter keeps of the same games, read as a file.
  List<int> inAFile(GameFilter rules) => [
    for (final (index, text) in games.indexed)
      if (readGame(text) case final read
          when rules.keeps(
            (name) => tagValue(read.tags, name),
            moves: mainLineSans(read.tree),
            shape: mainLineShape(read.tree),
          ))
        index + 1,
  ];

  test('every rule keeps the games it keeps in a file', () async {
    // One rule at a time over every field, rule and value, so each of the
    // conditions SQLite answers is held to what the viewer's filter says.
    for (final field in fields) {
      for (final rule in FilterRule.values) {
        for (final value in values) {
          final rules = GameFilter(
            rules: [HeaderRule(field: field, rule: rule, value: value)],
          );
          expect(
            await found(rules),
            inAFile(rules),
            reason: '$field ${rule.label} "$value"',
          );
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('rules combine by all and by any, shape rules among them', () async {
    const carlsen = HeaderRule(value: 'carlsen');
    const white = HeaderRule(field: 'White', value: 'carlsen');
    const short = HeaderRule(
      field: castlingField,
      rule: FilterRule.equals,
      value: castlingBothShort,
    );
    const opposite = HeaderRule(
      field: castlingField,
      rule: FilterRule.equals,
      value: castlingOpposite,
    );
    const regex = HeaderRule(
      field: 'Event',
      rule: FilterRule.regex,
      value: r'champ|chess$',
    );
    for (final rules in [
      const GameFilter(rules: [carlsen, short]),
      const GameFilter(rules: [white, short]),
      const GameFilter(rules: [white, opposite], any: true),
      const GameFilter(rules: [regex, opposite]),
      const GameFilter(rules: [regex, short, white], any: true),
    ]) {
      expect(await found(rules), inAFile(rules));
    }
    expect(await found(const GameFilter(rules: [white, opposite], any: true)), [
      2,
      3,
    ]);
  });

  test('rules are asked cheapest first, whatever order they were typed in, '
      'and each keeps its own value', () async {
    // The move rules are functions, the rest SQL with values of their own:
    // typed first, the functions still come last in the condition.
    const sicilian = HeaderRule(
      field: movesField,
      rule: FilterRule.startsWith,
      value: '1. e4 e5 2. Nf3',
    );
    const noCheck = HeaderRule(
      field: movesField,
      rule: FilterRule.excludes,
      value: 'Bxb5',
    );
    const rated = HeaderRule(
      field: ratingField,
      rule: FilterRule.atLeast,
      value: '2600',
    );
    const eco = HeaderRule(
      field: 'ECO',
      rule: FilterRule.startsWith,
      value: 'C5',
    );
    const regex = HeaderRule(
      field: 'Event',
      rule: FilterRule.regex,
      value: r'champ|chess$',
    );
    const short = HeaderRule(
      field: castlingField,
      rule: FilterRule.equals,
      value: castlingBothShort,
    );
    for (final any in [false, true]) {
      for (final rules in [
        [sicilian, rated],
        [rated, sicilian],
        [sicilian, eco, rated],
        [noCheck, regex, short, eco, rated],
        [regex, noCheck, eco],
      ]) {
        final filter = GameFilter(rules: rules, any: any);
        expect(await found(filter), inAFile(filter), reason: '$filter');
      }
    }
    expect(await found(const GameFilter(rules: [sicilian, rated])), isNotEmpty);
  });

  test('material, imbalance, bishops and castling read the shapes', () async {
    expect(await one(castlingField, castlingOpposite), [2]);
    expect(await one(castlingField, castlingBothShort), [3, 5]);
    expect(await one(castlingField, castlingSame), [3, 5]);
    expect(await one(castlingField, castlingBothLong), isEmpty);
    expect(await one(imbalanceField, 'B vs N'), [1, 2]);
    expect(await one(imbalanceField, 'B vs N', FilterRule.excludes), [3, 4, 5]);
    // Queens off, seven pawns each, in the exchange Ruy Lopez only.
    expect(await one(materialField, 'RRBNN vs RRBBN'), [2]);
    expect(await one(materialField, '2R B 2N 7P vs 2R 2B N 7P'), [2]);
    expect(await one(materialField, 'RRBNN vs RRBBN + P'), isEmpty);
    expect(await one(materialField, 'not pieces'), isEmpty);
    expect(await one(bishopsField, bishopsOpposite), isEmpty);
  });

  test('a date rule keeps the whole of the year it stops at', () async {
    expect(await one('Date', '2023', FilterRule.atMost), [1, 2, 5]);
    expect(await one('Date', '2023', FilterRule.atLeast), [3, 5]);
    expect(await one('Date', '1972.08.10', FilterRule.atMost), [1, 2]);
  });

  test('games imported before the shapes are indexed on request', () async {
    final db = sqlite3.open(database);
    db.execute('DROP TABLE shapes');
    db.close();
    var size = await corpus.size(database) as CorpusRead<CorpusSize>;
    expect(size.value.unindexed, games.length);
    expect(await one(castlingField, castlingOpposite), isEmpty);
    expect(
      await one(castlingField, castlingOpposite, FilterRule.excludes),
      isEmpty,
      reason: 'a game not indexed is in neither answer',
    );
    // Two games a row, two rows a batch: three batches for five games.
    var left = games.length;
    final batches = <int>[];
    while (left > 0) {
      final batch = await indexGames(database, workers: 2, chunk: 2);
      batches.add(batch.indexed);
      left = batch.left;
    }
    expect(batches, [4, 1]);
    size = await corpus.size(database) as CorpusRead<CorpusSize>;
    expect(size.value.unindexed, 0);
    expect(await one(castlingField, castlingOpposite), [2]);
    expect(await one(imbalanceField, 'B vs N'), [1, 2]);
    expect(await indexGames(database), (indexed: 0, left: 0));
  });

  test('indexing fills in around the games imported since', () async {
    // Games 1–5 lose their shapes; 6–10 are imported with theirs.
    final db = sqlite3.open(database);
    db.execute('DELETE FROM shapes');
    db.close();
    final more = File(p.join(temp.path, 'more.pgn'));
    await more.writeAsString(
      games
          .map(
            (g) => g.replaceFirst(RegExp('Date "[^"]*"'), 'Date "2001.01.01"'),
          )
          .join('\n'),
    );
    expect(importMasterPgn(database, more.path), (games.length, 0));
    final size = await corpus.size(database) as CorpusRead<CorpusSize>;
    expect(size.value.unindexed, games.length);
    expect(await one(castlingField, castlingOpposite), [7]);
    var left = games.length;
    while (left > 0) {
      left = (await indexGames(database, workers: 1, chunk: 2)).left;
    }
    expect(await one(castlingField, castlingOpposite), [2, 7]);
    final check = sqlite3.open(database);
    addTearDown(check.close);
    final rows = check.select('SELECT first, last, games FROM shapes');
    // Every id is covered once, with no stretch left open before game 6.
    var next = 1;
    for (final row in rows) {
      expect(row['first'], next);
      next = (row['last'] as int) + 1;
    }
    expect(next, 2 * games.length + 1);
    expect(IndexTable.shapes.gamesIn(MasterReads(check)), 2 * games.length);
  });

  test('the shape of a stored game is the shape of its moves', () {
    final shape = readMovetext(exchange)!.shape;
    expect(shape.plies, 24);
    expect(shape.castling, castledShort | castledLong << 2);
    expect(readMovetext('1. e4 e5 2. Ke3'), isNull);
    // What old imports kept where a move should be: unreadable, not thrown.
    for (final junk in [
      '1. +/- +/-',
      '1. -/+ -/+',
      '1. e4 e5 2. -- 1',
      '1. 1',
    ]) {
      expect(readMovetext(junk), isNull, reason: junk);
    }
    expect(
      mainLineSans(readGame(games.first).tree),
      MoveSequence.parse(opera).groups.single,
    );
  });

  test('a pattern that would never end stops when overtaken', () async {
    final slow = p.join(p.dirname(database), 'slow.db');
    final source = File(p.join(p.dirname(database), 'slow.pgn'))
      ..writeAsStringSync(pgn(quiet, event: '${'a' * 40}!'));
    await corpus.importPgn(source.path, slow);
    final overtaken = Completer<void>();
    Timer(const Duration(milliseconds: 300), overtaken.complete);
    final result = await corpus
        .search(
          slow,
          const CorpusFilter(
            rules: GameFilter(
              rules: [
                HeaderRule(
                  field: 'Event',
                  rule: FilterRule.regex,
                  value: r'^(a+)+$',
                ),
              ],
            ),
          ),
          cancel: overtaken.future,
        )
        .timeout(const Duration(seconds: 20));
    expect(result, isA<CorpusFailure<CorpusPage>>());
  });

  test('a search overtaken before it answers is abandoned', () async {
    final overtaken = Completer<void>()..complete();
    final result = await corpus.search(
      database,
      const CorpusFilter(),
      cancel: overtaken.future,
    );
    expect(result, isA<CorpusResult<CorpusPage>>());
    // The database is still read afterwards.
    expect(await found(GameFilter.none), [1, 2, 3, 4, 5]);
  });

  // SQLite calling into an isolate that was being killed aborted the whole
  // process, so a failure here ends the test run rather than the test.
  test('searches overtaken at any moment stop without harm', () async {
    final many = p.join(p.dirname(database), 'many.db');
    File(database).copySync(many);
    final db = sqlite3.open(many);
    final columns = [
      for (final column in db.select('PRAGMA table_info(games)'))
        if (column['name'] != 'id') column['name'],
    ].join(', ');
    db
      ..execute(
        'WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n '
        'WHERE i < 8000) INSERT INTO games ($columns) '
        'SELECT $columns FROM games, n',
      )
      ..close();
    final some = Int32List.fromList([for (var id = 1; id < 40000; id++) id]);
    final among = PositionGames(
      some,
      Uint16List(some.length),
      Uint16List(some.length),
      Uint8List(some.length),
    );
    GameFilter only(String field, FilterRule rule, String value) => GameFilter(
      rules: [HeaderRule(field: field, rule: rule, value: value)],
    );
    final player = only(playerField, FilterRule.contains, 'carlsen');
    final asked = [
      (among, CorpusFilter(rules: player)),
      (among, CorpusFilter(rules: player, offset: corpusPageGames)),
      (among, const CorpusFilter(strongestFirst: true)),
      (null, CorpusFilter(rules: only(movesField, FilterRule.contains, 'Qh5'))),
      (null, CorpusFilter(rules: only('Event', FilterRule.regex, '^T.*z'))),
    ];
    var stopped = 0;
    for (var run = 0; run < 300; run++) {
      final (games, filter) = asked[run % asked.length];
      final cancel = Future<void>.delayed(
        Duration(microseconds: 700 * (run % 101)),
      );
      final answers = await Future.wait([
        corpus.search(many, filter, among: games, cancel: cancel),
        corpus.count(many, filter, among: games, cancel: cancel),
      ]);
      stopped += answers.whereType<CorpusFailure<Object>>().length;
    }
    expect(stopped, greaterThan(100));
    expect(await found(GameFilter.none), [1, 2, 3, 4, 5]);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
