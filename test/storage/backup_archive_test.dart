// The archive of kept versions, read and tidied directly.
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/storage/backups.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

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
    final later = DateTime.now().toUtc().add(const Duration(days: 365));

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
      await archive.thin(id, now: later);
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
      await archive.thin(id, now: later);
      final files = {for (final v in await archive.versions(id)) v.file};
      expect(files, contains(all[3].file));
      expect(Link(pathOf(id, all[3])).existsSync(), isTrue);
      expect(elsewhere.readAsStringSync(), 'mine');
    });

    test('leaves a list it cannot read for the next save to repair', () async {
      final all = await keepMany();
      final index = File(p.join(archive.folderFor(id).path, 'index.json'))
        ..writeAsStringSync('{"versions": [');
      expect(await archive.thin(id, now: later), 0);
      expect(index.readAsStringSync(), '{"versions": [');
      for (final version in all) {
        expect(File(pathOf(id, version)).existsSync(), isTrue);
      }
    });

    test('a document without versions has nothing to thin', () async {
      expect(await archive.thin(id, now: later), 0);
      expect(archive.folderFor(id).existsSync(), isFalse);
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
