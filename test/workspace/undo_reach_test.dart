import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/backup_history.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:chess_auto_prep/workspace/document/undo_history.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../storage/store_fixture.dart';

/// Undo and redo over the real store, whose kept versions thin out with age:
/// a step puts back only what the store still has, so whatever undo or redo
/// can reach stays, however old it is and however much was saved since.
void main() {
  late StoreFixture disk;
  late DocumentSaver saver;
  late DocumentSession session;
  final original = oneGame('1. e4 e5');
  final e4 = NodePath.of(const [0]);
  var notes = 0;

  setUp(() async {
    disk = await StoreFixture.create();
    saver = DocumentSaver(disk.store, delay: Duration.zero);
    session = DocumentSession(disk.store, saver);
    final ref = disk.ref('repertoires/KID/Main.pgn');
    await disk.put(ref, original);
    await session.open(ChapterRef.at(ref.path));
  });
  tearDown(() async {
    session.dispose();
    saver.dispose();
    await disk.dispose();
  });

  String words() => writeChapter(session.chapter!);

  Future<void> saves(int count) async {
    for (var n = 0; n < count; n++) {
      session.setComment(e4, 'Note ${notes++}');
      await saver.flush();
      expect(saver.settled, isTrue);
    }
  }

  /// Thins as a save would two years from now.
  Future<void> yearsPass() async {
    final id = p.basename(disk.backupFolder(session.source!).path);
    await BackupHistory(disk.store.recovery).archive.thin(
      id,
      now: DateTime.now().toUtc().add(const Duration(days: 730)),
    );
  }

  Future<void> undo(int count) async {
    for (var n = 0; n < count; n++) {
      expect(await session.undo(), isA<Restored>(), reason: 'undo ${n + 1}');
    }
  }

  test('every save undo keeps can be taken back and made again years '
      'later', () async {
    await saves(UndoHistory.depth);
    final last = words();
    await yearsPass();
    await undo(UndoHistory.depth);
    expect(words(), original);
    expect(session.canUndo, isFalse);
    await yearsPass();
    for (var n = 0; n < UndoHistory.depth; n++) {
      expect(await session.redo(), isA<Restored>(), reason: 'redo ${n + 1}');
    }
    expect(words(), last);
    expect(session.canRedo, isFalse);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('so can the oldest one, under any number of saves undone and made '
      'anew', () async {
    for (var round = 0; round < 3; round++) {
      await saves(UndoHistory.leastDepth + 5);
      await undo(UndoHistory.leastDepth + 4);
    }
    await saves(1);
    await yearsPass();
    var steps = 0;
    while (session.canUndo) {
      expect(await session.undo(), isA<Restored>(), reason: 'undo ${++steps}');
    }
    expect(words(), original);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
