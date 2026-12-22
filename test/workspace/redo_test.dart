import 'dart:convert';

import 'package:chess_auto_prep/chess/pgn/analysis_board.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart'
    show IoFailure, Opened;
import 'package:chess_auto_prep/ui/app_keys.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';
import '../support/scripted_store.dart';
import '../support/session_fixture.dart';

/// Redo makes the edit last taken back again, wherever undo works: a saved
/// file, held edits and the analysis board. Any new edit drops it.
void main() {
  late SessionFixture fixture;
  late DocumentSession session;
  final sicilian = NodePath.of([0]);

  setUp(() async {
    fixture = await openSession(blackChapter);
    session = fixture.session;
  });

  tearDown(() => fixture.dispose());

  Future<void> edit(String words) async {
    session.setComment(sicilian, words);
    await pumpEventQueue();
  }

  test('a save of edits that came to nothing is no step for undo', () async {
    await edit('Kept');
    final kept = fixture.onDisk;
    session
      ..holdsEdits = true
      ..setComment(sicilian, 'Tried')
      ..setComment(sicilian, 'Kept');
    session.keepHeld();
    await pumpEventQueue();
    expect(fixture.onDisk, kept);
    expect(await session.undo(), isA<Restored>());
    expect(fixture.onDisk, blackChapter);
    expect(session.canUndo, isFalse);
  });

  group('a saved file', () {
    test('redo puts each undone save back, a guarded save each time', () async {
      final versions = [fixture.onDisk];
      for (final words in ['A', 'B', 'C']) {
        await edit(words);
        versions.add(fixture.onDisk);
      }
      expect(session.canRedo, isFalse);
      for (var round = 0; round < 2; round++) {
        for (final version in versions.reversed.skip(1)) {
          expect(await session.undo(), isA<Restored>());
          expect(fixture.onDisk, version);
        }
        expect(session.canUndo, isFalse);
        for (final version in versions.skip(1)) {
          expect(await session.redo(), isA<Restored>());
          expect(fixture.onDisk, version);
          expect(fixture.saver.state, isA<Saved>());
        }
        expect(session.canRedo, isFalse);
        expect(session.commentAt(sicilian), 'C [%eval 0.30]');
      }
      expect(
        fixture.store.requestedSaves.last.scope,
        isA<RestoredVersion>(),
        reason: 'the store checks it is a version it kept',
      );
    });

    test('a new edit drops it at once', () async {
      await edit('A');
      await session.undo();
      expect(session.canRedo, isTrue);
      session.setComment(sicilian, 'instead');
      expect(session.canRedo, isFalse);
      await pumpEventQueue();
      expect(session.canRedo, isFalse);
      expect(await session.redo(), isA<UndoRefused>());
      expect(fixture.onDisk, contains('instead'));
    });

    test('is refused when the file changed underneath', () async {
      await edit('A');
      await session.undo();
      const other = '// Color: Black\n\n[Event "Other"]\n\n1. d4 *\n';
      fixture.externalEdit(other);
      expect(await session.redo(), isA<UndoRefused>());
      expect(fixture.onDisk, other);
      expect(fixture.saver.state, isA<SaveConflict>());
    });

    test('undo while the file is another writer\'s stays a conflict, whatever '
        'the disk says', () async {
      await edit('A');
      final ref = session.source!;
      const outside = '[Event "Outside"]\n\n1. a3 *\n';
      fixture.store.documents[ChapterRef.at(ref.path)] = Opened(
        outside,
        scriptedRevision(outside),
      );
      await edit('Not in the file');
      expect(fixture.saver.state, isA<SaveConflict>());
      fixture.store.saves.add(const IoFailure('The disk is full'));
      expect(await session.undo(), isA<UndoRefused>());
      expect(fixture.saver.state, isA<SaveConflict>());
      expect(session.commentAt(sicilian), contains('Not in the file'));
    });

    test('brings the cursor back to the move it brings back, unless it was '
        'moved meanwhile', () async {
      session.cursor.goTo(sicilian);
      session.playMove('c2c3');
      await pumpEventQueue();
      final added = session.cursor.value;
      await session.undo();
      expect(session.cursor.value, sicilian);
      await session.redo();
      expect(session.cursor.value, added);
      await session.undo();
      session.cursor.toStart();
      await session.redo();
      expect(session.cursor.value, const NodePath.root());
    });

    test('one the disk refused is retried as a redo', () async {
      await edit('A');
      final withA = fixture.onDisk;
      await session.undo();
      fixture.store.saves.add(const IoFailure('disk full'));
      expect(await session.redo(), isA<UndoRefused>());
      expect(fixture.saver.state, isA<SaveFailed>());
      await session.retrySave();
      expect(fixture.onDisk, withA);
      expect(session.commentAt(sicilian), 'A [%eval 0.30]');
      expect(session.canUndo, isTrue);
      expect(session.canRedo, isFalse);
    });

    /// Makes [change], takes it back, and types over the redo of it while
    /// that is going out.
    Future<void> typedOverRedo(void Function() change) async {
      change();
      await pumpEventQueue();
      final changed = fixture.onDisk;
      await session.undo();
      fixture.store.hold = true;
      final going = session.redo();
      await pumpEventQueue();
      session.setComment(sicilian, 'typed meanwhile');
      final wanted = session.chapter!;
      fixture.store.releaseAll(); // the redo
      await pumpEventQueue();
      expect(fixture.onDisk, changed);
      fixture.store.hold = false;
      fixture.store.releaseAll(); // the words behind it
      expect(await going, isA<UndoRefused>(), reason: 'the newer words won');
      await pumpEventQueue();
      final save = fixture.store.requestedSaves.last;
      expect(save.scope, isNot(isA<WholeDocument>()));
      expect(
        changeOutsideScope(
          previous: utf8.encode(changed),
          next: utf8.encode(save.text),
          scope: save.scope,
        ),
        isNull,
      );
      expect(session.chapter, same(wanted));
      expect(fixture.onDisk, contains('typed meanwhile'));
      expect(session.canRedo, isFalse);
    }

    test('words typed over a redo win and say what they change: a comment', () {
      return typedOverRedo(
        () => session.setComment(NodePath.of([0, 1]), 'the closed line'),
      );
    });

    test(
      'words typed over a redo win and say what they change: a new line',
      () {
        return typedOverRedo(() {
          session.cursor.goTo(sicilian);
          session.playMove('c2c3');
        });
      },
    );

    test('words typed over a redo win and say what they change: a deleted '
        'line', () {
      return typedOverRedo(() => deleteLine(session, 1));
    });
  });

  group('held edits', () {
    setUp(() {
      session.holdsEdits = true;
      session.cursor.goTo(NodePath.of([0, 0, 0, 0, 0]));
    });

    test('come back one at a time after all were taken back', () async {
      session.playMove('f3d4');
      session.playMove('g8f6');
      final end = session.cursor.value;
      await session.undo();
      await session.undo();
      expect(session.hasHeldEdits, isFalse);
      expect(session.canUndo, isFalse);
      expect(session.canRedo, isTrue);
      expect(await session.redo(), isA<Restored>());
      expect(session.cursor.currentMove?.san, 'Nxd4');
      expect(session.hasHeldEdits, isTrue);
      await session.redo();
      expect(session.cursor.value, end);
      expect(session.canRedo, isFalse);
      await pumpEventQueue();
      expect(fixture.store.requestedSaves, isEmpty);
      session.keepHeld();
      await pumpEventQueue();
      expect(fixture.onDisk, contains('cxd4 4. Nxd4 Nf6'));
    });

    test('a new edit drops the ones taken back', () async {
      session.playMove('f3d4');
      await session.undo();
      session.playMove('d1d4');
      expect(session.canRedo, isFalse);
      session.discardHeld();
      expect(session.canRedo, isFalse);
    });

    test('ones taken back before a Save can still be made on it', () async {
      session.playMove('f3d4');
      session.playMove('g8f6');
      await session.undo();
      session.keepHeld();
      await pumpEventQueue();
      expect(session.hasHeldEdits, isFalse);
      expect(session.canRedo, isTrue);
      expect(await session.redo(), isA<Restored>());
      expect(session.hasHeldEdits, isTrue);
      session.keepHeld();
      await pumpEventQueue();
      expect(fixture.saver.state, isA<Saved>());
      expect(fixture.onDisk, contains('cxd4 4. Nxd4 Nf6'));
    });

    test('undo goes on into the saves under them, and redo back out', () async {
      session.holdsEdits = false;
      await edit('saved');
      final saved = fixture.onDisk;
      session.holdsEdits = true;
      session.setComment(sicilian, 'held');
      await session.undo();
      await session.undo();
      expect(fixture.onDisk, blackChapter);
      expect(session.canUndo, isFalse);
      await session.redo();
      expect(fixture.onDisk, saved);
      expect(session.hasHeldEdits, isFalse);
      await session.redo();
      expect(session.commentAt(sicilian), 'held [%eval 0.30]');
      expect(session.hasHeldEdits, isTrue);
      expect(fixture.onDisk, saved);
      expect(session.canRedo, isFalse);
    });

    test(
      'an edit held after a redo the disk refused takes its place',
      () async {
        session.holdsEdits = false;
        await edit('Saved');
        await session.undo();
        fixture.store.saves.add(const IoFailure('The disk is full'));
        await session.redo();
        expect(fixture.saver.state, isA<SaveFailed>());
        session.holdsEdits = true;
        session.setComment(sicilian, 'Held');
        expect(session.canRedo, isFalse);
        await session.retrySave();
        expect(fixture.saver.settled, isTrue);
        expect(session.commentAt(sicilian), contains('Held'));
        session.keepHeld();
        await pumpEventQueue();
        expect(fixture.onDisk, contains('Held'));
      },
    );

    test(
      'Retry after a refused undo leaves an edit held since alone',
      () async {
        session.holdsEdits = false;
        await edit('Saved');
        fixture.store.saves.add(const IoFailure('The disk is full'));
        await session.undo();
        session.holdsEdits = true;
        session.setComment(sicilian, 'Held');
        await session.retrySave();
        expect(session.commentAt(sicilian), contains('Held'));
        expect(session.hasHeldEdits, isTrue);
        expect(fixture.saver.settled, isTrue);
        expect(fixture.onDisk, contains('Saved'));
      },
    );

    test('Retry after a refused undo leaves an edit put back since '
        'alone', () async {
      session
        ..setComment(sicilian, 'First')
        ..playMove('f3d4');
      await session.undo();
      session.keepHeld();
      await pumpEventQueue();
      fixture.store.saves.add(const IoFailure('The disk is full'));
      expect(await session.undo(), isA<UndoRefused>());
      expect(fixture.saver.state, isA<SaveFailed>());

      expect(await session.redo(), isA<Restored>());
      final redone = writeChapter(session.chapter!);
      expect(fixture.saver.settled, isTrue);
      await session.retrySave();
      expect(writeChapter(session.chapter!), redone);
      expect(session.hasHeldEdits, isTrue);
      expect(fixture.onDisk, contains('First'));
      session.keepHeld();
      await pumpEventQueue();
      expect(fixture.onDisk, redone);
    });

    test('a held edit drops the saves that could be put back', () async {
      session.holdsEdits = false;
      await edit('saved');
      await session.undo();
      session.holdsEdits = true;
      session.setComment(sicilian, 'held');
      await session.undo();
      await session.redo();
      expect(session.commentAt(sicilian), 'held [%eval 0.30]');
      expect(session.canRedo, isFalse);
      expect(fixture.onDisk, blackChapter);
    });

    test('are not made on Edit, which holds nothing', () async {
      session.playMove('f3d4');
      await session.undo();
      session.holdsEdits = false;
      expect(session.canRedo, isFalse);
      expect(await session.redo(), isA<UndoRefused>());
      session.holdsEdits = true;
      expect(session.canRedo, isTrue);
    });

    test('keep the new name of a chapter renamed under them', () async {
      session.playMove('f3d4');
      session.playMove('g8f6');
      await session.undo();
      session.relocated(ChapterRef.at('/repertoires/KID/Renamed.pgn'));
      await session.redo();
      expect(session.chapter!.name, 'Renamed');
      session.discardHeld();
      expect(session.chapter!.name, 'Renamed');
    });
  });

  group('the analysis board', () {
    setUp(() => session.showAnalysisBoard(analysisBoard(side: Side.white)));

    test('redoes each move, and a new one drops the rest', () async {
      for (final move in ['e2e4', 'e7e5', 'g1f3']) {
        session.playMove(move);
      }
      final all = session.chapter!;
      for (var n = 0; n < 3; n++) {
        await session.undo();
      }
      expect(session.tree!.isEmpty, isTrue);
      for (var n = 0; n < 3; n++) {
        expect(await session.redo(), isA<Restored>());
      }
      expect(session.chapter!.lines.single.text, all.lines.single.text);
      expect(session.cursor.currentMove?.san, 'Nf3');
      await session.undo();
      session.playMove('f2f4');
      expect(session.canRedo, isFalse);
    });

    test('is not blank while a move can be put back', () async {
      session.playMove('e2e4');
      await session.undo();
      expect(session.analysisPage.isBlank(session.chapter), isFalse);
      // A board pasted now takes a tab of its own, so the move is not lost.
      final page = session.analysisPage;
      await session.showAnalysisBoard(analysisBoard(side: Side.black));
      expect(session.analysisPage, isNot(same(page)));
      await session.restoreAnalysisPage(page);
      await session.redo();
      expect(session.tree!.children.single.san, 'e4');
    });

    test(
      'undo and redo leave the board turned as the user turned it',
      () async {
        session.playMove('e2e4');
        session.flip();
        await session.undo();
        expect(session.orientation, Side.black);
        await session.redo();
        expect(session.orientation, Side.black);
        expect(session.cursor.currentMove?.san, 'e4');
      },
    );
  });

  test('its keys are named Ctrl+Shift+Z and Ctrl+Y', () {
    expect(AppKey.redo.allLabels, 'Ctrl+Shift+Z / Ctrl+Y');
  });

  test('a file read again has nothing to put back', () async {
    await edit('A');
    await session.undo();
    fixture.externalEdit(blackChapter.replaceFirst('Sicilian', 'Najdorf'));
    expect(await session.reloadFromDisk(), isA<DocumentOpened>());
    expect(session.canRedo, isFalse);
    expect(fixture.store.documents[fixture.ref], isA<Opened>());
  });
}
