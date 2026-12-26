import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/tournament/result.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_tournaments.dart';
import '../support/window_fixture.dart';

void main() {
  testWidgets(
    'open requests select outside work without replacing the workspace document',
    (tester) async {
      final store = ScriptedTournaments();
      addTearDown(store.dispose);
      Tournament match(String id) => Tournament({
        'id': id,
        'config': {
          'name': id,
          'engines': [
            {'name': 'Alpha'},
            {'name': 'Beta'},
          ],
        },
        'status': 'completed',
        'games': [
          {
            'whiteIndex': 0,
            'blackIndex': 1,
            'whiteName': 'Alpha',
            'blackName': 'Beta',
            'result': 'whiteWins',
          },
        ],
      });
      store.records['outside'] = match('outside');
      store.request = 'outside';
      final app = WindowFixture(
        tournaments: store,
        launchTournament: (_, _) async => const StartFailed('not launched'),
      );
      addTearDown(app.dispose);
      await app.pumpShell(tester);
      await app.requests.open(kidMain);
      final chapter = app.parts.session.chapter;
      await app.parts.tournaments!.listen();
      await tester.pumpAndSettle();
      expect(app.requests.mode, Mode.engineTournament);
      expect(app.parts.session.chapter, same(chapter));
      expect(app.parts.tournaments!.selected!.id, 'outside');
      expect(
        find.textContaining('2 s / move · Round robin · 10 games per pairing'),
        findsOneWidget,
      );
      await tester.tap(find.text('Show final positions'));
      await tester.pumpAndSettle();
      expect(app.parts.settings.value.tournamentFinalPositions, isFalse);
      app.requests.switchTo(Mode.study);
      await tester.pumpAndSettle();
      // Study has its own board; the request must not replace it either.
      final studyBoard = app.parts.session.chapter;
      expect(studyBoard, isNot(same(chapter)));
      store.records['new'] = match('new');
      store.request = 'new';
      store.updates.add(null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 601));
      await tester.pumpAndSettle();
      expect(app.requests.mode, Mode.engineTournament);
      expect(app.parts.tournaments!.selected!.id, 'new');
      expect(app.parts.session.chapter, same(studyBoard));
      store.request = 'missing';
      await app.parts.tournaments!.refresh();
      await tester.pumpAndSettle();
      expect(
        find.textContaining('No tournament called "missing"'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'tournament setup opens through app mode without losing the chapter',
    (tester) async {
      final app = WindowFixture(
        tournaments: ScriptedTournaments(),
        launchTournament: (_, _) async => const StartFailed('not launched'),
      );
      addTearDown(app.dispose);
      await app.pumpShell(tester);
      await app.requests.open(kidMain);
      final chapter = app.parts.session.chapter;
      app.requests.switchTo(Mode.engineTournament);
      await tester.pumpAndSettle();
      expect(find.text('No tournaments yet.'), findsOneWidget);
      await tester.tap(find.text('New tournament…'));
      await tester.pumpAndSettle();
      expect(find.text('Start new run'), findsOneWidget);
      expect(find.text('Games per pairing'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), '');
      await tester.tap(find.text('Start new run'));
      await tester.pumpAndSettle();
      expect(find.text('Name the tournament.'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await app.requests.back();
      await tester.pumpAndSettle();
      expect(app.requests.mode, Mode.repertoires);
      expect(app.parts.session.chapter, same(chapter));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('its tab closed and the page gone to again, it is on what it '
      'was left on', (tester) async {
    final app = WindowFixture(
      tournaments: ScriptedTournaments(),
      launchTournament: (_, _) async => const StartFailed('not launched'),
    );
    addTearDown(app.dispose);
    await app.pumpShell(tester);
    app.requests.switchTo(Mode.engineTournament);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Dragon');
    await tester.pumpAndSettle();
    expect(find.text('Nothing matches "Dragon".'), findsOneWidget);
    await tester.tap(find.byTooltip('Close Engine tournament'));
    await tester.pumpAndSettle();
    expect(app.requests.mode, Mode.repertoires);
    app.requests.switchTo(Mode.engineTournament);
    await tester.pumpAndSettle();
    expect(find.text('Nothing matches "Dragon".'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Dragon'), findsOneWidget);
  });

  testWidgets('its list is where it was scrolled to when its tab is gone '
      'back to', (tester) async {
    final store = ScriptedTournaments();
    addTearDown(store.dispose);
    for (var i = 0; i < 40; i++) {
      store.records['t$i'] = Tournament({
        'id': 't$i',
        'config': {
          'name': 'Match $i',
          'engines': [
            {'name': 'Alpha'},
            {'name': 'Beta'},
          ],
        },
        'status': 'completed',
        'games': const <Object?>[],
      });
    }
    final app = WindowFixture(
      tournaments: store,
      launchTournament: (_, _) async => const StartFailed('not launched'),
    );
    addTearDown(app.dispose);
    await app.pumpShell(tester);
    app.requests.switchTo(Mode.engineTournament);
    await app.parts.tournaments!.listen();
    await tester.pumpAndSettle();
    double scrolled() => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        )
        .position
        .pixels;
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pumpAndSettle();
    final at = scrolled();
    expect(at, greaterThan(0));
    final documents = app.requests.documents;
    await documents.select(documents.tabs.open.first);
    await tester.pumpAndSettle();
    expect(app.requests.mode, Mode.repertoires);
    await documents.select(Mode.engineTournament);
    await tester.pumpAndSettle();
    expect(scrolled(), at);
  });
}
