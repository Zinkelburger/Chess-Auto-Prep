// Opening the app on the files version 2.0.8 left, when a person's games
// (`playerAnalysis`) and the directory (`players`) were two modes. The files
// in test/fixtures/two_player_modes_2.0.8 were written by that version: its
// settings with the board of the first mode made wider, and a directory of
// two people and one group.
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/features/players/analysis_panel.dart';
import 'package:chess_auto_prep/features/players/players_screen.dart';
import 'package:chess_auto_prep/storage/player_files.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/workspace/board/board_and_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/window_fixture.dart';

const _alex = 'hpbq5xi60e-1pye8gx';
const _group = 'hpbq5xix3w-1cq09ta';
final _written = p.join('test', 'fixtures', 'two_player_modes_2.0.8');

void main() {
  late Directory folder;
  late WindowFixture w;
  setUp(() => folder = Directory.systemTemp.createTempSync('players-was-'));
  tearDown(() async {
    w.dispose();
    await folder.delete(recursive: true);
  });

  File kept(String name) => File(p.join(folder.path, name));

  /// The window opened on those files, last left at [place] as 2.0.8 wrote
  /// it.
  Future<void> open(WidgetTester tester, Map<String, String> place) async {
    for (final (name, to) in [
      ('people.json', 'opponents/people.json'),
      ('group.json', 'opponents/tournaments/$_group.json'),
    ]) {
      kept(to).parent.createSync(recursive: true);
      File(p.join(_written, name)).copySync(kept(to).path);
    }
    final settings =
        jsonDecode(File(p.join(_written, 'settings.json')).readAsStringSync())
            as Map<String, Object?>;
    kept(
      'settings.json',
    ).writeAsStringSync(jsonEncode({...settings, 'lastPlace': place}));
    w = WindowFixture(
      settings: SettingsStore(support: folder),
      players: PlayerFiles(Directory(kept('opponents').path)),
    );
    await tester.binding.setSurfaceSize(const Size(1400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(w.window());
    await tester.runAsync(() async {
      await w.parts.start();
      await w.parts.resumed;
    });
    await _settle(tester);
  }

  /// The share of the board pane, as the user last dragged it.
  double? boardShare(WidgetTester tester) => tester
      .widget<BoardAndCard>(find.byType(BoardAndCard))
      .layout!
      .boardFraction;

  testWidgets('left on someone, it opens on them with the panes as they were', (
    tester,
  ) async {
    await open(tester, {'mode': 'playerAnalysis', 'player': _alex});
    expect(w.requests.mode, Mode.players);
    expect(w.requests.opened(Mode.players), _alex);
    expect(find.byType(AnalysisPanel), findsOneWidget);
    // Over their games, and on the tab of their board.
    expect(find.text('Alex Example'), findsNWidgets(2));
    expect(boardShare(tester), closeTo(0.4728, 0.001));
  });

  for (final (name, place) in [
    ('the games of nobody chosen', {'mode': 'playerAnalysis'}),
    ('the directory', {'mode': 'players'}),
    (
      'the directory, someone chosen in the other mode',
      {'mode': 'players', 'player': _alex},
    ),
  ]) {
    testWidgets('left on $name, it opens on the list', (tester) async {
      await open(tester, place);
      expect(w.requests.mode, Mode.players);
      expect(w.requests.onPage, isTrue);
      expect(find.byType(PlayersScreen), findsOneWidget);
      expect(find.text('Bea Example'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('left elsewhere with someone chosen, Players opens on them', (
    tester,
  ) async {
    await open(tester, {'mode': 'databases', 'player': _alex});
    expect(w.requests.mode, Mode.databases);
    expect(w.parts.players.analysis.player, isNull);
    w.requests.switchTo(Mode.players);
    await _settle(tester);
    expect(w.requests.opened(Mode.players), _alex);
    expect(w.parts.players.analysis.player?.id, _alex);
    expect(boardShare(tester), closeTo(0.4728, 0.001));
  });

  testWidgets('left on someone deleted since, it opens on the list', (
    tester,
  ) async {
    await open(tester, {'mode': 'playerAnalysis', 'player': 'gone'});
    expect(w.requests.onPage, isTrue);
    expect(find.byType(PlayersScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('going through both levels leaves the people and the group as '
      'they were written', (tester) async {
    await open(tester, {'mode': 'players'});
    await tester.tap(find.text('Groups'));
    await _settle(tester);
    await tester.tap(find.text('Club Open'));
    await _settle(tester);
    await tester.tap(find.text('Alex Example'));
    await _settle(tester);
    expect(find.text('1 of 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Next player: Bea Example'));
    await _settle(tester);
    await tester.tap(find.byTooltip('Back to Club Open'));
    await _settle(tester);
    expect(find.byType(PlayersScreen), findsOneWidget);
    for (final (name, at) in [
      ('people.json', 'opponents/people.json'),
      ('group.json', 'opponents/tournaments/$_group.json'),
    ]) {
      expect(
        kept(at).readAsStringSync(),
        File(p.join(_written, name)).readAsStringSync(),
      );
    }
  });

  testWidgets('what is kept now is what 2.0.8 reads: the mode names it knows', (
    tester,
  ) async {
    await open(tester, {'mode': 'players'});
    await tester.tap(find.text('Alex Example'));
    await _settle(tester);
    expect(w.settings.value.lastPlace!.toJson(), {
      'mode': 'playerAnalysis',
      'player': _alex,
    });
    await tester.tap(find.byTooltip('Back to all players'));
    await _settle(tester);
    expect(w.settings.value.lastPlace!.toJson(), {'mode': 'players'});
  });
}

/// Real reads land between frames.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}
