import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/features/library/library_state.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/reading/edit_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';
import '../support/repertoire_sides.dart';
import '../support/scripted_files.dart';
import '../support/scripted_store.dart';
import '../support/window_fixture.dart';

/// `Read | Edit` in Repertoires: the viewer's and Study's switch,
/// starting on Edit. On Read a move tried is held off the file until saved.
void main() {
  late WindowFixture w;
  final side = ref('KID', 'Sidelines');

  setUp(() {
    w = WindowFixture();
    w.store.documents[side] = Opened(
      whiteChapter,
      scriptedRevision(whiteChapter),
    );
    w.chapterFiles.listing = Repertoires([
      folder('benko', ['Main']),
      folder('KID', ['Main', 'Sidelines']),
    ]);
  });
  tearDown(() => w.dispose());

  String onDisk([ChapterRef? of]) => switch (w.store.documents[of ?? kidMain]) {
    Opened(:final text) => text,
    _ => '',
  };

  bool editing(WidgetTester tester) =>
      tester
          .widget<SegmentedButton<CardSide>>(
            find.byType(SegmentedButton<CardSide>),
          )
          .selected
          .single ==
      CardSide.edit;

  Future<void> onRead(WidgetTester tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read'));
    await tester.pumpAndSettle();
  }

  testWidgets('it opens on Edit, where a move is written as it is played', (
    tester,
  ) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    expect(editing(tester), isTrue);
    w.session.playMove('g7g6');
    await tester.pumpAndSettle();
    expect(w.session.hasHeldEdits, isFalse);
    expect(onDisk(), contains('g6'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('on Read a move is held until Edit or Save writes it; Discard '
      'drops it', (tester) async {
    await onRead(tester);
    w.session.playMove('g7g6');
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsOneWidget);
    expect(onDisk(), blackChapter);

    await tester.tap(find.widgetWithText(TextButton, 'Discard'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard changes'));
    await tester.pumpAndSettle();
    expect(w.session.hasHeldEdits, isFalse);
    expect(onDisk(), blackChapter);

    w.session.cursor.toStart();
    w.session.playMove('d7d5');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(onDisk(), contains('d5'));
    expect(onDisk(), isNot(contains('g6')));
    expect(editing(tester), isFalse);

    w.session.playMove('e4d5');
    await tester.pumpAndSettle();
    expect(onDisk(), isNot(contains('exd5')));
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(onDisk(), contains('exd5'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the side is remembered beside the other modes\'', (
    tester,
  ) async {
    await onRead(tester);
    w.requests.switchTo(Mode.study);
    await tester.pumpAndSettle();
    expect(editing(tester), isTrue);
    w.requests.switchTo(Mode.repertoires);
    await tester.pumpAndSettle();
    expect(editing(tester), isFalse);
    expect(w.session.source, kidMain);
    w.session.playMove('g7g6');
    await tester.pumpAndSettle();
    expect(onDisk(), blackChapter);
  });

  testWidgets('on Read the note under the board is read, and on Edit it is '
      'a field', (tester) async {
    await onRead(tester);
    w.session.cursor.forward();
    await tester.pumpAndSettle();
    Finder field() => find.widgetWithText(TextField, 'The Sicilian');
    expect(field(), findsNothing);
    expect(find.textContaining('The Sicilian'), findsWidgets);
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(field(), findsOneWidget);
    expect(onDisk(), blackChapter);
  });

  testWidgets('going to another chapter in the list and back keeps the held '
      'moves', (tester) async {
    await onRead(tester);
    w.session.playMove('g7g6');
    await w.requests.open(side);
    await tester.pumpAndSettle();
    expect(w.session.hasHeldEdits, isFalse);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    expect(w.session.hasHeldEdits, isTrue);
    expect(w.session.tree!.children.map((m) => m.san), ['c5', 'g6']);
    expect(onDisk(), blackChapter);
    w.session.keepHeld();
    await tester.pumpAndSettle();
    expect(onDisk(), contains('g6'));
  });

  testWidgets('a chapter that comes back with held moves is on Read, never on '
      'Edit with moves that are not written; the next one is on Edit '
      'again', (tester) async {
    await onRead(tester);
    w.session.playMove('g7g6');
    await w.requests.open(side);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    expect(editing(tester), isFalse);
    expect(find.text('Unsaved changes'), findsOneWidget);
    expect(onDisk(), blackChapter);

    await w.requests.open(side);
    await tester.pumpAndSettle();
    expect(editing(tester), isTrue);

    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(w.session.hasHeldEdits, isFalse);
    expect(onDisk(), contains('g6'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tab on a game that is only in the held edits comes back', (
    tester,
  ) async {
    await onRead(tester);
    final saved = w.session.chapter!.lines.length;
    w.session.cursor.toStart();
    w.session.playMove('g7g6');
    expect(w.session.chapter!.lines, hasLength(saved + 1));
    await w.requests.readInViewer(kidMain, game: saved);
    await tester.pumpAndSettle();
    expect(w.session.game, saved);

    await w.requests.open(side);
    await tester.pumpAndSettle();
    expect(w.session.source, side);
    await w.requests.documents.select(kidMain);
    await tester.pumpAndSettle();
    expect(w.session.source, kidMain);
    expect(w.session.game, saved);
    expect(w.session.hasHeldEdits, isTrue);
    expect(w.session.tree!.children.single.san, 'g6');

    // Back comes to it as well.
    await w.requests.readInRepertoires(side, const []);
    await tester.pumpAndSettle();
    expect(w.session.source, side);
    await w.requests.back();
    await tester.pumpAndSettle();
    expect(w.session.source, kidMain);
    expect(w.session.game, saved);
    expect(w.session.hasHeldEdits, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Train beside Edit does not offer held lines', (tester) async {
    await onRead(tester);
    w.lineTrainer.show();
    await tester.pumpAndSettle();
    final lines = w.lineTrainer.queues.available.map((l) => l.key).toList();
    expect(lines, isNotEmpty);
    w.session.cursor.toStart();
    w.session.playMove('g7g6');
    deleteLine(w.session, 0);
    await tester.pumpAndSettle();
    expect(w.session.hasHeldEdits, isTrue);
    expect(w.lineTrainer.state, isA<TrainerReady>());
    expect(w.lineTrainer.queues.available.map((l) => l.key), lines);

    // The trainer shares the document, held moves and all.
    w.requests.toTrain();
    await tester.pumpAndSettle();
    expect(w.session.hasHeldEdits, isTrue);
    expect(onDisk(), blackChapter);
    expect(
      w.lineTrainer.queues.available.map((l) => l.key),
      containsAll(lines),
    );

    w.session.keepHeld();
    await tester.pumpAndSettle();
    expect(
      w.lineTrainer.queues.available.map((l) => l.key).toSet(),
      isNot(lines.toSet()),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('lines held do not go to another chapter, and nothing goes '
      'into a chapter whose tab holds changes', (tester) async {
    await onRead(tester);
    w.session.playMove('g7g6');
    final shown = w.session.chapter;
    expect(
      await w.library.moveLines(games: {0}, to: side),
      isA<LibraryUnsaved>().having((r) => r.name, 'name', 'Main'),
    );
    expect(w.session.chapter, same(shown));

    await w.requests.open(side);
    await tester.pumpAndSettle();
    final into = kidMain;
    for (final result in [
      await w.library.moveLines(games: {0}, to: into),
      await w.library.renameChapter(into, 'Other'),
      await w.library.deleteChapter(into),
      await w.library.renameRepertoire(
        w.library.repertoires.firstWhere((f) => f.name == 'KID'),
        'Other',
      ),
    ]) {
      expect(
        result,
        isA<LibraryUnsaved>().having((r) => r.name, 'name', 'Main'),
      );
    }
    expect(onDisk(), blackChapter);
    expect(onDisk(side), whiteChapter);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    expect(w.session.hasHeldEdits, isTrue);
  });

  testWidgets('the outline\'s own edits are held, and undo takes them back', (
    tester,
  ) async {
    await onRead(tester);
    renameLine(w.session, 0, 'Najdorf');
    deleteLine(w.session, 1);
    await tester.pumpAndSettle();
    expect(w.session.chapter!.lines, hasLength(2));
    expect(onDisk(), blackChapter);
    await w.session.undo();
    await w.session.undo();
    await tester.pumpAndSettle();
    expect(w.session.hasHeldEdits, isFalse);
    expect(w.session.chapter!.lines, hasLength(3));
    expect(tester.takeException(), isNull);
  });
}
