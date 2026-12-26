// The window's columns: the list and the workspace, a whole-file chapter's
// outline a second page of the list column at every width, ↓ and ↑
// walking the Positions only while they are in front of the user, and
// nothing done once the window is gone.
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/window_columns.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/window_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WindowFixture w;
  late WindowColumns columns;
  var disposed = false;

  setUp(() {
    w = WindowFixture();
    disposed = false;
    columns = WindowColumns(requests: w.requests, workspace: w.parts.workspace);
  });
  tearDown(() {
    if (!disposed) columns.dispose();
    w.dispose();
  });

  List<WindowPane?> panes() => [
    for (final area in columns.controller.areas) area.data as WindowPane?,
  ];

  test('start as the list and the workspace', () {
    columns.arrange();
    expect(panes(), [WindowPane.list, WindowPane.workspace]);
  });

  test('a whole-file chapter in Repertoires brings its outline as a page of '
      'the list column, and no column of its own at any width', () async {
    w.requests.switchTo(Mode.repertoires);
    columns.arrangeForMode();
    expect(columns.outlineShown, isFalse);
    await w.requests.open(kidMain);
    columns.arrangeForMode();
    expect(columns.outlineShown, isTrue);
    for (final width in [960.0, 1280.0, 1920.0, 3840.0]) {
      columns.fit(width);
      expect(panes(), [WindowPane.list, WindowPane.workspace]);
      expect(columns.controller.areas.first.size, listColumnWidth);
    }
  });

  test('the list leaves the board and its card their room, '
      'dragged wide or in a smaller window', () async {
    w.requests.switchTo(Mode.repertoires);
    await w.requests.open(kidMain);
    columns
      ..arrangeForMode()
      ..fit(1920);
    double left(double width) {
      final sized = columns.controller.areas.where((area) => area.size != null);
      return width -
          sized.fold(0.0, (sum, area) => sum + area.size! + paneDividerWidth);
    }

    columns.controller.areas.first.size = 5000;
    columns.keepWorkspaceRoom();
    expect(left(1920), greaterThanOrEqualTo(workspaceMinWidth));
    columns.fit(1500);
    expect(left(1500), greaterThanOrEqualTo(workspaceMinWidth));
    columns.fit(960);
    expect(left(960), greaterThanOrEqualTo(workspaceMinWidth));
    // A window with no room for all of it keeps the column its least.
    columns.fit(500);
    expect(columns.controller.areas.first.size, paneMinWidth);
  });

  group('↓ and ↑ walk the Positions', () {
    test('not while the list column shows the mode\'s own list', () {
      expect(columns.walksPositions, isFalse);
    });

    test('while they have the column to themselves', () {
      columns.showPositions();
      expect(columns.walksPositions, isTrue);
    });

    test('beside an outline, only on their page', () {
      columns
        ..showPositions()
        ..outlineShown = true;
      expect(columns.walksPositions, isTrue, reason: 'page 0 is theirs');
      columns.page = 1;
      expect(columns.walksPositions, isFalse);
      columns.outlineShown = false;
      expect(columns.walksPositions, isTrue, reason: 'no page to share');
    });

    test('not while the list column is hidden', () {
      columns
        ..showPositions()
        ..toggleList();
      expect(columns.walksPositions, isFalse);
    });
  });

  test('once taken down, hiding the list does nothing', () {
    columns.dispose();
    disposed = true;
    expect(columns.toggleList, returnsNormally);
    expect(columns.listShown, isTrue);
  });
}
