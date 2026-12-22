// The window's columns: the list and the workspace to start with, the
// outline beside them for a whole-file chapter in the builder, the two
// left columns folded into one below the side-by-side width, ↓ and ↑
// walking the Positions only while they are in front of the user, and
// nothing done once the window is gone.
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/window_columns.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/board/board_claim.dart';
import 'package:flutter/foundation.dart';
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
    columns = WindowColumns(
      requests: w.requests,
      workspace: w.parts.workspace,
      lesson: ValueNotifier<BoardClaim?>(null),
    );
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

  test('a whole-file chapter in the builder brings the outline beside the '
      'list', () async {
    w.requests.switchTo(Mode.repertoires);
    await w.requests.open(kidMain);
    columns.arrangeForMode();
    expect(panes(), [
      WindowPane.list,
      WindowPane.outline,
      WindowPane.workspace,
    ]);
  });

  test('fold into one column only below the side-by-side width', () {
    columns.fit(navigationSideBySideMinWidth, 1);
    expect(columns.compact, isFalse);
    columns.fit(navigationSideBySideMinWidth - 1, 1);
    expect(columns.compact, isTrue);
  });

  test('the list and the outline leave the board and its card their room, '
      'dragged wide or in a smaller window', () async {
    w.requests.switchTo(Mode.repertoires);
    await w.requests.open(kidMain);
    columns
      ..arrangeForMode()
      ..fit(1920, 1);
    double left(double width) {
      final sized = columns.controller.areas.where((area) => area.size != null);
      return width -
          sized.fold(0.0, (sum, area) => sum + area.size! + paneDividerWidth);
    }

    final [list, outline, _] = columns.controller.areas;
    list.size = 5000;
    columns.keepWorkspaceRoom();
    outline.size = 5000;
    expect(left(1920), greaterThanOrEqualTo(workspaceMinWidth));
    columns.fit(1500, 1);
    expect(left(1500), greaterThanOrEqualTo(workspaceMinWidth));
    // One column of the two is left.
    columns.fit(960, 1);
    expect(left(960), greaterThanOrEqualTo(workspaceMinWidth));
    // A window with no room for all of it keeps every column its least.
    columns.fit(500, 1);
    expect(columns.controller.areas.first.size, paneMinWidth);
  });

  group('↓ and ↑ walk the Positions', () {
    test('not while the list column shows the mode\'s own list', () {
      expect(columns.walksPositions, isFalse);
    });

    test('while they are side by side with the rest', () {
      columns.showPositions();
      expect(columns.walksPositions, isTrue);
    });

    test('in a folded column, only on their page', () {
      columns
        ..showPositions()
        ..compact = true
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
