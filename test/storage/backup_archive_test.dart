// The archive of kept versions, read and tidied directly.
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/storage/backups.dart';
import 'package:chess_auto_prep/storage/version_age.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/version_ages.dart';

const _years = Duration(days: 730);
const _torn = '{"versions": [';

void main() {
  late Directory temporary;
  late BackupArchive archive;
  final id = backupId('Course/Main.pgn');
  final otherId = backupId('Course/Other.pgn');

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('backup-archive-');
    archive = BackupArchive(Directory(p.join(temporary.path, 'backups')));
  });
  tearDown(() => temporary.delete(recursive: true));

  String hashOf(String text) => sha256.convert(utf8.encode(text)).toString();

  Future<BackupVersion> keep(String id, String text) async {
    final bytes = utf8.encode(text);
    expect(
      await archive.record(
        id: id,
        documentPath: '/Documents/$id.pgn',
        bytes: bytes,
        hash: hashOf(text),
      ),
      isA<BackupRecorded>(),
    );
    return (await archive.versions(id)).first;
  }

  String pathOf(String id, BackupVersion version) =>
      p.join(archive.folderFor(id).path, version.file);

  /// [texts] kept one after another by [clock], which [step] moves on before
  /// each, as [keep] would leave them, but written all at once: a save's
  /// flushes are too slow on a busy disk to make hundreds of.
  Future<void> keepAtOnce(
    List<String> texts,
    RunningClock clock,
    void Function() step,
  ) async {
    final folder = await archive.folderFor(id).create(recursive: true);
    final index = File(p.join(folder.path, 'index.json'));
    final json = index.existsSync()
        ? jsonDecode(index.readAsStringSync()) as Map<String, Object?>
        : <String, Object?>{'versions': <Object?>[]};
    var last = (await archive.versions(id)).firstOrNull;
    for (final text in texts) {
      step();
      final time = clock.now();
      last = BackupVersion(
        file: '${time.microsecondsSinceEpoch}-${hashOf(text)}.pgn',
        time: time,
        size: text.length,
        hash: hashOf(text),
        age: clock.after(last, time),
      );
      File(pathOf(id, last)).writeAsStringSync(text);
      (json['versions']! as List).add(last.toJson());
    }
    index.writeAsStringSync(jsonEncode(json));
  }

  test('a version is read only as it was listed, name and hash', () async {
    final kept = await keep(id, 'one');
    expect(utf8.decode(await archive.readVersion(id, kept)), 'one');
    final misnamed = BackupVersion(
      file: kept.file,
      time: kept.time,
      size: kept.size,
      hash: hashOf('another'),
    );
    await expectLater(
      archive.readVersion(id, misnamed),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('a version file swapped for a link is not read through it', () async {
    final kept = await keep(id, 'one');
    final copy = File(p.join(temporary.path, 'copy.pgn'))
      ..writeAsStringSync('one');
    File(pathOf(id, kept)).deleteSync();
    Link(pathOf(id, kept)).createSync(copy.path);
    await expectLater(
      archive.readVersion(id, kept),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('a version is found by the hash of its bytes, and only by it', () async {
    await keep(id, 'one');
    await keep(id, 'two');
    expect(
      (await archive.versionWithHash(id, hashOf('one')))?.hash,
      hashOf('one'),
    );
    expect(await archive.versionWithHash(id, hashOf('three')), isNull);
  });

  group('thinning', () {
    // Long after, when only the ends and one a week stay. The texts are
    // written past the archive, so this session's do not hold them.
    Future<int> thinLater() async {
      await letVersionsAge(archive.folderFor(id), const Duration(days: 365));
      return archive.thin(id);
    }

    Future<List<BackupVersion>> keepMany() async {
      final first = await keep(id, 'version 0');
      final start = first.time;
      final versions = [
        first,
        for (var i = 1; i < 12; i++)
          BackupVersion(
            file: 'v$i.pgn',
            time: start.add(Duration(seconds: i)),
            size: 'version $i'.length,
            hash: hashOf('version $i'),
          ),
      ];
      for (final (i, version) in versions.indexed) {
        File(pathOf(id, version)).writeAsStringSync('version $i');
      }
      File(p.join(archive.folderFor(id).path, 'index.json')).writeAsStringSync(
        jsonEncode({
          'versions': [for (final version in versions) version.toJson()],
        }),
      );
      return versions;
    }

    test('forgets a version whose file is already gone', () async {
      final all = await keepMany();
      File(pathOf(id, all[3])).deleteSync();
      await thinLater();
      final files = {for (final v in await archive.versions(id)) v.file};
      expect(files, containsAll([all.first.file, all.last.file]));
      expect(files.length, lessThan(5));
      for (final version in all) {
        expect(
          File(pathOf(id, version)).existsSync(),
          files.contains(version.file),
        );
      }
    });

    test('leaves a version that is a link, and what it points at', () async {
      final all = await keepMany();
      final elsewhere = File(p.join(temporary.path, 'elsewhere.pgn'))
        ..writeAsStringSync('mine');
      File(pathOf(id, all[3])).deleteSync();
      Link(pathOf(id, all[3])).createSync(elsewhere.path);
      await thinLater();
      final files = {for (final v in await archive.versions(id)) v.file};
      expect(files, contains(all[3].file));
      expect(Link(pathOf(id, all[3])).existsSync(), isTrue);
      expect(elsewhere.readAsStringSync(), 'mine');
    });

    test('at most every ten minutes the app runs, whatever the clock says; '
        'and nothing from its last two hours', () async {
      var now = DateTime.utc(2026, 12, 21, 20);
      var ran = Duration.zero;
      final clock = RunningClock(run: 'a', ran: () => ran, now: () => now);
      archive = BackupArchive(archive.root, clock: clock);
      void pass(Duration time, {Duration clock = Duration.zero}) {
        ran += time;
        now = now.add(time + clock);
      }

      await keepAtOnce(
        [for (var i = 0; i < 60; i++) 'version $i'],
        clock,
        () => pass(const Duration(minutes: 1)),
      );
      // Ahead by two years, and right again.
      for (final jump in [_years, -_years, -_years, _years]) {
        pass(const Duration(minutes: 1), clock: jump);
        await keep(id, 'after $jump at $ran');
        expect(archive.takeDue(), isEmpty);
        expect(await archive.thin(id), 0);
      }
      pass(const Duration(minutes: 110));
      await keep(id, 'nearly three hours on');
      expect(archive.takeDue(), [id]);
      expect(await archive.thin(id), greaterThan(40));
      pass(const Duration(minutes: 9), clock: _years);
      await keep(id, 'nine minutes later');
      expect(archive.takeDue(), isEmpty);
      pass(const Duration(minutes: 30));
      await keep(id, 'and half an hour');
      expect(archive.takeDue(), [id]);
    });

    test('leaves a list it cannot read for the next save to repair', () async {
      final all = await keepMany();
      final index = File(p.join(archive.folderFor(id).path, 'index.json'))
        ..writeAsStringSync(_torn);
      expect(await archive.thin(id), 0);
      expect(index.readAsStringSync(), _torn);
      for (final version in all) {
        expect(File(pathOf(id, version)).existsSync(), isTrue);
      }
    });

    test('a document without versions has nothing to thin', () async {
      expect(await archive.thin(id), 0);
      expect(archive.folderFor(id).existsSync(), isFalse);
    });
  });

  group('a clock that is wrong', () {
    var runs = 0;

    /// Another run of the app, its clock at [now]: versions a minute apart,
    /// the first and the last kept by saves, then a thinning.
    Future<void> session(DateTime now, int count, {String text = 'v'}) async {
      var ran = Duration.zero;
      final run = 'run ${runs++}';
      final clock = RunningClock(
        run: run,
        ran: () => ran,
        now: () => now.add(ran),
      );
      archive = BackupArchive(archive.root, clock: clock);
      void step() => ran += const Duration(minutes: 1);
      final texts = [for (var i = 0; i < count; i++) '$text $run $i'];
      step();
      await keep(id, texts.first);
      if (count > 2) {
        await keepAtOnce(texts.sublist(1, count - 1), clock, step);
      }
      if (count > 1) {
        step();
        await keep(id, texts.last);
      }
      await archive.thin(id);
    }

    Future<int> left() async => (await archive.versions(id)).length;
    final today = DateTime.utc(2026, 12, 21, 20);

    test('when a run starts takes nothing of the one before', () async {
      for (final wrong in [
        today.add(_years),
        DateTime.utc(1970),
        today.subtract(const Duration(days: 20)),
      ]) {
        await session(today, 40);
        await session(wrong, 40);
        expect(await left(), 80);
        // Put right again.
        await session(today.add(const Duration(hours: 3)), 40);
        expect(await left(), 120);
        await archive.folderFor(id).delete(recursive: true);
      }
    });

    test('years ahead makes no old version older', () async {
      await session(today, 300);
      final before = await left();
      expect(before, inInclusiveRange(120, 140));
      await session(today.add(_years), 1);
      expect(await left(), before + 1);
    });

    test('leaves the last text either side of the step', () async {
      await session(DateTime.utc(2020), 3, text: 'before');
      final before = (await archive.versions(id)).first;
      await session(today, 200, text: 'after');
      final kept = await archive.versions(id);
      expect(kept.length, lessThan(140));
      expect(kept.map((v) => v.file), contains(before.file));
    });

    test('never seen in a list from before ages were kept', () async {
      await session(today, 60);
      final index = File(p.join(archive.folderFor(id).path, 'index.json'));
      final json = jsonDecode(index.readAsStringSync()) as Map<String, Object?>;
      for (final entry in json['versions']! as List) {
        (entry as Map).remove('age');
        entry['mine'] = 1;
      }
      index.writeAsStringSync(jsonEncode(json));
      await session(today.add(_years), 100);
      expect(await left(), 160);
      final entries =
          (jsonDecode(index.readAsStringSync()) as Map)['versions'] as List;
      expect(entries.every((e) => (e as Map)['age'] is Map), isTrue);
      expect(entries.where((e) => (e as Map)['mine'] == 1), hasLength(60));
      // Two hours of work after them they thin like any other.
      await session(today.add(_years * 2), 125);
      expect(await left(), lessThan(200));
    });

    test('and an age nobody can read is as none at all', () async {
      await session(today, 3);
      final index = File(p.join(archive.folderFor(id).path, 'index.json'));
      for (final age in <Object?>[
        null,
        'x',
        <Object?>[],
        {'at': 'never', 'worked': 1},
        {'at': '2026-01-01', 'worked': -1},
        {'at': '2026-01-01', 'worked': 1.5},
        {'at': '2026-01-01', 'worked': 0, 'run': 3, 'ran': 'x', 'stretch': ''},
      ]) {
        final json =
            jsonDecode(index.readAsStringSync()) as Map<String, Object?>;
        ((json['versions']! as List)[1] as Map)['age'] = age;
        index.writeAsStringSync(jsonEncode(json));
        expect(await left(), 3);
        expect(await archive.thin(id), 0);
      }
    });
  });

  group('a merge', () {
    final moved = <String>[];
    setUp(moved.clear);
    // Records the versions moved; the emptied folder is moved aside too.
    Future<void> move(String from, String to) async {
      if (FileSystemEntity.isDirectorySync(from)) {
        await Directory(from).rename(to);
        return;
      }
      moved.add(p.basename(from));
      await File(from).rename(to);
    }

    Future<void> merge() => archive.merge(
      fromId: id,
      toId: otherId,
      documentPath: '/Documents/Course/Other.pgn',
      operationId: 'move-1',
      move: move,
    );

    test('moves the older versions across and lists both', () async {
      final old = await keep(id, 'old');
      await keep(otherId, 'new');
      await merge();
      expect(moved, [old.file]);
      expect(await archive.versions(otherId), hasLength(2));
    });

    test('forgets how long apart versions of the two lists were', () async {
      await keep(id, 'old');
      await letVersionsAge(archive.folderFor(id), const Duration(days: 9));
      await keep(otherId, 'new');
      await keep(otherId, 'newer');
      await merge();
      await keep(otherId, 'newest');
      expect((await archive.versions(otherId)).last.age!.worked, Duration.zero);
      expect(await archive.thin(otherId), 0);
    });

    test('never moves a version onto a name already taken there', () async {
      final old = await keep(id, 'old');
      await keep(otherId, 'new');
      File(pathOf(otherId, old)).writeAsStringSync('taken');
      final dangling = await keep(id, 'older still');
      Link(pathOf(otherId, dangling)).createSync('/nowhere/at/all');
      await merge();
      expect(moved, isEmpty);
      expect(File(pathOf(otherId, old)).readAsStringSync(), 'taken');
    });
  });
}
