import 'dart:async';
import 'dart:io';

import 'package:chess_auto_prep/storage/master_reads.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

Never _forever(MasterReads db) {
  while (true) {
    db.select('SELECT id FROM games');
  }
}

Never _stuck(MasterReads db) {
  db.select('SELECT id FROM games');
  while (true) {}
}

int _count(MasterReads db) =>
    db.select('SELECT count(*) AS n FROM games').first['n'] as int;

int _missing(MasterReads db) => db.select('SELECT 1 FROM nowhere').length;

void main() {
  late String path;

  setUp(() {
    final folder = Directory.systemTemp.createTempSync('master_reads');
    addTearDown(() => folder.deleteSync(recursive: true));
    path = p.join(folder.path, 'games.db');
    sqlite3.open(path)
      ..execute('CREATE TABLE games (id INTEGER PRIMARY KEY)')
      ..execute('INSERT INTO games VALUES (1), (2)')
      ..close();
  });

  // An isolate killed as it opened or closed a query ended the whole
  // process, so a failure here ends the test run.
  test('a read overtaken between any two queries stops', () async {
    for (var run = 0; run < 1000; run++) {
      final cancel = Future<void>.delayed(
        Duration(microseconds: 500 + run * 7 % 2000),
      );
      expect(await readStoppable(path, _forever, cancel), isNull);
    }
    expect(await readStoppable(path, _count, null), (2,));
  });

  test('a read overtaken as it finishes answers or stops', () async {
    for (var run = 0; run < 500; run++) {
      final cancel = Future<void>.delayed(Duration(microseconds: run * 8));
      expect(
        await readStoppable(path, _count, cancel),
        anyOf(isNull, equals((2,))),
      );
    }
  });

  test('a read that never looks up is killed', () async {
    final cancel = Future<void>.delayed(const Duration(milliseconds: 50));
    expect(await readStoppable(path, _stuck, cancel), isNull);
    expect(await readStoppable(path, _count, null), (2,));
  });

  test('a database that cannot be opened says what SQLite said', () async {
    await expectLater(
      readStoppable(p.join(path, 'none.db'), _count, null),
      throwsA(isA<SqliteException>()),
    );
  });

  test('a read that fails says what SQLite said', () async {
    await expectLater(
      readStoppable(path, _missing, Completer<void>().future),
      throwsA(isA<SqliteException>()),
    );
  });
}
