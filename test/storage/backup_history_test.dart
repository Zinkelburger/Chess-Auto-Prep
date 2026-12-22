import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/storage/backup_history.dart';
import 'package:chess_auto_prep/storage/backups.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/undo_reach.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'store_fixture.dart';

const _twoYears = Duration(days: 730);

void main() {
  late StoreFixture disk;
  setUp(() async => disk = await StoreFixture.create());
  tearDown(() => disk.dispose());

  test('a new chapter has empty history without creating an archive', () async {
    final ref = disk.ref('repertoires/Main/Main.pgn');
    await disk.put(ref, oneGame('1. e4'));
    final history = BackupHistory(disk.store.recovery);
    expect(await history.versions(ref), isEmpty);
    expect(await disk.backupFolder(ref).exists(), isFalse);
  });

  test(
    'history previews verified saved bytes and refuses a corrupted copy',
    () async {
      final ref = disk.ref('repertoires/Main/Main.pgn');
      final old = oneGame('1. e4');
      final revision = await disk.put(ref, old);
      await disk.edit(ref, oneGame('1. d4'), revision);
      final history = BackupHistory(disk.store.recovery);
      final version = (await history.versions(ref)).single;
      expect(await history.text(ref, version), old);
      await File(
        p.join(disk.backupFolder(ref).path, version.file),
      ).writeAsString('changed');
      await expectLater(history.text(ref, version), throwsFormatException);
      expect(await File(ref.path).readAsString(), oneGame('1. d4'));
    },
  );

  /// Puts [ages] of versions, oldest first, beside [ref] as a store that ran
  /// for a while would have left them.
  Future<void> aged(DocumentRef ref, List<Duration> ages) async {
    final folder = disk.backupFolder(ref);
    await folder.create(recursive: true);
    final now = DateTime.now().toUtc();
    final versions = [
      for (final (i, age) in ages.indexed)
        BackupVersion(
          file: 'version-$i.pgn',
          time: now.subtract(age),
          size: 1,
          hash: '$i'.padLeft(64, 'a'),
        ),
    ];
    for (final version in versions) {
      await File(p.join(folder.path, version.file)).writeAsString('x');
    }
    await File(p.join(folder.path, 'index.json')).writeAsString(
      jsonEncode({
        'versions': [for (final version in versions) version.toJson()],
      }),
    );
  }

  /// Waits for the thinning a save leaves behind it.
  Future<List<BackupVersion>> settled(DocumentRef ref, int count) async {
    final history = BackupHistory(disk.store.recovery);
    for (var i = 0; i < 100; i++) {
      final versions = await history.versions(ref);
      if (versions.length == count) return versions;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return history.versions(ref);
  }

  test('a save thins out old versions, and keeps the ends and the last two '
      'hours', () async {
    final ref = disk.ref('repertoires/Main/Main.pgn');
    final revision = await disk.put(ref, oneGame('1. e4'));
    await aged(ref, [
      // A year of saves, a few seconds apart, on one day long ago.
      const Duration(days: 365),
      for (var i = 50; i > 0; i--) Duration(days: 300, seconds: i),
      for (var i = 50; i > 0; i--) Duration(minutes: i),
    ]);
    expect(await disk.edit(ref, oneGame('1. d4'), revision), isA<Saved>());
    final kept = await settled(ref, 53);
    // The first, one or two weeks of the long day, 50 recent, the new one.
    expect(kept.length, inInclusiveRange(53, 54));
    expect(kept.last.file, 'version-0.pgn');
    expect(kept.where((v) => v.file == 'version-50.pgn'), hasLength(1));
    expect(await File(ref.path).readAsString(), oneGame('1. d4'));
    final files = {
      for (final entry in disk.backupFolder(ref).listSync())
        p.basename(entry.path),
    };
    expect(files, {'index.json', for (final v in kept) v.file});
  });

  test(
    'a save that cannot thin its old versions is saved all the same',
    () async {
      final ref = disk.ref('repertoires/Main/Main.pgn');
      final revision = await disk.put(ref, oneGame('1. e4'));
      await aged(ref, [
        for (var i = 9; i > 0; i--) Duration(days: 300, seconds: i),
      ]);
      // A version that is a folder cannot be deleted as a file, nor listed.
      final odd = p.join(disk.backupFolder(ref).path, 'version-4.pgn');
      await File(odd).delete();
      await Directory(odd).create();
      expect(await disk.edit(ref, oneGame('1. d4'), revision), isA<Saved>());
      await settled(ref, 4);
      expect(Directory(odd).existsSync(), isTrue);
    },
  );

  test(
    'undo and redo reach a version however old the clock makes it',
    () async {
      final ref = disk.ref('repertoires/Main/Main.pgn');
      var revision = await disk.put(ref, oneGame('1. a3'));
      final archive = BackupHistory(disk.store.recovery).archive;
      final id = p.basename(disk.backupFolder(ref).path);
      final texts = [oneGame('1. a3')];
      for (final move in ['a4', 'b3', 'b4', 'c3', 'c4', 'd3', 'd4', 'e3']) {
        final saved = await disk.edit(ref, oneGame('1. $move'), revision);
        revision = (saved as Saved).receipt.committed;
        texts.add(oneGame('1. $move'));
      }
      UndoReach.hold(
        texts,
        () => [
          for (final text in texts)
            sha256.convert(utf8.encode(text)).toString(),
        ],
      );
      addTearDown(() => UndoReach.release(texts));
      await archive.thin(id, now: DateTime.now().toUtc().add(_twoYears));
      for (final text in texts.reversed.skip(1)) {
        final back = await disk.restore(ref, text, revision);
        expect(back, isA<Saved>(), reason: text);
        revision = (back as Saved).receipt.committed;
        await archive.thin(id, now: DateTime.now().toUtc().add(_twoYears));
      }
      for (final text in texts.skip(1)) {
        final forth = await disk.restore(ref, text, revision);
        expect(forth, isA<Saved>(), reason: text);
        revision = (forth as Saved).receipt.committed;
        await archive.thin(id, now: DateTime.now().toUtc().add(_twoYears));
      }
    },
  );

  test('a file outside Documents, or a path spelled with .., has no '
      'history', () async {
    final history = BackupHistory(disk.store.recovery);
    final outside = DocumentRef(
      p.join(p.dirname(disk.documents.path), 'Elsewhere.pgn'),
    );
    await expectLater(
      history.versions(outside),
      throwsA(isA<FileSystemException>()),
    );
    final dotted = DocumentRef(
      p.join(disk.documents.path, 'repertoires', '..', 'Main.pgn'),
    );
    await expectLater(
      history.versions(dotted),
      throwsA(isA<FileSystemException>()),
    );
  });
}
