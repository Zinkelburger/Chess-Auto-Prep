import 'dart:io';

import 'package:chess_auto_prep/storage/deleted_chapters.dart';
import 'package:chess_auto_prep/storage/recovery_gate.dart';
import 'package:chess_auto_prep/storage/study_files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory profile;
  late Directory root;
  late RecoveryGate recovery;

  setUp(() async {
    profile = await Directory.systemTemp.createTemp('v2-studies-');
    root = await Directory(p.join(profile.path, 'studies')).create();
    recovery = RecoveryGate(
      documents: profile,
      support: Directory(p.join(profile.path, 'Support')),
    );
  });

  tearDown(() => profile.delete(recursive: true));

  test('studies with an upper-case .PGN extension are listed', () async {
    await File(p.join(root.path, 'Opening.PGN')).writeAsString('*');
    await File(p.join(root.path, 'endgames.pgn')).writeAsString('*');
    await File(p.join(root.path, 'notes.txt')).writeAsString('');
    final listed =
        await StudyDirectory(root, recovery: recovery).list() as StudiesListed;
    expect(listed.studies.map((s) => s.name), ['endgames', 'Opening']);
  });

  test('a link inside the deleted folder is not a deleted chapter', () async {
    final trash = await Directory(p.join(root.path, recoveryFolder)).create();
    final outside = File(p.join(profile.path, 'outside.pgn'))
      ..writeAsStringSync('*');
    await File(
      p.join(trash.path, '1700000000000000-ab12-Kept.pgn'),
    ).writeAsString('*');
    Link(
      p.join(trash.path, '1700000000000001-cd34-Linked.pgn'),
    ).createSync(outside.path);
    final listed =
        await StudyDirectory(root, recovery: recovery).deleted()
            as DeletedChapters;
    expect(listed.chapters.map((c) => c.name), ['Kept']);
  });

  // Another drive holds the studies: with it unplugged the link leads
  // nowhere, which is not the same as having no studies.
  test('a studies link that leads nowhere is unreadable, not empty', () async {
    await root.delete();
    await Link(root.path).create(p.join(profile.path, 'unplugged', 'studies'));
    final studies = StudyDirectory(root, recovery: recovery);
    expect(await studies.list(), isA<StudiesUnreadable>());
    expect(await studies.deleted(), isA<DeletedUnreadable>());
  });

  test('a file named studies is unreadable, not empty', () async {
    await root.delete();
    await File(root.path).writeAsString('');
    final studies = StudyDirectory(root, recovery: recovery);
    expect(await studies.list(), isA<StudiesUnreadable>());
    expect(await studies.deleted(), isA<DeletedUnreadable>());
  });

  test('a studies folder not made yet holds no studies', () async {
    await root.delete();
    final studies = StudyDirectory(root, recovery: recovery);
    expect((await studies.list() as StudiesListed).studies, isEmpty);
    expect((await studies.deleted() as DeletedChapters).chapters, isEmpty);
  });
}
