import 'dart:io';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_games_import.dart';
import 'package:chess_auto_prep/storage/master_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

/// Thirty plies and more, so that the same moves are the same game.
const long =
    '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 7. Bb3 '
    'O-O 8. c3 d5 9. exd5 Nxd5 10. Nxe5 Nxe5 11. Rxe5 c6 12. d4 Bd6 13. Re1 '
    'Qh4 14. g3 Qh3 15. Be3 Bg4 16. Qd3 Rae8';

String pgn(
  String moves, {
  String round = '4',
  String white = 'Adams,Mi',
  String event = 'Open',
  String result = '1/2-1/2',
  String extra = '',
}) =>
    '[Event "$event"]\n[Site "London ENG"]\n[Date "2026.07.12"]\n'
    '[Round "$round"]\n[White "$white"]\n[Black "Short,N"]\n'
    '[Result "$result"]\n$extra\n$moves $result\n';

void main() {
  late Directory temp;
  late String path;
  const corpus = SqliteMasterCorpus();
  var files = 0;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('master-index-');
    path = p.join(temp.path, 'master_games.db');
  });
  tearDown(() async => temp.delete(recursive: true));

  (int, int) imported(List<String> games) {
    final file = File(p.join(temp.path, '${files++}.pgn'))
      ..writeAsStringSync(games.join('\n'));
    return importMasterPgn(path, file.path);
  }

  T value<T>(CorpusResult<T> result) => switch (result) {
    CorpusRead(:final value) => value,
    CorpusFailure(:final detail) => fail(detail),
  };

  Future<List<int>> listed([GameFilter rules = GameFilter.none]) async => [
    for (final game in value(
      await corpus.search(path, CorpusFilter(rules: rules)),
    ).games)
      game.id,
  ]..sort();

  group('importing', () {
    test(
      'a Chess960 game is left out, whether its moves or its tag say so',
      () {
        expect(
          imported([
            pgn(long),
            // As TWIC prints one: no starting position, no word of the rules.
            pgn('1. d4 d5 2. Ne3 e6', event: 'Freestyle Grand Slam'),
            pgn(
              '1. e4 e5 2. Nf3 Nc6',
              round: '5',
              extra: '[Variant "Chess960"]\n',
            ),
          ]),
          (1, 2),
        );
      },
    );

    test('a game printed again under another round is left out', () async {
      expect(imported([pgn(long)]), (1, 0));
      expect(
        imported([pgn(long, round: '4.5'), pgn(long, white: 'Adams,Ma')]),
        (1, 1),
      );
      expect(await listed(), [1, 2]);
    });

    test('the same short draw in two rounds or two events is two games', () {
      expect(
        imported([
          pgn('1. e4 e5 2. Nf3 Nc6'),
          pgn('1. e4 e5 2. Nf3 Nc6', round: '5'),
          pgn('1. e4 e5 2. Nf3 Nc6', event: 'Blitz'),
          pgn('1. e4 e5 2. Nf3 Nc6'),
        ]),
        (3, 1),
      );
    });

    test('a file of games that are all here already adds none', () {
      expect(imported([pgn(long)]), (1, 0));
      expect(imported([pgn(long, event: 'Copied')]), (0, 1));
    });

    test('games by nobody known are never taken for one another', () {
      expect(imported([pgn(long, white: '?'), pgn(long, white: '?')]), (2, 0));
    });
  });

  group('a file earlier imports filled', () {
    /// Four games as an importer that checked nothing wrote them: the second
    /// is the first again, the third Chess960.
    setUp(() {
      expect(imported([pgn(long), pgn(long, white: 'Adams,Ma')]), (2, 0));
      final db = sqlite3.open(path);
      final dictionary =
          db.select('SELECT value FROM meta WHERE key = ?', [
                'movetext_dict',
              ]).first['value']
              as List<int>;
      final odd = ZLibEncoder(
        level: 9,
        dictionary: dictionary,
      ).convert('1. d4 d5 2. Ne3 e6'.codeUnits);
      db
        ..execute(
          'INSERT INTO games (id, date, round, white, black, result, '
          "ply_count, movetext) VALUES (3, '2026.07.12', '1', 'Adams,Mi', "
          "'Short,N', '1-0', 4, ?)",
          [odd],
        )
        ..execute(
          'INSERT INTO games (id, date, round, white, black, result, '
          'ply_count, movetext) SELECT 4, date, ?, white, black, result, '
          'ply_count, movetext FROM games WHERE id = 1',
          ['4.5'],
        )
        ..execute('DROP TABLE shapes')
        ..execute('DROP TABLE lines')
        ..execute('DROP TABLE left_out')
        ..close();
    });

    Future<int> indexAll({int chunk = 1}) async {
      var indexed = 0;
      for (var left = 1; left > 0;) {
        final batch = await indexGames(path, workers: 2, chunk: chunk);
        indexed += batch.indexed;
        left = batch.left;
      }
      return indexed;
    }

    test('is read as it is until it is indexed', () async {
      final size = value(await corpus.size(path));
      expect((size.games, size.unindexed, size.unplaced), (4, 4, 4));
      expect(await listed(), [1, 2, 3, 4]);
      expect(value(await corpus.reaching(path, Fen.initial)).games.length, 0);
    });

    test('shows neither the repeat nor the Chess960 game after', () async {
      expect(await indexAll(), 4);
      final size = value(await corpus.size(path));
      expect((size.games, size.unindexed, size.unplaced), (2, 0, 0));
      expect(await listed(), [1, 2]);
      expect(
        await listed(const GameFilter(rules: [HeaderRule(value: 'adams')])),
        [1, 2],
      );
      expect(value(await corpus.count(path, const CorpusFilter())).games, 2);
      expect(value(await corpus.reaching(path, Fen.initial)).games.ids, [1, 2]);
      final people = value(await corpus.people(path, ['Adams,Mi']));
      expect(people.first.games, 1);
      expect(
        value(await corpus.gamesOf(path, people.first.keys)),
        hasLength(1),
      );
    });

    test('that has one table and not the other gets the other', () async {
      await indexAll();
      final db = sqlite3.open(path)
        ..execute('DELETE FROM lines WHERE first < 3');
      addTearDown(db.close);
      expect(value(await corpus.size(path)).unplaced, 2);
      final shapes = db.select('SELECT first, last FROM shapes').rows;
      expect(await indexAll(chunk: 3), 2);
      expect(db.select('SELECT first, last FROM shapes').rows, shapes);
      expect(value(await corpus.reaching(path, Fen.initial)).games.ids, [1, 2]);
    });
  });

  test(
    'a file found damaged as it is indexed leaves the new one usable',
    () async {
      expect(imported([pgn(long), pgn(long, white: 'Adams,Ma')]), (2, 0));
      final db = sqlite3.open(path);
      db
        ..execute('DELETE FROM shapes')
        ..execute('DELETE FROM lines')
        ..execute('PRAGMA wal_checkpoint(TRUNCATE)');
      final size = db.select('PRAGMA page_size').first.columnAt(0) as int;
      // Read only once the games are: what counts them.
      final pages = [
        for (final row in db.select(
          "SELECT rootpage FROM sqlite_master WHERE type = 'index' "
          "AND tbl_name = 'games'",
        ))
          row['rootpage'] as int,
      ];
      db.close();
      final file = File(path).openSync(mode: FileMode.append);
      for (final page in pages) {
        file
          ..setPositionSync((page - 1) * size)
          ..writeFromSync(List.filled(size, 0xff));
      }
      file.closeSync();

      expect(await corpus.indexGames(path), isA<CorpusFailure<Object?>>());
      final aside = temp.listSync().map((entry) => p.basename(entry.path));
      expect(aside, contains(startsWith('master_games.db.unreadable-')));
      // The games read belong to the file set aside: their rows would take the
      // place of the next import's.
      expect(imported([pgn(long, event: 'Again')]), (1, 0));
      expect(value(await corpus.size(path)).unplaced, 0);
    },
  );

  test('a listed game brings its moves', () async {
    expect(imported([pgn(long)]), (1, 0));
    final page = value(await corpus.search(path, const CorpusFilter()));
    expect(page.games.single.moves, long);
  });
}
