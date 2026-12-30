import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/chess/tactics/time_class.dart';
import 'package:chess_auto_prep/storage/my_games_notes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/faulty_disk/fault_plan.dart';
import '../support/faulty_disk/faulty_disk.dart';
import '../support/faulty_disk/io_trace.dart';

void main() {
  late Directory root;
  late Directory support;

  setUp(() {
    root = Directory.systemTemp.createTempSync('my_games_notes');
    support = Directory(p.join(root.path, 'support'))..createSync();
  });
  tearDown(() => root.deleteSync(recursive: true));

  MyGamesNotesFile notesIn(String documents) => MyGamesNotesFile(
    p.join(root.path, documents, 'games_library'),
    support: support,
    documents: p.join(root.path, documents),
  );

  test('what is noted is there the next time, and goes with Documents to '
      'another place', () async {
    final weekend = p.join(root.path, 'Docs', 'otb', 'weekend.pgn');
    final elsewhere = p.join(root.path, 'usb', 'club.pgn');
    final when = DateTime(2026, 8, 1, 12);
    await notesIn('Docs').update(
      (notes) => notes
          .completed('lichess_me.pgn', {GameSpeed.rapid}, when)
          .copyWith(
            files: {
              weekend: {'a', 'b'},
              elsewhere: const {},
            },
            fresh: {'b'},
          ),
    );
    Directory(p.join(root.path, 'Docs')).renameSync(p.join(root.path, 'New'));
    final notes = await notesIn('New').read();
    expect(notes.complete, {
      'lichess_me.pgn': {GameSpeed.rapid: when},
    });
    expect(notes.files, {
      p.join(root.path, 'New', 'otb', 'weekend.pgn'): {'a', 'b'},
      elsewhere: const <String>{},
    });
    expect(notes.fresh, {'b'});
  });

  test('a file that is not notes is moved aside, and the next write starts '
      'again', () async {
    final file = File(
      p.join(root.path, 'Docs', 'games_library', 'my_games.json'),
    )..createSync(recursive: true);
    file.writeAsStringSync('{"format": "somebody else');
    final store = notesIn('Docs');
    expect((await store.read()).files, isEmpty);
    expect(file.existsSync(), isFalse);
    final kept = [
      for (final entity in support.listSync(recursive: true))
        if (entity is File) entity.readAsStringSync(),
    ];
    expect(kept, contains('{"format": "somebody else'));
    await store.update((notes) => notes.copyWith(fresh: {'a'}));
    expect((await notesIn('Docs').read()).fresh, {'a'});
  });

  for (final (what, bytes) in [
    ('text', [0x7b, 0xff, 0xfe]),
    (
      'a time there is',
      utf8.encode('{"complete": {"a.pgn": {"rapid": 9223372036854775807}}}'),
    ),
  ]) {
    test('a file that is not $what is moved aside too, so notes are kept '
        'again', () async {
      final file = File(
        p.join(root.path, 'Docs', 'games_library', 'my_games.json'),
      )..createSync(recursive: true);
      file.writeAsBytesSync(bytes);
      final store = notesIn('Docs');
      expect((await store.update((n) => n.copyWith(fresh: {'a'})))?.fresh, {
        'a',
      });
      expect((await store.read()).fresh, {'a'});
      final kept = [
        for (final entity in support.listSync(recursive: true))
          if (entity is File) entity.readAsBytesSync(),
      ];
      expect(kept, [bytes]);
    });
  }

  group('a write that cannot know what is kept', () {
    late File file;
    late String before;

    setUp(() async {
      await notesIn('Docs').update(
        (notes) => notes.copyWith(
          files: {
            '/otb/weekend.pgn': {'a'},
          },
        ),
      );
      file = File(p.join(root.path, 'Docs', 'games_library', 'my_games.json'));
      before = file.readAsStringSync();
    });

    /// Asks for one change while [plan] goes wrong, then for the same again.
    Future<void> isRefusedOnce(FaultPlan plan, String kept) async {
      final run = await FaultyDisk(root).run(plan, () async {
        final store = notesIn('Docs');
        final changed = await store.update((n) => n.copyWith(fresh: {'b'}));
        return (changed: changed, left: file.readAsStringSync());
      });
      final end = run.end;
      if (end is! Returned<({MyGamesNotes? changed, String left})>) {
        fail('the run ended $end');
      }
      expect(end.value.changed, isNull);
      expect(end.value.left, kept);
      expect(
        (await notesIn('Docs').update((n) => n.copyWith(fresh: {'b'})))!.fresh,
        {'b'},
      );
    }

    test('because the disk would not read it leaves it as it is', () async {
      await isRefusedOnce(
        FaultPlan.where(
          (op) => op.kind == IoKind.read && op.path == file.path,
          const FailBefore(IoError.eio),
        ),
        before,
      );
      expect((await notesIn('Docs').read()).files, {
        '/otb/weekend.pgn': {'a'},
      });
    });

    test('because a file that is not notes would not move aside leaves it '
        'where it is', () async {
      const foreign = '{"format": "somebody else';
      file.writeAsStringSync(foreign);
      await isRefusedOnce(
        FaultPlan.where(
          (op) => op.kind == IoKind.rename && op.path == file.path,
          const FailBefore(IoError.eacces),
        ),
        foreign,
      );
      final kept = [
        for (final entity in support.listSync(recursive: true))
          if (entity is File) entity.readAsStringSync(),
      ];
      expect(kept, contains(foreign));
    });
  });
}
