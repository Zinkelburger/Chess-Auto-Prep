import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/chess/explorer_answer.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:chess_auto_prep/storage/master_book.dart';
import 'package:chess_auto_prep/storage/master_games_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

/// A master database with its tables, two moves from the start and the two
/// games they cite. Movetext is the main line without the result, plain
/// zlib: no dictionary in `meta`.
void _fill(String path) {
  final db = sqlite3.open(path);
  _createTables(db);
  _fillBook(db);
  _fillGames(db);
  db.close();
}

void _createTables(Database db) {
  db.execute('''
    CREATE TABLE games(
      id INTEGER PRIMARY KEY, twic INTEGER, event TEXT NOT NULL DEFAULT '',
      site TEXT NOT NULL DEFAULT '', date TEXT NOT NULL DEFAULT '',
      round TEXT NOT NULL DEFAULT '', white TEXT NOT NULL DEFAULT '',
      black TEXT NOT NULL DEFAULT '', result TEXT NOT NULL DEFAULT '*',
      white_elo INTEGER, black_elo INTEGER, white_fide INTEGER,
      black_fide INTEGER, eco TEXT NOT NULL DEFAULT '',
      ply_count INTEGER NOT NULL DEFAULT 0, movetext BLOB NOT NULL,
      authority INTEGER NOT NULL DEFAULT 0
    );
    CREATE TABLE book(
      pos INTEGER NOT NULL, move TEXT NOT NULL, ply INTEGER NOT NULL,
      games INTEGER NOT NULL, white_wins INTEGER NOT NULL,
      draws INTEGER NOT NULL, black_wins INTEGER NOT NULL,
      elo_sum INTEGER NOT NULL, elo_n INTEGER NOT NULL,
      max_elo INTEGER NOT NULL, last_year INTEGER NOT NULL,
      top_game INTEGER NOT NULL, recent_game INTEGER NOT NULL,
      top_classical_game INTEGER NOT NULL DEFAULT 0,
      classical_max_elo INTEGER NOT NULL DEFAULT 0,
      classical_games INTEGER NOT NULL DEFAULT 0,
      classical_white_wins INTEGER NOT NULL DEFAULT 0,
      classical_draws INTEGER NOT NULL DEFAULT 0,
      classical_black_wins INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY(pos, move)
    ) WITHOUT ROWID;
    CREATE TABLE meta(key TEXT PRIMARY KEY, value BLOB NOT NULL);
  ''');
}

void _fillBook(Database db) {
  final key = positionKey(Fen.initial);
  db.execute(
    'INSERT INTO book VALUES(?, ?, 0, 30, 10, 15, 5, 0, 0, 2800, 2024, 1, 1, '
    '2, 2700, 3, 1, 1, 1)',
    [key, 'e2e4'],
  );
  db.execute(
    'INSERT INTO book VALUES(?, ?, 0, 40, 20, 10, 10, 0, 0, 2750, 2023, 2, 2, '
    '0, 0, 0, 0, 0, 0)',
    [key, 'd2d4'],
  );
}

void _fillGames(Database db) {
  List<int> zipped(String movetext) =>
      ZLibEncoder().convert(utf8.encode(movetext));
  db.execute(
    'INSERT INTO games(id, event, site, date, round, white, black, result, '
    'white_elo, black_elo, eco, ply_count, movetext) '
    'VALUES(1, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 3, ?)',
    [
      'Tata Steel',
      'Wijk aan Zee',
      '2024.01.13',
      '1',
      'Carlsen, Magnus',
      'Nakamura, Hikaru',
      '1-0',
      2830,
      2780,
      'C42',
      zipped('1. e4 e5 2. Nf3'),
    ],
  );
  db.execute(
    'INSERT INTO games(id, event, date, white, black, result, movetext) '
    'VALUES(2, ?, ?, ?, ?, ?, ?)',
    [
      'Rapid',
      '2023.05.01',
      'Ding, Liren',
      'Giri, Anish',
      '1/2-1/2',
      zipped('1. d4'),
    ],
  );
}

