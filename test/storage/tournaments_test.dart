import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate' show ReceivePort;

import 'package:chess_auto_prep/app/environment.dart';
import 'package:chess_auto_prep/chess/tournament/config.dart';
import 'package:chess_auto_prep/chess/tournament/result.dart';
import 'package:chess_auto_prep/storage/pgn_file_import.dart';
import 'package:chess_auto_prep/storage/pgn_file_store.dart';
import 'package:chess_auto_prep/storage/tournaments.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/faulty_disk/fault_plan.dart';
import '../support/faulty_disk/faulty_disk.dart';
import '../support/faulty_disk/io_trace.dart';
import 'store_fixture.dart';

void main() {
  late StoreFixture files;
  late FileTournaments store;
  late Directory root;
  var fail = false;
  Tournament initial() => Tournament({
    'version': 1,
    'id': 'test',
    'createdAt': '2026-09-27',
    'status': 'pending',
    'config': {
      'name': 'Match',
      'engines': [
        TournamentEngine.bundled().json,
        TournamentEngine.bundled().json,
      ],
    },
    'games': <Object>[],
  });
  const pgn = '[Event "Match"]\n[Result "*"]\n\n1. e4 *\n';
  setUp(() async {
    fail = false;
    files = await StoreFixture.create();
    root = Directory(p.join(files.documents.path, 'engine_tournaments'));
    store = FileTournaments(
      root: root,
      support: files.support,
      documents: files.store,
      afterPgn: () async {
        if (fail) throw StateError('simulated crash');
      },
    );
  });
  tearDown(() => files.dispose());
  test('saves the first tournament game when Documents is a symlink', () async {
    final link = Link(p.join(files.root.path, 'linked-documents'));
    await link.create(files.documents.path);
    final env = AppEnvironment.native(
      documents: Directory(link.path),
      support: files.support,
    );
    addTearDown(env.close);
    final tournaments = env.tournaments!;
    final before = initial();
    expect(
      await tournaments.create(before),
      isA<TournamentSaved<Tournament>>(),
    );

    const gamePgn =
        '[Event "Match"]\n[Result "0-1"]\n\n1. f3 e5 2. g4 Qh4# 0-1\n';
    final after = before.changed({
      'status': 'running',
      'games': [
        {'gameIndex': 0, 'result': 'blackWins'},
      ],
    });
    final saved = await tournaments.save(
      before,
      after,
      gamePgn,
      expectedPgn: null,
    );
    expect(saved, isA<TournamentSaved<Tournament>>());
    final games = File(p.join(root.path, before.id, 'games.pgn'));
    expect(await games.readAsBytes(), utf8.encode(gamePgn));
    final path = tournaments.games(before.id).path;
    final opened = await env.fileImport.insideDocuments(path) as FileToOpen;
    expect(opened.copied, isFalse);
    expect(opened.path, path);
  }, skip: Platform.isWindows ? 'symlink privileges not assumed' : false);
  test('a run is live while its process plays it, and not after', () async {
    FileTournaments copy() => FileTournaments(
      root: root,
      support: files.support,
      documents: files.store,
    );
    Future<Tournament> seenBy(FileTournaments copy) async =>
        (await copy.list() as TournamentSaved<List<Tournament>>).value.single;
    final other = copy();
    await store.create(initial());
    expect((await seenBy(store)).live, isTrue);
    expect((await seenBy(other)).live, isTrue);
    final before = File(p.join(root.path, 'test', 'tournament.json'));
    final bytes = before.readAsBytesSync();
    store.left('test');
    expect((await seenBy(other)).live, isFalse);
    expect((await seenBy(store)).status, 'pending');
    expect(before.readAsBytesSync(), bytes, reason: 'looking writes nothing');
  });

  test('a finished run is never live', () async {
    final before = initial();
    await store.create(before);
    await store.save(
      before,
      before.changed({'status': 'completed'}),
      pgn,
      expectedPgn: null,
    );
    final listed = await store.list() as TournamentSaved<List<Tournament>>;
    expect(listed.value.single.live, isFalse);
  });

  test(
    'a run whose process was killed is not live, and its games stay',
    () async {
      final child = await Process.start('dart', [
        'run',
        '--packages=${p.join(Directory.current.path, '.dart_tool', 'package_config.json')}',
        'test/storage/harness/tournament_player.dart',
        root.path,
        files.support.path,
        files.documents.path,
      ], workingDirectory: Directory.current.path);
      addTearDown(() => child.kill(ProcessSignal.sigkill));
      unawaited(stderr.addStream(child.stderr));
      final player = await child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .firstWhere((line) => line.startsWith('playing '))
          .timeout(const Duration(minutes: 2));
      Future<Tournament> listed() async =>
          (await store.list() as TournamentSaved<List<Tournament>>)
              .value
              .single;
      expect((await listed()).live, isTrue);
      Process.killPid(int.parse(player.substring(8)), ProcessSignal.sigkill);
      await child.exitCode;
      for (var i = 0; i < 100 && (await listed()).live; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final left = await listed();
      expect((left.live, left.status), (false, 'running'));
      final folder = Directory(p.join(root.path, 'test'));
      expect(
        {
          for (final file in folder.listSync())
            p.basename(file.path): file.statSync().size == 0,
        },
        {
          'tournament.json': false,
          'games.pgn': false,
          '.playing.sqlite3': true,
        },
      );
      expect(left.games.single.result, '1-0');
      expect(
        await File(store.games('test').path).readAsString(),
        contains('1. e4 1-0'),
      );
    },
  );

  test(
    'one damaged record reports its name without hiding other tournaments',
    () async {
      await store.create(initial());
      final broken = await Directory(p.join(root.path, 'broken')).create();
      await File(
        p.join(broken.path, 'tournament.json'),
      ).writeAsString('{broken');
      final result = await store.list() as TournamentSaved<List<Tournament>>;
      expect(result.value.map((t) => t.id), ['test']);
      expect(result.warnings.single, contains('broken'));
      expect(
        await File(p.join(broken.path, 'tournament.json')).readAsString(),
        '{broken',
      );
    },
  );
  test(
    'create, save and retry are idempotent; trash retains both files',
    () async {
      final before = initial();
      final after = before.changed({'status': 'completed'});
      expect(await store.create(before), isA<TournamentSaved<Tournament>>());
      expect(await store.create(before), isA<TournamentSaved<Tournament>>());
      expect(
        await store.save(before, after, pgn, expectedPgn: null),
        isA<TournamentSaved<Tournament>>(),
      );
      expect(
        await store.save(before, after, pgn, expectedPgn: null),
        isA<TournamentSaved<Tournament>>(),
      );
      expect(await store.remove(after), isA<TournamentSaved<void>>());
      final trash = await Directory(p.join(root.path, '.trash')).list().single;
      expect(await File(p.join(trash.path, 'games.pgn')).readAsString(), pgn);
      expect(
        await File(p.join(trash.path, 'tournament.json')).exists(),
        isTrue,
      );
    },
  );
  test(
    'restart completes metadata after crash between PGN and metadata',
    () async {
      final before = initial();
      final after = before.changed({'status': 'completed'});
      await store.create(before);
      fail = true;
      expect(
        await store.save(before, after, pgn, expectedPgn: null),
        isA<TournamentFailed<Tournament>>(),
      );
      expect(await File(store.games('test').path).readAsString(), pgn);
      fail = false;
      final read = await store.list() as TournamentSaved<List<Tournament>>;
      expect(read.value.single.status, 'completed');
      expect(
        await File(p.join(root.path, 'test', '.v2-pending.json')).exists(),
        isFalse,
      );
    },
  );
  test(
    'games that cannot be read for now keep the record for the next access',
    () async {
      final before = initial();
      final after = before.changed({'status': 'completed'});
      await store.create(before);
      fail = true;
      await store.save(before, after, pgn, expectedPgn: null);
      fail = false;
      final games = store.games('test').path;
      final record = File(p.join(root.path, 'test', '.v2-pending.json'));
      await Process.run('chmod', ['000', games]);
      final TournamentSaved<List<Tournament>> held;
      try {
        held = await store.list() as TournamentSaved<List<Tournament>>;
      } finally {
        await Process.run('chmod', ['644', games]);
      }
      expect(held.value, isEmpty);
      expect(held.warnings.single, contains('test'));
      expect(await record.exists(), isTrue);
      expect(files.quarantined(), isEmpty);

      final read = await store.list() as TournamentSaved<List<Tournament>>;
      expect(read.value.single.status, 'completed');
      expect(await File(games).readAsString(), pgn);
      expect(await record.exists(), isFalse);
      expect(files.quarantined(), isEmpty);
    },
    skip: !Platform.isLinux || Platform.environment['USER'] == 'root'
        ? 'requires Linux permissions without root'
        : false,
  );
  test(
    'external PGN edit blocks save without discarding either version',
    () async {
      final before = initial();
      await store.create(before);
      final after = before.changed({'status': 'running'});
      await store.save(before, after, pgn, expectedPgn: null);
      const external = '[Event "External"]\n\n1. d4 *\n';
      await File(store.games('test').path).writeAsString(external);
      expect(
        await store.save(
          after,
          after.changed({'status': 'completed'}),
          pgn,
          expectedPgn: pgn,
        ),
        isA<TournamentFailed<Tournament>>(),
      );
      expect(await File(store.games('test').path).readAsString(), external);
    },
  );
  test('checkpoints journal the new PGN once and leave no record', () async {
    var saved = initial();
    await store.create(saved);
    String? games;
    for (var n = 1; n <= 3; n++) {
      final next = saved.changed({
        'status': 'running',
        'games': [
          for (var i = 0; i < n; i++) {'gameIndex': i},
        ],
      });
      final text = [for (var i = 0; i < n; i++) pgn].join('\n');
      final result = await store.save(saved, next, text, expectedPgn: games);
      expect(result, isA<TournamentSaved<Tournament>>());
      saved = next;
      games = text;
    }
    expect(await File(store.games('test').path).readAsString(), games);
    final read = await store.list() as TournamentSaved<List<Tournament>>;
    expect(read.value.single.games.length, 3);
    final record = File(p.join(root.path, 'test', '.v2-pending.json'));
    expect(await record.exists(), isFalse);

    fail = true;
    final done = saved.changed({'status': 'completed'});
    await store.save(saved, done, '$games\n$pgn', expectedPgn: games);
    final journal = jsonDecode(await record.readAsString()) as Map;
    expect(journal['version'], 2);
    expect(journal.containsKey('pgnBefore'), isFalse);
    expect(
      journal['pgnBeforeSha256'],
      sha256.convert(utf8.encode(games!)).toString(),
    );
    expect(journal['pgnAfter'], '$games\n$pgn');
  });
  test('records left by a crash recover', () async {
    final before = initial();
    final after = before.changed({'status': 'running'});
    final record = File(p.join(root.path, 'test', '.v2-pending.json'));
    final metadata = File(p.join(root.path, 'test', 'tournament.json'));
    Map<String, Object?> journal(String? pgnBefore) => {
      'version': 2,
      'before': metadata.readAsStringSync(),
      'after': jsonEncode({...after.json, 'timeLabel': after.config.timeLabel}),
      if (pgnBefore != null)
        'pgnBeforeSha256': sha256.convert(utf8.encode(pgnBefore)).toString(),
      'pgnAfter': pgn,
    };

    const earlier = '[Event "Match"]\n[Result "*"]\n\n*\n';
    await store.create(before);
    await files.put(store.games('test'), earlier);
    await record.writeAsString(jsonEncode(journal(earlier)));
    final done = after.changed({'status': 'completed'});
    expect(
      await store.save(after, done, '$pgn\n$pgn', expectedPgn: pgn),
      isA<TournamentSaved<Tournament>>(),
    );
    expect(await File(store.games('test').path).readAsString(), '$pgn\n$pgn');
    expect(await record.exists(), isFalse);
    expect(await store.remove(done), isA<TournamentSaved<void>>());
    final first = await Directory(
      p.join(root.path, '.trash'),
    ).list().map((e) => e.path).toList();

    await store.create(before);
    await record.writeAsString(jsonEncode(journal(null)));
    expect(await store.remove(after), isA<TournamentSaved<void>>());
    final trash = await Directory(
      p.join(root.path, '.trash'),
    ).list().map((e) => e.path).where((e) => !first.contains(e)).single;
    expect(await File(p.join(trash, 'games.pgn')).readAsString(), pgn);
    expect(
      jsonDecode(await File(p.join(trash, 'tournament.json')).readAsString()),
      containsPair('status', 'running'),
    );
  });
  test(
    'a record whose earlier PGN matches neither text is set aside',
    () async {
      final before = initial();
      await store.create(before);
      await files.put(store.games('test'), '1. d4 *\n');
      final record = File(p.join(root.path, 'test', '.v2-pending.json'));
      await record.writeAsString(
        jsonEncode({
          'version': 2,
          'before': File(
            p.join(root.path, 'test', 'tournament.json'),
          ).readAsStringSync(),
          'after': jsonEncode(before.changed({'status': 'running'}).json),
          'pgnBeforeSha256': sha256.convert(utf8.encode('other')).toString(),
          'pgnAfter': pgn,
        }),
      );
      await store.list();
      expect(await File(store.games('test').path).readAsString(), '1. d4 *\n');
      expect(await record.exists(), isFalse);
      final entries = await files.support
          .list(recursive: true)
          .where((e) => e is File)
          .toList();
      expect(entries.any((e) => e.path.contains('quarantine')), isTrue);
    },
  );
  for (final field in ['after', 'pgnAfter']) {
    test('a record whose $field is not text is set aside', () async {
      final before = initial();
      await store.create(before);
      await files.put(store.games('test'), '1. d4 *\n');
      final record = File(p.join(root.path, 'test', '.v2-pending.json'));
      await record.writeAsString(
        jsonEncode({
          'version': 2,
          'before': File(
            p.join(root.path, 'test', 'tournament.json'),
          ).readAsStringSync(),
          'after': jsonEncode(before.changed({'status': 'running'}).json),
          'pgnBeforeSha256': sha256
              .convert(utf8.encode('1. d4 *\n'))
              .toString(),
          'pgnAfter': pgn,
          field: 5,
        }),
      );
      await store.list();
      expect(await File(store.games('test').path).readAsString(), '1. d4 *\n');
      expect(await record.exists(), isFalse);
      final entries = await files.support
          .list(recursive: true)
          .where((e) => e is File)
          .toList();
      expect(entries.any((e) => e.path.contains('quarantine')), isTrue);
    });
  }
  test(
    'conflicting recovery quarantines its complete record and preserves PGN',
    () async {
      final before = initial();
      await store.create(before);
      fail = true;
      await store.save(
        before,
        before.changed({'status': 'completed'}),
        pgn,
        expectedPgn: null,
      );
      final file = File(store.games('test').path);
      await file.writeAsString('1. d4 *\n');
      fail = false;
      await store.list();
      expect(await file.readAsString(), '1. d4 *\n');
      expect(
        await File(p.join(root.path, 'test', '.v2-pending.json')).exists(),
        isFalse,
      );
      final entries = await files.support
          .list(recursive: true)
          .where((e) => e is File)
          .toList();
      expect(entries.any((e) => e.path.contains('quarantine')), isTrue);
    },
  );
  test('tournament.json names its time control as the app does, and a file '
      'written before that is still the same tournament', () async {
    final before = initial();
    await store.create(before);
    final metadata = File(p.join(root.path, 'test', 'tournament.json'));
    Map<String, Object?> onDisk() =>
        jsonDecode(metadata.readAsStringSync()) as Map<String, Object?>;
    expect(onDisk()['timeLabel'], before.config.timeLabel);

    await metadata.writeAsString(jsonEncode(before.json));
    final after = before.changed({'status': 'completed'});
    expect(
      await store.save(before, after, pgn, expectedPgn: null),
      isA<TournamentSaved<Tournament>>(),
    );
    expect(onDisk()['status'], 'completed');
    expect(onDisk()['timeLabel'], '2 s / move');
  });
  test('registry preserves unknown fields and refuses stale writes', () async {
    final engine = TournamentEngine({
      ...TournamentEngine.bundled().json,
      'future': {'preserve': true},
    });
    await store.saveEngines([], [engine]);
    final read =
        await store.engines() as TournamentSaved<List<TournamentEngine>>;
    expect(read.value.single.json['future'], {'preserve': true});
    await File(p.join(root.path, 'engines.json')).writeAsString(
      jsonEncode([
        {'id': 'external', 'name': 'External'},
      ]),
    );
    expect(
      await store.saveEngines([engine], []),
      isA<TournamentFailed<void>>(),
    );
    expect(
      await File(p.join(root.path, 'engines.json')).readAsString(),
      contains('External'),
    );
  });

  test('a registry another program deleted is not written over from a stale '
      'list', () async {
    final engine = TournamentEngine.bundled();
    expect(
      await store.saveEngines([engine], [engine, engine]),
      isA<TournamentFailed<void>>(),
    );
    expect(File(p.join(root.path, 'engines.json')).existsSync(), isFalse);
  });

  test('an unreadable registry is set aside, and a new one can be '
      'saved', () async {
    final registry = File(p.join(root.path, 'engines.json'));
    await registry.create(recursive: true);
    await registry.writeAsString('not json');
    final read =
        await store.engines() as TournamentSaved<List<TournamentEngine>>;
    expect(read.value, isEmpty);
    expect(read.warnings.single, contains('set aside'));
    expect(registry.existsSync(), isFalse);
    final kept = await files.support
        .list(recursive: true)
        .where((e) => e is File && e.path.contains('quarantine'))
        .cast<File>()
        .toList();
    expect(await kept.single.readAsString(), 'not json');

    final engine = TournamentEngine.bundled();
    expect(await store.saveEngines([], [engine]), isA<TournamentSaved<void>>());
    expect(jsonDecode(await registry.readAsString()), [engine.json]);

    await registry.writeAsString('{}');
    expect(
      await store.saveEngines([engine], []),
      isA<TournamentFailed<void>>(),
      reason: 'a stale list is not written over the set-aside registry',
    );
    expect(registry.existsSync(), isFalse);
    expect(await store.saveEngines([], [engine]), isA<TournamentSaved<void>>());
  });

  group('a create killed half way through putting a new file in place', () {
    // On POSIX the new name is linked to the staged copy before the staged
    // name goes; a kill between the two leaves a file with two names.
    FaultPlan midway(String name) => FaultPlan.where(
      (op) => op.kind == IoKind.publishNew && p.basename(op.to!) == name,
      const CrashMidway(),
    );

    /// The store as the next start makes it.
    FileTournaments restarted() => FileTournaments(
      root: root,
      support: files.support,
      documents: PgnFileStore(
        documents: files.documents,
        support: files.support,
      ),
    );

    test('a results record is finished by the next list', () async {
      final before = initial();
      await store.create(before);
      final after = before.changed({'status': 'completed'});
      final run = await FaultyDisk(files.root).run(
        midway('.v2-pending.json'),
        () => store.save(before, after, pgn, expectedPgn: null),
      );
      expect(run.end, isA<Crashed<Object?>>());
      final listed =
          await restarted().list() as TournamentSaved<List<Tournament>>;
      expect(listed.warnings, isEmpty);
      expect(listed.value.single.status, 'completed');
      expect(
        File(p.join(root.path, 'test', '.v2-pending.json')).existsSync(),
        isFalse,
      );
    });

    test(
      'a new tournament is listed, and creating it again succeeds',
      () async {
        final run = await FaultyDisk(
          files.root,
        ).run(midway('tournament.json'), () => store.create(initial()));
        expect(run.end, isA<Crashed<Object?>>());
        final again = restarted();
        expect(
          await again.create(initial()),
          isA<TournamentSaved<Tournament>>(),
        );
        final listed = await again.list() as TournamentSaved<List<Tournament>>;
        expect(listed.warnings, isEmpty);
        expect(listed.value.single.id, 'test');
      },
    );

    test('a new engine registry is read, not set aside', () async {
      final engine = TournamentEngine.bundled();
      final run = await FaultyDisk(
        files.root,
      ).run(midway('engines.json'), () => store.saveEngines([], [engine]));
      expect(run.end, isA<Crashed<Object?>>());
      final read =
          await restarted().engines()
              as TournamentSaved<List<TournamentEngine>>;
      expect(read.warnings, isEmpty);
      expect(read.value, hasLength(1));
      expect(
        Directory(
          p.join(files.support.path, 'recovery-quarantine'),
        ).existsSync(),
        isFalse,
      );
    });
  });

  test('the games file is named without touching the disk, so a screen '
      'building on a failing disk does not throw', () async {
    final run = await FaultyDisk(files.root).run(
      lastingFault((op) => op.kind == IoKind.stat, IoError.eio),
      () async => store.games('test').path,
    );
    expect(run.end, isA<Returned<String>>());
  });

  test('a tournament id that is a path is refused', () {
    for (final id in ['a/b', r'a\b']) {
      expect(() => store.games(id), throwsFormatException, reason: id);
    }
  });
  test('final positions are read on another isolate, whatever the store '
      'holds besides', () async {
    // The store holds things no isolate can be sent (the app's owners hold
    // pending futures): a port stands in for them here. Only the PGN may
    // cross.
    final port = ReceivePort();
    addTearDown(port.close);
    store = FileTournaments(
      root: root,
      support: files.support,
      documents: files.store,
      afterPgn: () async => port.hashCode,
    );
    final before = initial();
    await store.create(before);
    await store.save(
      before,
      before.changed({'status': 'completed'}),
      pgn,
      expectedPgn: null,
    );
    final read = await store.positions('test');
    expect(
      read,
      isA<TournamentSaved<List<String?>>>().having((r) => r.value, 'value', [
        'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
      ]),
    );
  });

  test('final positions that cannot be read say so in a sentence', () async {
    await store.create(initial());
    final games = await File(store.games('test').path).create(recursive: true);
    await games.writeAsString(pgn);
    await Process.run('chmod', ['000', games.path]);
    addTearDown(() => Process.run('chmod', ['644', games.path]));
    final read = await store.positions('test');
    expect(
      read,
      isA<TournamentFailed<List<String?>>>().having(
        (r) => r.message,
        'message',
        'Could not read the final positions.',
      ),
    );
  });
}
