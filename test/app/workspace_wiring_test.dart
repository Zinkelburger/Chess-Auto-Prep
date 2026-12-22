import 'dart:async';

// The workspace's wiring: the engine starts again only for a change to
// which engine it is, its threads or its table, not for more lines.
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/net/recent_games.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' show Opened;
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/my_games_fixture.dart';
import '../support/scripted_engine.dart';
import '../support/scripted_store.dart';
import '../support/viewer_fixture.dart';
import '../support/window_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Show threat enables the threat on the Analysis tab', (
    tester,
  ) async {
    final w = WindowFixture(
      launchEngine: ({required cores, required memoryMb}) async =>
          Started(ScriptedEngine()),
    );
    addTearDown(w.dispose);
    await w.parts.start();
    await w.parts.resumed;
    final collection = collectionRef('Games');
    w.store.documents[collection] = Opened(
      threeGameFile,
      scriptedRevision(threeGameFile),
    );
    await w.requests.openFile(collection, game: 0);
    expect(w.session.source, collection);
    final inspection = w.parts.workspace.inspection!;
    expect(await inspection.show(), isTrue);
    final displayed = w.parts.workspace.inspecting;
    final settingsOpen = ValueNotifier(false);
    addTearDown(settingsOpen.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: EnginePane(
            session: displayed.session,
            analysis: displayed.analysis,
            settings: displayed.settings,
            coresAvailable: displayed.coresAvailable,
            settingsOpen: settingsOpen,
          ),
        ),
      ),
    );
    expect(inspection.engine.enabled, isTrue);
    await tester.tap(find.byTooltip('Show threat'));
    await tester.pumpAndSettle();
    expect(displayed.settings.value.engineThreat, isTrue);
    expect(inspection.engine.threatShown, isTrue);
    expect(find.byTooltip('Hide threat'), findsOneWidget);
  });

  test('a game review starts its engine without the cores the board keeps, '
      'whether the board\'s engine is on or not', () async {
    final asked = <int>[];
    final w = WindowFixture(
      launchEngine: ({required cores, required memoryMb}) async {
        asked.add(cores);
        return Started(ScriptedEngine());
      },
    );
    addTearDown(w.dispose);
    await w.parts.start();
    final machine = w.parts.env.coresAvailable;
    await w.settings.update(w.settings.value.copyWith(engineCores: machine));
    final collection = collectionRef('Games');
    w.store.documents[collection] = Opened(
      threeGameFile,
      scriptedRevision(threeGameFile),
    );
    await w.requests.openFile(collection, game: 0);
    asked.clear();
    unawaited(w.parts.workspace.review!.start());
    await pumpEventQueue();
    expect(asked, [w.settings.value.jobCoresOn(machine)]);
    expect(w.analysis.enabled, isFalse);
  });

  test('a check of a player and a review of the user\'s games are engine jobs '
      'on the cores of one', () async {
    final asked = <int>[];
    final w = WindowFixture(
      launchEngine: ({required cores, required memoryMb}) async {
        asked.add(cores);
        return Started(ScriptedEngine());
      },
      gameSites: [
        ScriptedSite(GameSite.lichess, [
          const GamesFetched([scholarsMate]),
        ]),
      ],
    );
    addTearDown(w.dispose);
    await w.accounts.setUsername(GameSite.lichess, 'Me');
    await w.parts.start();
    final machine = w.parts.env.coresAvailable;
    await w.settings.update(w.settings.value.copyWith(engineCores: machine));
    final jobs = w.parts.workspace.jobs!;
    asked.clear();
    final players = w.parts.players;
    const ref = DocumentRef('/alex.pgn');
    const game =
        '[Event "E"]\n[White "Alex"]\n[Black "Bob"]\n[Result "1-0"]\n\n'
        '1. e4 1-0\n';
    w.store.documents[ref] = Opened(game, scriptedRevision(game));
    await players.analysis.select(
      Player.create('Alex').edited({
        'pgn_files': [ref.path],
      }),
    );
    unawaited(players.hunt.start());
    await pumpEventQueue();
    expect(jobs.activeKind, EngineJobKind.playerCheck);
    expect(asked, [w.settings.value.jobCoresOn(machine)]);
    players.hunt.stop();
    expect(jobs.activeKind, isNull);

    asked.clear();
    unawaited(w.parts.training.myGames.start());
    for (var i = 0; i < 50 && asked.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(jobs.activeKind, EngineJobKind.gamesReview);
    expect(asked, [w.settings.value.jobCoresOn(machine)]);
  });

  test('the engine starts again for new threads, not for more lines', () async {
    var launches = 0;
    final w = WindowFixture(
      launchEngine: ({required cores, required memoryMb}) async {
        launches++;
        return Started(ScriptedEngine());
      },
    );
    addTearDown(w.dispose);
    await w.parts.start();
    await w.analysis.enable();
    await pumpEventQueue();
    expect(w.analysis.enabled, isTrue);
    final before = launches;
    expect(before, greaterThan(0));
    final settings = w.settings;
    await settings.update(
      settings.value.copyWith(engineLines: settings.value.engineLines + 1),
    );
    await pumpEventQueue();
    expect(launches, before, reason: 'more lines start nothing');
    await settings.update(
      settings.value.copyWith(engineCores: settings.value.engineCores + 1),
    );
    await pumpEventQueue();
    expect(launches, greaterThan(before));
  });
}