void main() {
  late Directory folder;
  late SqliteMasterBook book;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('master-book-');
    final path = p.join(folder.path, 'master_games.db');
    _fill(path);
    book = SqliteMasterBook(path);
  });

  tearDown(() => folder.delete(recursive: true));

  test('a database that is not there is absent, and so is the book', () async {
    final absent = SqliteMasterBook(p.join(folder.path, 'nowhere.db'));
    expect(await absent.available(), isFalse);
    expect(
      await absent.lookup(Fen.initial, classicalOnly: false),
      isA<BookAbsent>(),
    );
    expect(await absent.gamePgn('1'), isNull);
  });

  test('the moves from the position, most played first, with the games '
      'they cite', () async {
    expect(await book.available(), isTrue);
    final found =
        await book.lookup(Fen.initial, classicalOnly: false) as BookFound;
    expect(found.answer.moves.map((m) => m.uci), ['d2d4', 'e2e4']);
    expect(found.answer.moves.first.games, 40);
    expect(found.answer.moves.last.draws, 15);
    expect(found.answer.games.map((g) => g.id), ['2', '1']);
    expect(found.answer.games.last.white, 'Carlsen, Magnus');
    expect(found.answer.games.last.year, 2024);
    expect(found.answer.games.last.event, 'Tata Steel');
    expect(found.answer.games.first.whiteElo, isNull);
  });

  test('classical only counts the classical columns and cites the '
      'strongest classical game and a newest one that is classical; a move '
      'with no classical games gets no row', () async {
    final found =
        await book.lookup(Fen.initial, classicalOnly: true) as BookFound;
    expect(found.answer.moves.map((m) => m.uci), ['e2e4']);
    expect(found.answer.moves.single.games, 3);
    expect(found.answer.games.map((g) => g.id), ['2', '1']);
  });

  test('classical only on a book whose classical index is '
      'not built says so; every game still answers, and a book with no '
      'marker counts as built', () async {
    final db = sqlite3.open(p.join(folder.path, 'master_games.db'));
    db.execute(
      'UPDATE book SET classical_games = 0, classical_white_wins = 0, '
      'classical_draws = 0, classical_black_wins = 0',
    );
    db.execute('INSERT OR REPLACE INTO meta VALUES(?, ?)', [
      'classical_counts',
      utf8.encode('incomplete'),
    ]);
    expect(
      await book.lookup(Fen.initial, classicalOnly: true),
      isA<BookClassicalIncomplete>(),
    );
    final all =
        await book.lookup(Fen.initial, classicalOnly: false) as BookFound;
    expect(all.answer.moves.map((m) => m.uci), ['d2d4', 'e2e4']);
    db.execute('INSERT OR REPLACE INTO meta VALUES(?, ?)', [
      'classical_counts',
      'incomplete',
    ]);
    expect(
      await book.lookup(Fen.initial, classicalOnly: true),
      isA<BookClassicalIncomplete>(),
    );
    db.execute('INSERT OR REPLACE INTO meta VALUES(?, ?)', [
      'classical_counts',
      utf8.encode('complete'),
    ]);
    expect(
      await book.lookup(Fen.initial, classicalOnly: true),
      isA<BookFound>(),
    );
    db.execute("DELETE FROM meta WHERE key = 'classical_counts'");
    db.close();
    expect(
      await book.lookup(Fen.initial, classicalOnly: true),
      isA<BookFound>(),
    );
  });

  test('a position the book has not seen is an empty answer', () async {
    const after = Fen(
      'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1',
    );
    final found = await book.lookup(after, classicalOnly: false) as BookFound;
    expect(found.answer.isEmpty, isTrue);
  });

  test('a game is read back as PGN with its tags and movetext', () async {
    final pgn = await book.gamePgn('1');
    expect(pgn, contains('[White "Carlsen, Magnus"]'));
    expect(pgn, contains('[WhiteElo "2830"]'));
    expect(pgn, contains('[ECO "C42"]'));
    expect(pgn, endsWith('\n\n1. e4 e5 2. Nf3 1-0\n'));
    expect(await book.gamePgn('9'), isNull);
    expect(await book.gamePgn('one'), isNull);
  });

  test('a tag value with a backslash or a quote in it reads back as it was '
      'imported', () async {
    const event = r'C:\TWIC\';
    const site = 'The "Kurhaus"';
    final db = sqlite3.open(p.join(folder.path, 'master_games.db'));
    db.execute(
      'INSERT INTO games(id, event, site, result, movetext) '
      'VALUES(3, ?, ?, ?, ?)',
      [event, site, '1-0', ZLibEncoder().convert(utf8.encode('1. e4'))],
    );
    db.close();

    final read = readGame((await book.gamePgn('3'))!);

    expect(tagValue(read.tags, 'Event'), event);
    expect(tagValue(read.tags, 'Site'), site);
    expect(read.rewritable, isTrue);
  });

  test('a file that is not a database is unreadable, not a crash', () async {
    final path = p.join(folder.path, 'broken.db');
    await File(path).writeAsString('not sqlite');
    final broken = SqliteMasterBook(path);
    expect(
      await broken.lookup(Fen.initial, classicalOnly: false),
      isA<BookUnreadable>(),
    );
  });

  test('an answer cites the games of at most twelve moves', () async {
    final db = sqlite3.open(p.join(folder.path, 'master_games.db'));
    final key = positionKey(Fen.initial);
    const more = [
      'a2a3',
      'a2a4',
      'b2b3',
      'b2b4',
      'c2c3',
      'c2c4',
      'f2f3',
      'f2f4',
      'g2g3',
      'g2g4',
      'h2h3',
    ];
    for (final (i, uci) in more.indexed) {
      final id = i + 3;
      db.execute(
        'INSERT INTO games(id, event, white, black, result, movetext) '
        'VALUES(?, ?, ?, ?, ?, ?)',
        [
          id,
          'Event $id',
          'A',
          'B',
          '1-0',
          ZLibEncoder().convert(utf8.encode('1. e4')),
        ],
      );
      db.execute(
        'INSERT INTO book(pos, move, ply, games, white_wins, draws, '
        'black_wins, elo_sum, elo_n, max_elo, last_year, top_game, '
        'recent_game) VALUES(?, ?, 0, 5, 2, 2, 1, 0, 0, 0, 0, ?, ?)',
        [key, uci, id, id],
      );
    }
    db.close();
    final found =
        await book.lookup(Fen.initial, classicalOnly: false) as BookFound;
    expect(found.answer.moves, hasLength(13));
    expect(found.answer.games, hasLength(12));
  });

  group('the newest games are listed beside the strongest:', () {
    /// A game of [moves] played on [date] between two players rated [elo].
    String played(String moves, String date, int elo, {String event = ''}) =>
        '[Event "$event"]\n[Date "$date"]\n[White "W$elo"]\n[Black "B$date"]\n'
        '[WhiteElo "$elo"]\n[BlackElo "$elo"]\n[Result "1-0"]\n\n$moves 1-0\n';

    late String path;
    setUp(() => path = p.join(folder.path, 'imported.db'));

    void import(List<String> games) {
      final source = File(p.join(folder.path, 'games.pgn'))
        ..writeAsStringSync(games.join('\n'));
      importMasterPgn(path, source.path);
    }

    Future<List<ExplorerGame>> listed({bool classicalOnly = false}) async =>
        (await SqliteMasterBook(
                  path,
                ).lookup(Fen.initial, classicalOnly: classicalOnly)
                as BookFound)
            .answer
            .games;

    test('one move answers with both, and a game that is both once', () async {
      import([
        played('1. e4', '2001.01.01', 2800),
        played('1. e4', '2026.03.01', 2300),
        played('1. e4', '2010.01.01', 2500),
        played('1. d4', '2025.01.01', 2700),
      ]);
      expect((await listed()).map((g) => '${g.whiteElo} ${g.year}'), [
        '2800 2001',
        '2700 2025',
        '2300 2026',
      ]);
    });

    test('a position with more moves than the list has room for shows '
        'strongest and newest alike, each group in its own order', () async {
      const firsts = [
        'a3', 'a4', 'b3', 'b4', 'c3', 'c4', 'd3', 'd4', 'e3', 'e4', //
        'f3', 'f4', 'g3', 'g4',
      ];
      import([
        for (final (i, move) in firsts.indexed) ...[
          played('1. $move', '2001.01.${10 + i}', 2700 + i),
          played('1. $move', '2026.01.${10 + i}', 2300 + i),
        ],
      ]);
      final games = await listed();
      expect(games, hasLength(twicGamesListed));
      expect(games.where((g) => g.year == 2001), hasLength(6));
      final newest = games.where((g) => g.year == 2026).toList();
      expect(newest.map((g) => g.black), [
        for (var day = 23; day > 17; day--) 'B2026.01.$day',
      ]);
      expect(games.map((g) => g.id).toSet(), hasLength(games.length));
    });

    test('classical only never lists a faster or online game, whose move '
        'then keeps its strongest classical one', () async {
      import([
        played('1. e4', '2001.01.01', 2600),
        played('1. e4', '2026.03.01', 2800, event: 'World Blitz'),
        played('1. d4', '2002.01.01', 2700),
        played('1. d4', '2024.01.01', 2300),
      ]);
      expect(
        (await listed(
          classicalOnly: true,
        )).map((g) => '${g.whiteElo} ${g.year}'),
        unorderedEquals(['2600 2001', '2700 2002', '2300 2024']),
      );
    });

    test('the newest is by date, whatever order the issues came in: TWIC '
        'is downloaded newest first', () async {
      import([
        played('1. e4', '2026.12.01', 2400),
        played('1. e4', '2026.02.01', 2300),
        played('1. e4', '2026.??.??', 2200),
        played('1. e4', '2020.01.01', 2800),
      ]);
      expect((await listed()).map((g) => g.whiteElo), [2800, 2400]);
    });
  });

  test('a date of just a year still gives the year', () async {
    final db = sqlite3.open(p.join(folder.path, 'master_games.db'));
    db.execute("UPDATE games SET date = '2023' WHERE id = 2");
    db.close();
    final found =
        await book.lookup(Fen.initial, classicalOnly: false) as BookFound;
    expect(found.answer.games.first.year, 2023);
  });

  test('a game\'s PGN leaves out the tags it has no value for', () async {
    final pgn = (await book.gamePgn('2'))!;
    expect(pgn, contains('[Event "Rapid"]'));
    for (final tag in ['Site', 'Round', 'WhiteElo', 'BlackElo', 'ECO']) {
      expect(pgn, isNot(contains('[$tag ')), reason: tag);
    }
  });

  test('a file that is not a database is not available', () async {
    final path = p.join(folder.path, 'broken.db');
    await File(path).writeAsString('not sqlite');
    expect(await SqliteMasterBook(path).available(), isFalse);
  });

  test('a classical marker that is not text reads as not built', () async {
    final db = sqlite3.open(p.join(folder.path, 'master_games.db'));
    db.execute('INSERT OR REPLACE INTO meta VALUES(?, ?)', [
      'classical_counts',
      [0xFF, 0xFE, 0x63],
    ]);
    db.close();
    expect(
      await book.lookup(Fen.initial, classicalOnly: true),
      isA<BookClassicalIncomplete>(),
    );
  });

  test('the key is the FNV-1a over the four position fields', () {
    // The counters are not part of the position.
    expect(
      positionKey(const Fen('8/8/8/8/8/8/8/K6k w - - 5 40')),
      positionKey(const Fen('8/8/8/8/8/8/8/K6k w - - 0 1')),
    );
    expect(
      positionKey(Fen.initial),
      isNot(positionKey(const Fen('8/8/8/8/8/8/8/K6k w - - 0 1'))),
    );
  });
}
