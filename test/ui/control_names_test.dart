import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:chess_auto_prep/ui/check_row.dart';
import 'package:chess_auto_prep/ui/game_stepper.dart';
import 'package:chess_auto_prep/ui/menu_entry.dart';
import 'package:chess_auto_prep/ui/number_field.dart';
import 'package:chess_auto_prep/ui/pane_tabs.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

/// Everything that can be clicked or typed into says what it is to a screen
/// reader, once. What a field holds is not its name.
void main() {
  Future<List<String>> names(WidgetTester tester, Widget control) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(body: Column(children: [control])),
      ),
    );
    final found = <String>[];
    void visit(SemanticsNode node) {
      final data = node.getSemanticsData();
      if (data.hasAction(SemanticsAction.tap) && !node.isMergedIntoParent) {
        found.add(data.label.isEmpty ? data.tooltip : data.label);
      }
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(
      tester.binding.rootPipelineOwner.semanticsOwner?.rootSemanticsNode ??
          tester.getSemantics(find.byType(Scaffold)),
    );
    semantics.dispose();
    return found;
  }

  testWidgets('a tab with a right-click menu', (tester) async {
    final tabs = PaneTabs(
      const [PaneTab('moves', 'Moves'), PaneTab('graph', 'Graph')],
      open: ['moves', 'graph'],
    );
    addTearDown(tabs.dispose);
    expect(
      await names(
        tester,
        PaneTabStrip(tabs: tabs, showAdd: false, onContextMenu: (_, _) {}),
      ),
      ['Moves', 'Close Moves', 'Graph', 'Close Graph'],
    );
  });

  testWidgets('a menu’s row with a right-click menu', (tester) async {
    expect(
      await names(
        tester,
        MenuEntry('Moves', () {}, alternatives: [AppAction('Below', () {})]),
      ),
      ['Moves'],
    );
  });

  testWidgets('a number, a game’s number and a tick', (tester) async {
    expect(
      await names(
        tester,
        NumberField(
          label: 'Depth',
          value: 3,
          min: 1,
          max: 9,
          onChanged: (_) {},
        ),
      ),
      ['Decrease Depth', 'Depth', 'Increase Depth'],
    );
    expect(await names(tester, GameStepper(at: 1, total: 3, onShow: (_) {})), [
      'Previous game (↑)',
      'Game number',
      'Next game (↓)',
    ]);
    expect(
      await names(
        tester,
        CheckRow(label: 'Coordinates', value: true, onChanged: (_) {}),
      ),
      everyElement('Coordinates'),
    );
  });
}
