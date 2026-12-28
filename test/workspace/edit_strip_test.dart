import 'package:chess_auto_prep/chess/pgn/analysis_board.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/line_moves.dart';
import 'package:chess_auto_prep/storage/disk_problems.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart'
    show Collision, Conflict, IoFailure, Opened, SaveRefused, Unfinished;
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/reading/edit_strip.dart';
import 'package:chess_auto_prep/workspace/reading/strip_buttons.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/fixtures.dart';
import '../support/scripted_store.dart';
import '../support/session_fixture.dart';

void main() {
  late SessionFixture fixture;
  final sicilian = NodePath.of([0]);
  late ValueNotifier<bool> editing;

  setUp(() async {
    fixture = await openSession(blackChapter);
    editing = ValueNotifier(true);
  });

  tearDown(() {
    editing.dispose();
    fixture.dispose();
  });

  Widget strip(SessionFixture of) => MaterialApp(
    theme: darkTheme(),
    home: Scaffold(
      body: EditStrip(session: of.session, saver: of.saver, editing: editing),
    ),
  );

  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 600));
    await tester.pumpWidget(strip(fixture));
    await tester.pump();
  }

  void edit(String words) => fixture.session.setComment(sicilian, words);

  testWidgets('annotation glyphs remain usable in a narrow pane', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(276, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    fixture.session.cursor.goTo(sicilian);
    await tester.pumpWidget(strip(fixture));
    await tester.pumpAndSettle();
    // Judging the position is one button, whose menu says what each means.
    await tester.tap(find.byTooltip('Judge the position'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Black is winning'));
    await tester.pumpAndSettle();
    expect(fixture.session.cursor.currentMove!.nags, contains(19));
    expect(
      find.text('-+').evaluate().length + find.text('−+').evaluate().length,
      1,
    );
    await tester.tap(find.byTooltip('Judge the position'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Black is winning'));
    await tester.pumpAndSettle();
    expect(fixture.session.cursor.currentMove!.nags, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the strip is two lines until a note is typed, and does not '
      'repeat the note that is in the moves over it', (tester) async {
    await tester.runAsync(loadAppFonts);
    fixture.session.setComment(sicilian, List.filled(60, 'words').join(' '));
    fixture.session.cursor.goTo(sicilian);
    await tester.binding.setSurfaceSize(const Size(500, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Column(
            children: [
              EditStrip(
                session: fixture.session,
                saver: fixture.saver,
                editing: editing,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    final field = find.byType(TextField);
    Color? ink() => tester.widget<TextField>(field).style?.color;
    double height() => tester.getSize(find.byType(EditStrip)).height;
    final resting = height();
    expect(resting, lessThan(110));
    expect(find.text('Edit note on 1... c5'), findsOneWidget);
    expect(ink(), Colors.transparent);

    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(height(), greaterThan(resting));
    expect(ink(), isNot(Colors.transparent));
    final typed = tester.widget<TextField>(field).controller!;
    expect(typed.selection.baseOffset, typed.text.length);

    fixture.session.cursor.goTo(NodePath.of([0, 0]));
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pumpAndSettle();
    expect(height(), resting);
    expect(find.textContaining(RegExp('^Note on 2')), findsOneWidget);
  });

  testWidgets('the narrowest pane has every mark in reach', (tester) async {
    // In the fonts the player sees: the test font is wider than any.
    await tester.runAsync(loadAppFonts);
    await tester.binding.setSurfaceSize(const Size(paneMinWidth, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    fixture.session.cursor.goTo(sicilian);
    await tester.pumpWidget(strip(fixture));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Brilliant move'));
    await tester.pumpAndSettle();
    expect(fixture.session.cursor.currentMove!.nags, contains(3));
    await tester.tap(find.byTooltip('Blunder'));
    await tester.pumpAndSettle();
    expect(fixture.session.cursor.currentMove!.nags, contains(4));
    expect(fixture.session.cursor.currentMove!.nags, isNot(contains(3)));
  });

  testWidgets(
    'in larger text the marks share the row they have and none is cut',
    (tester) async {
      await tester.runAsync(loadAppFonts);
      await tester.binding.setSurfaceSize(const Size(490, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      fixture.session.cursor.goTo(sicilian);
      await tester.pumpWidget(strip(fixture));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      Rect mark(String meaning) => tester.getRect(
        find.descendant(
          of: find.byTooltip(meaning),
          matching: find.byType(InkWell),
        ),
      );
      final (first, last) = (mark('Brilliant move'), mark('Blunder'));
      final end = mark('Judge the position');
      expect(first.width, greaterThan(glyphButtonExtent));
      expect(first.top, end.top, reason: 'all in one row');
      expect(end.right, lessThanOrEqualTo(490));
      final words = tester.getRect(find.text('??'));
      expect(last.deflate(1).contains(words.topLeft), isTrue);
      expect(last.deflate(1).contains(words.bottomRight), isTrue);
    },
  );

  testWidgets('while reading, with nothing to report, there is no strip', (
    tester,
  ) async {
    editing.value = false;
    await pump(tester);
    expect(find.byType(TextField), findsNothing);
    expect(find.byTooltip('Undo (Ctrl+Z)'), findsNothing);
  });

  testWidgets('editing opens the glyphs, the field, Undo and Done', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('!?'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pump();
    expect(editing.value, isFalse);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('Done says the key that does the same', (tester) async {
    await pump(tester);
    expect(find.widgetWithText(FilledButton, 'Done'), findsOneWidget);
  });

  testWidgets('while part of the game is hidden there is no note and no '
      'glyph to edit', (tester) async {
    await pump(tester);
    // A puzzle hides the answer, and the note on its start often gives it.
    fixture.session.showOnlyTo(NodePath.of([0]));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('!?'), findsNothing);

    fixture.session.showOnlyTo(null);
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('a glyph goes on the move on the board and comes off again', (
    tester,
  ) async {
    fixture.session.cursor.goTo(sicilian);
    await pump(tester);
    await tester.tap(find.text('!'));
    await tester.pumpAndSettle();
    expect(fixture.session.cursor.currentMove?.nags, [1]);
    expect(fixture.onDisk, contains(r'c5 $1'));
    await tester.tap(find.text('?!'));
    await tester.pumpAndSettle();
    expect(fixture.session.cursor.currentMove?.nags, [6]);
    await tester.tap(find.text('?!'));
    await tester.pumpAndSettle();
    expect(fixture.session.cursor.currentMove?.nags, isEmpty);
    expect(fixture.onDisk, blackChapter);
  });

  testWidgets('a file that opened to read says so even while reading', (
    tester,
  ) async {
    editing.value = false;
    final other = await openSession(blackChapter, readOnly: 'it is Latin-1');
    addTearDown(other.dispose);
    await tester.pumpWidget(strip(other));
    await tester.pump();
    expect(
      find.text(
        'This file opened to read: it is Latin-1. Save a copy to edit it '
        'here.',
      ),
      findsOneWidget,
    );
    expect(find.text('Save a copy'), findsOneWidget);
  });

  testWidgets('a change that saves says nothing, and moves nothing', (
    tester,
  ) async {
    await pump(tester);
    String words() => [
      for (final text in tester.widgetList<Text>(find.byType(Text))) text.data,
    ].join('|');
    double height() => tester.getSize(find.byType(EditStrip)).height;
    final (said, high) = (words(), height());
    fixture.store.hold = true;
    edit('one');
    await tester.pump();
    expect(fixture.saver.settled, isFalse);
    expect((words(), height()), (said, high));
    fixture.store.releaseAll();
    await tester.pumpAndSettle();
    expect(fixture.saver.settled, isTrue);
    expect(fixture.onDisk, contains('one'));
    expect((words(), height()), (said, high));
  });

  testWidgets('a screen reader hears of a save that failed', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    fixture.store.saves.add(IoFailure(DiskProblem.full.sentence));
    edit('one');
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Could not save. The disk is full.')),
      isSemantics(isLiveRegion: true),
    );
    expect(find.text('Retry save'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('an analysis board has nothing to say about saving', (
    tester,
  ) async {
    await fixture.session.showAnalysisBoard(analysisBoard(side: Side.white));
    fixture.session.playMove('e2e4');
    await pump(tester);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.textContaining(RegExp('[Ss]ave')), findsNothing);
  });

  testWidgets('a mark is pressed while the move has it, and off where there '
      'is no move', (tester) async {
    await pump(tester);
    StripButton good() => tester.widget(
      find.ancestor(of: find.text('!'), matching: find.byType(StripButton)),
    );
    expect(good().onPressed, isNull);
    fixture.session.cursor.goTo(sicilian);
    await tester.pump();
    expect(good().selected, isFalse);
    expect(good().onPressed, isNotNull);
    await tester.tap(find.text('!'));
    await tester.pumpAndSettle();
    expect(good().selected, isTrue);
  });

  testWidgets('a save that failed says what the user can act on, never the '
      'exception', (tester) async {
    await pump(tester);
    fixture.store.saves.add(IoFailure(DiskProblem.full.sentence));
    edit('one');
    await tester.pumpAndSettle();
    expect(find.text('Could not save. The disk is full.'), findsOneWidget);
    fixture.store.saves.add(
      const IoFailure(
        "PathAccessException: Cannot open file, path = '/x.pgn' "
        '(OS Error: Input/output error, errno = 5)',
      ),
    );
    edit('two');
    await tester.pumpAndSettle();
    expect(find.text('Could not save.'), findsOneWidget);
  });

  testWidgets('undo is offered once there is an edit to take back', (
    tester,
  ) async {
    await pump(tester);
    final undo = find.widgetWithIcon(StripButton, Icons.undo);
    expect(find.byTooltip('Undo (Ctrl+Z)'), findsOneWidget);
    expect(tester.widget<StripButton>(undo).onPressed, isNull);
    edit('one');
    await tester.pumpAndSettle();
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(fixture.session.commentAt(sicilian), 'The Sicilian [%eval 0.30]');
  });

  testWidgets('an undo that could not happen says so', (tester) async {
    await pump(tester);
    edit('one');
    await tester.pumpAndSettle();
    // The store refuses and names the revision the document already has: the
    // entry is out of date and there is nothing to take back through it.
    fixture.store.saves.add(Conflict(scriptedRevision(fixture.onDisk)));
    await tester.tap(find.widgetWithIcon(StripButton, Icons.undo));
    await tester.pumpAndSettle();
    expect(find.text('Nothing to undo right now'), findsOneWidget);
    expect(fixture.saver.settled, isTrue);
  });

  testWidgets('the answer to an undo goes with the next edit, and the strip '
      'with Done', (tester) async {
    await pump(tester);
    edit('one');
    await tester.pumpAndSettle();
    fixture.store.saves.add(Conflict(scriptedRevision(fixture.onDisk)));
    await tester.tap(find.widgetWithIcon(StripButton, Icons.undo));
    await tester.pumpAndSettle();
    expect(find.text('Nothing to undo right now'), findsOneWidget);
    edit('two');
    await tester.pumpAndSettle();
    expect(find.text('Nothing to undo right now'), findsNothing);
    editing.value = false;
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(EditStrip)).height, 0);
  });

  /// Somebody else writes the file, then this window saves over it.
  Future<void> conflict(WidgetTester tester) async {
    fixture.externalEdit('// Color: Black\n\n[Event "Theirs"]\n\n1. e4 *\n');
    await pump(tester);
    edit('mine');
    await tester.pumpAndSettle();
    expect(find.text('The file changed on disk'), findsOneWidget);
  }

  testWidgets('says so and offers the two ways out', (tester) async {
    await conflict(tester);
    expect(find.text('Reload and lose the words on screen'), findsOneWidget);
    expect(find.text('Save a copy'), findsOneWidget);
  });

  testWidgets('a save the store stopped says so in words and offers the '
      'same two ways out', (tester) async {
    await pump(tester);
    fixture.store.saves.add(
      const SaveRefused('game 3 would change but the edit was to game 1'),
    );
    edit('mine');
    await tester.pumpAndSettle();
    expect(
      find.text(
        'The app tried to change a line you did not edit, so the save was '
        'stopped. Nothing was written and nothing more will be: your words '
        'are still on screen.',
      ),
      findsOneWidget,
    );
    expect(find.text('Reload and lose the words on screen'), findsOneWidget);
    expect(find.text('Save a copy'), findsOneWidget);
    // Nothing is taken away: the words are on screen for Save a copy, and
    // the file never took them.
    expect(fixture.session.commentAt(sicilian), contains('mine'));
    expect(fixture.onDisk, isNot(contains('mine')));
  });

  testWidgets('a chapter behind a line move the store recorded offers '
      'Reload and takes no words', (tester) async {
    editing.value = false;
    await pump(tester);
    final prepared =
        await fixture.session.externalEdits.prepare(
              (chapter) => linesTakenOut(chapter, games: {1}),
            )
            as PreparedDocumentEdit;
    await fixture.session.externalEdits.commit(
      prepared,
      (_) async => const Unfinished('held open by another program'),
    );
    await tester.pumpAndSettle();
    expect(fixture.saver.state, isA<DocumentFollowing>());
    expect(find.text('Reload'), findsOneWidget);
    expect(find.text('Retry save'), findsNothing);
    edit('mine');
    await tester.pumpAndSettle();
    expect(fixture.session.commentAt(sicilian), isNot(contains('mine')));

    await tester.tap(find.text('Reload'));
    await tester.pumpAndSettle();
    expect(fixture.saver.state, isA<Saved>());
    expect(find.text('Reload'), findsNothing);
    edit('mine');
    await tester.pumpAndSettle();
    expect(fixture.onDisk, contains('mine'));
  });

  testWidgets('Reload takes what is on disk', (tester) async {
    await conflict(tester);
    await tester.tap(find.text('Reload and lose the words on screen'));
    await tester.pumpAndSettle();
    expect(fixture.session.chapter?.tree.children.first.san, 'e4');
    expect(find.text('The file changed on disk'), findsNothing);
  });

  testWidgets('Save a copy asks for a name and writes one', (tester) async {
    await conflict(tester);
    await tester.tap(find.text('Save a copy'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Main draft',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save a copy'));
    await tester.pumpAndSettle();
    expect(find.text('Saved a copy as Main draft.pgn'), findsOneWidget);
    expect(
      fixture.store.documents.keys.map((ref) => ref.path),
      contains('/repertoires/KID/Main draft.pgn'),
    );
  });

  testWidgets('the edit strip cannot copy a version reloaded while naming', (
    tester,
  ) async {
    await conflict(tester);
    await tester.tap(find.text('Save a copy'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'My draft',
    );
    await fixture.session.reloadFromDisk();
    expect(fixture.session.chapter!.tree.children.first.san, 'e4');
    await tester.tap(find.widgetWithText(FilledButton, 'Save a copy'));
    await tester.pumpAndSettle();
    expect(fixture.store.documents[chapterRef('KID', 'My draft')], isNull);
  });

  testWidgets('a name already taken replaces nothing and says so', (
    tester,
  ) async {
    await conflict(tester);
    fixture.store.creates.add(const Collision());
    await tester.tap(find.text('Save a copy'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'File name'),
      'Taken copy',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save a copy'));
    await tester.pumpAndSettle();
    expect(
      find.text('That name is taken. Nothing was replaced.'),
      findsOneWidget,
    );
  });

  testWidgets('a notice is not carried to the next chapter', (tester) async {
    await conflict(tester);
    await tester.tap(find.text('Save a copy'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Main draft',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save a copy'));
    await tester.pumpAndSettle();
    expect(find.text('Saved a copy as Main draft.pgn'), findsOneWidget);
    final other = chapterRef('KID', 'Other');
    fixture.store.documents[other] = Opened(
      whiteChapter,
      scriptedRevision(whiteChapter),
    );
    await fixture.session.open(other);
    await tester.pumpAndSettle();
    expect(find.text('Saved a copy as Main draft.pgn'), findsNothing);
  });

  testWidgets('says when a line could not be read in full', (tester) async {
    fixture.dispose();
    fixture = await openSession(partlyReadChapter);
    await pump(tester);
    expect(find.textContaining('could not be read in full'), findsNothing);
    fixture.session.setComment(NodePath.of([0]), 'mine');
    await tester.pumpAndSettle();
    expect(
      find.text(
        'That line could not be read in full, so it is left as it is. '
        'The file is unchanged.',
      ),
      findsOneWidget,
      reason: 'an edit that quietly does nothing reads as a lost one',
    );
    expect(fixture.onDisk, partlyReadChapter);
  });

  testWidgets(
    'a read-only file in the viewer holds moves quietly and Save asks where',
    (tester) async {
      fixture.dispose();
      fixture = await openSession(
        blackChapter,
        readOnly: 'it is outside your Documents folder',
      );
      fixture.session.holdsEdits = true;
      editing.value = false;
      var asked = 0;
      await tester.binding.setSurfaceSize(const Size(500, 600));
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: EditStrip(
              session: fixture.session,
              saver: fixture.saver,
              editing: editing,
              onSave: () => asked++,
            ),
          ),
        ),
      );
      expect(find.textContaining('outside your Documents'), findsNothing);
      expect(find.text('Read only'), findsNothing);
      fixture.session.playMove('e7e6');
      await tester.pump();
      expect(
        find.text('Unsaved changes · this file is read-only'),
        findsOneWidget,
      );
      await tester.tap(find.text('Save'));
      expect(asked, 1);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard changes'));
      await tester.pumpAndSettle();
      expect(fixture.session.hasHeldEdits, isFalse);
      expect(find.text('Save'), findsNothing);
    },
  );
}

/// Two games from 1. d4, the second stopped by `--`, a null move this reader
/// cannot play; the moves after it are in the file and not in the tree.
const partlyReadChapter = '''
// Color: White

[Event "A"]
[Result "*"]

1. d4 d5 *

[Event "B"]
[Result "*"]

1. d4 e6 -- 2. c4 *
''';
