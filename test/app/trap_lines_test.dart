// `Add` and `Add all` in the Traps list, and the way between a line looked at
// and the chapter it is looked at for.
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show lineTree;
import 'package:chess_auto_prep/features/library/library_panel.dart';
import 'package:chess_auto_prep/features/library/outline_panel.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:chess_auto_prep/ui/toggle_chip.dart';
import 'package:chess_auto_prep/workspace/search/finds_panel.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_files.dart';
import '../support/scripted_store.dart';
import '../support/window_fixture.dart';

void main() {
  late WindowFixture w;
  final main = ref('KID', 'Main');
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  /// After 1.e4, f6 and g5 are both likely and both lose.
  Future<void> openWithTraps(
    WidgetTester tester, {
    String side = 'White',
  }) async {
    final text =
        '// Main\n// Color: $side\n\n[Event "Line"]\n[Result "*"]\n\n'
        '1. d4 d5 *\n';
    w.store.documents[main] = Opened(text, scriptedRevision(text));
    await w.library.refresh();
    await w.requests.open(main);
    final root = w.session.tree!.rootFen;
    ReplyMove reply(String uci, String san, double share, int cp) => ReplyMove(
      move: MoveRef(uci: uci, san: san),
      probability: share,
      child: HorizonNode(
        fen: lineTree(root, ['e4', san]).mainLine.last.fen,
        evalForUs: Eval(cp),
      ),
    );
    await w.parts.workspace.finds.record(
      OurNode.over(
        fen: root,
        evalForUs: const Eval(30),
        candidates: [
          CandidateMove(
            move: const MoveRef(uci: 'e2e4', san: 'e4'),
            child: OpponentNode.over(
              fen: lineTree(root, const ['e4']).children.single.fen,
              evalForUs: const Eval(30),
              replies: [
                reply('e7e5', 'e5', 0.4, 0),
                reply('f7f6', 'f6', 0.35, 250),
                reply('g7g5', 'g5', 0.25, 200),
              ],
            ),
          ),
        ],
      ),
      rootFen: root,
      prefix: const [],
      side: Side.white,
      elo: 1800,
    );
    await w.pumpShell(tester);
    await chooseAction(tester, TopMenu.view, 'Traps');
  }

  Finder row(String move) =>
      find.descendant(of: find.byType(FindsPanel), matching: find.text(move));

  String saved() => (w.store.documents[main]! as Opened).text;

  testWidgets('a trap has its board, its numbers and Add, which puts its line '
      'into the chapter', (tester) async {
    await openWithTraps(tester);
    expect(row('1.e4'), findsOneWidget, reason: 'the move they share');
    expect(row('1…f6?'), findsOneWidget);
    expect(find.text('Played 35%, loses 2.5'), findsOneWidget);
    expect(find.text('+2.50'), findsOneWidget);
    expect(find.text('Added'), findsNothing);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Add').first);
    await tester.pumpAndSettle();
    expect(w.session.source, main);
    expect(w.session.cursor.currentMove?.san, 'f6');
    expect(w.requests.status.text, '1 line added to Main');
    expect(find.text('Added'), findsOneWidget);
    expect(
      tester.widget<ToggleChip>(find.byType(ToggleChip)).selected,
      isFalse,
      reason: 'the list stays as long as it was',
    );
    await w.saver.flush();
    expect(saved(), allOf(contains('1. d4 d5'), contains('1. e4 f6')));
  });

  testWidgets('Add all adds every trap listed as one edit', (tester) async {
    await openWithTraps(tester);
    await tester.tap(find.text('Add all'));
    await tester.pumpAndSettle();
    expect(w.requests.status.text, '2 lines added to Main');
    expect(find.text('Added'), findsNWidgets(2));
    expect(find.text('Add all'), findsNothing);
    final undoing = w.session.undo();
    await tester.pumpAndSettle();
    await undoing;
    expect(find.text('Added'), findsNothing, reason: 'one undo');
  });

  testWidgets('a chapter for the other side is offered nothing to add', (
    tester,
  ) async {
    await openWithTraps(tester, side: 'Black');
    expect(row('1…f6?'), findsOneWidget);
    expect(find.text('Add'), findsNothing);
    expect(find.text('Add all'), findsNothing);
  });

  testWidgets('on a trap the column has the traps, never the repertoires, and '
      'the way back by name to where the chapter was left', (tester) async {
    await openWithTraps(tester);
    w.session.cursor.forward();
    final left = w.session.cursor.value;
    final at = tester.getCenter(row('1…f6?'));
    await tester.tap(row('1…f6?'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(row('1…f6?')), at, reason: 'none moves away');
    expect(w.session.isScratch, isTrue);
    expect(find.text('Trap · KID'), findsOneWidget, reason: 'its tab');
    expect(find.byType(FindsPanel), findsOneWidget);
    expect(find.byType(LibraryPanel), findsNothing);

    // Closed in the chapter, they are back with the trap's tab.
    final trap = w.requests.documents.tabs.selected;
    await tester.tap(find.widgetWithText(OutlinedButton, 'KID'));
    await tester.pumpAndSettle();
    expect(w.session.source, main);
    expect(w.session.cursor.value, left);
    expect(find.byType(FindsPanel), findsNothing);
    expect(find.byType(OutlinePanel), findsOneWidget);
    await w.requests.documents.select(trap);
    await tester.pumpAndSettle();
    expect(find.byType(FindsPanel), findsOneWidget);
    expect(w.requests.mode, Mode.repertoires);
  });

  testWidgets('Add on a trap\'s own tab goes to the chapter with it', (
    tester,
  ) async {
    await openWithTraps(tester);
    await tester.tap(row('1…g5?'));
    await tester.pumpAndSettle();
    expect(w.session.isScratch, isTrue);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Add').last);
    await tester.pumpAndSettle();
    expect(w.session.source, main);
    expect(w.session.cursor.currentMove?.san, 'g5');
    expect(find.text('Added'), findsOneWidget);
  });
}
