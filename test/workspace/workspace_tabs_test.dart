import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Repertoires offers no tab that belongs to another mode', () {
    final offered = {for (final tab in newWorkspaceTabs().tabs) tab.id};
    expect(
      offered.intersection({
        WorkspaceTab.puzzle,
        WorkspaceTab.book,
        WorkspaceTab.filter,
        WorkspaceTab.solitaire,
        WorkspaceTab.player,
        WorkspaceTab.playerBook,
      }),
      isEmpty,
    );
    expect(offered, containsAll([WorkspaceTab.moves, WorkspaceTab.search]));
  });

  test('Train is always there on its side of Repertoires', () {
    final tabs = trainerTabs();
    expect(tabs.isOpen(WorkspaceTab.train), isTrue);
    tabs.close(WorkspaceTab.train);
    expect(tabs.isOpen(WorkspaceTab.train), isTrue, reason: 'cannot be closed');
  });

  test('My games has one Game tab, and the puzzle beside it', () {
    final tabs = myGamesTabs();
    expect(
      [for (final tab in tabs.tabs) tab.title],
      ['Game', 'Puzzle', 'Book', 'Review', 'Explorer'],
    );
    expect(tabs.selected, WorkspaceTab.moves);
  });
}
