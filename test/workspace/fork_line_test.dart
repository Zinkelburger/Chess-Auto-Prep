import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/reading/fork_line.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/viewer_fixture.dart';

const _forked = '''
[Event "Forks"]
[White "A"]
[Black "B"]

1. e4 e5 (1... c5 2. Nf3) (1... e6) 2. Nf3 *

[Event "None"]
[White "C"]
[Black "D"]

1. d4 d5 *
''';

void main() {
  late ViewerFixture fixture;

  setUp(() async {
    fixture = await viewerOver(_forked);
    await fixture.open();
  });
  tearDown(() => fixture.dispose());

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: darkTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: paneMinWidth,
            child: ForkLine(session: fixture.session),
          ),
        ),
      ),
    ),
  );

  testWidgets('a fork lists every move the file goes on with, and a click '
      'goes there', (tester) async {
    await pump(tester);
    final height = tester.getSize(find.byType(ForkLine)).height;
    expect(find.text('e4'), findsNothing, reason: 'one way on is no fork');

    fixture.session.cursor.forward();
    await tester.pump();
    expect(find.text('1...'), findsOneWidget);
    for (final san in ['e5', 'c5', 'e6']) {
      expect(find.text(san), findsOneWidget);
    }
    await tester.tap(find.text('c5'));
    await tester.pump();
    expect(fixture.session.cursor.value, NodePath.of([0, 1]));
    expect(find.text('c5'), findsNothing);
    expect(
      tester.getSize(find.byType(ForkLine)).height,
      height,
      reason: 'the line keeps its place between forks',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('its button leaves the main line alone, and opens every line '
      'again', (tester) async {
    await pump(tester);
    final folds = fixture.session.cursor.folds;
    expect(folds.allFolded, isFalse);
    await tester.tap(find.byTooltip('Fold all side lines'));
    await tester.pump();
    expect(folds.allFolded, isTrue);
    await tester.tap(find.byTooltip('Open all side lines'));
    await tester.pump();
    expect(folds.isFolded(NodePath.of([0, 1])), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('has no fold button where the moves over it are not the '
      "session's", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(body: ForkLine(session: fixture.session, folds: false)),
      ),
    );
    fixture.session.cursor.forward();
    await tester.pump();
    expect(find.text('c5'), findsOneWidget);
    expect(find.byTooltip('Fold all side lines'), findsNothing);
  });

  testWidgets('a game with no variation has no line', (tester) async {
    await pump(tester);
    fixture.session.showGame(1);
    await tester.pump();
    expect(tester.getSize(find.byType(ForkLine)).height, 0);
  });

  testWidgets('a game with no variation has the line while it is edited', (
    tester,
  ) async {
    fixture.session.showGame(1);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Column(
            children: [ForkLine(session: fixture.session, keepsRoom: true)],
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(ForkLine)).height, greaterThan(0));
  });
}
