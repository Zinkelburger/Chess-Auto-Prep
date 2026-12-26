import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/app/layout_memory.dart';
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/workspace/action_layout.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_explorer.dart';
import '../support/session_fixture.dart';

void main() {
  test('trainer restores Analysis beside Train', () async {
    final fixture = await openSession('[Result "*"]\n\n1. e4 *');
    addTearDown(fixture.dispose);
    final settings = SettingsStore();
    addTearDown(settings.dispose);
    final explorer = explorerOver(fixture.session, settings: settings);
    addTearDown(explorer.dispose);
    final layout = ActionLayout(
      trainerTabs(),
      explorer,
      opensBeside: true,
      analysisInPanes: true,
    );
    addTearDown(layout.dispose);
    layout.reveal(WorkspaceTab.analysis);
    final saved = layout.snapshot();
    final restored = ActionLayout(
      trainerTabs(),
      explorer,
      opensBeside: true,
      analysisInPanes: true,
    );
    addTearDown(restored.dispose);
    expect(restored.restore(saved), isTrue);
    expect(restored.count, 2);
    expect(restored.snapshot(), saved);
  });

  test(
    'files and modes retain independent layouts, reset and survive immediate exit',
    () async {
      final folder = await Directory.systemTemp.createTemp('layout-memory-');
      addTearDown(() => folder.delete(recursive: true));
      final fixture = await openSession('[Result "*"]\n\n1. e4 *');
      addTearDown(fixture.dispose);
      final pending = PendingWrites();
      final settings = SettingsStore(support: folder)..pendingWrites = pending;
      addTearDown(settings.dispose);
      final explorer = explorerOver(fixture.session, settings: settings);
      addTearDown(explorer.dispose);
      final builder = ActionLayout(newWorkspaceTabs(), explorer)
        ..startBuilding();
      final viewer = ActionLayout(viewerTabs(), explorer);
      addTearDown(builder.dispose);
      addTearDown(viewer.dispose);
      final memory = LayoutMemory(settings, [builder, viewer]);
      addTearDown(memory.dispose);
      memory.select(Mode.repertoires.name, '/a.pgn', builder);
      builder.resizeBoard(0.6);
      builder.book!.value = true;
      builder.reveal(WorkspaceTab.train);
      final original = builder.snapshot();
      memory.select(Mode.repertoires.name, '/b.pgn', builder);
      expect(builder.boardFraction, isNull);
      expect(builder.book!.value, isFalse);
      builder.resizeBoard(0.3);
      memory.select(Mode.pgnViewer.name, '/a.pgn', viewer);
      viewer.resizeBoard(0.5);
      memory.select(Mode.repertoires.name, '/a.pgn', builder);
      expect(builder.snapshot(), original);
      memory.reset();
      expect(builder.boardFraction, isNull);
      expect(builder.book!.value, isFalse);
      builder.resizeBoard(0.55);
      expect(await pending.settle(), isNull); // Includes the 250 ms debounce.
      final reopened = SettingsStore(support: folder);
      addTearDown(reopened.dispose);
      await reopened.load();
      final saved = reopened
          .value
          .workspaceLayouts[jsonEncode(['repertoires', '/a.pgn'])]!;
      expect((jsonDecode(saved) as Map)['board'], 0.55);
    },
  );

  test(
    'corrupt layout metadata cannot hide the primary pane or throw',
    () async {
      final fixture = await openSession('[Result "*"]\n\n1. e4 *');
      addTearDown(fixture.dispose);
      final settings = SettingsStore();
      addTearDown(settings.dispose);
      final explorer = explorerOver(fixture.session, settings: settings);
      addTearDown(explorer.dispose);
      final layout = ActionLayout(newWorkspaceTabs(), explorer);
      addTearDown(layout.dispose);
      final original = layout.snapshot();
      final data = jsonDecode(original) as Map<String, Object?>;
      data['active'] = 0.0;
      expect(layout.restore(jsonEncode(data)), isTrue);
      expect(layout.active, 0);
      data['tree'] = 1;
      final panes = data['panes'] as Map;
      panes['1'] = panes['0'];
      expect(layout.restore(jsonEncode(data)), isFalse);
      expect(layout.snapshot(), original);
      expect(layout.restore('{broken'), isFalse);
      layout.split(0, WorkspaceTab.explorer, PaneSplitDirection.right);
      for (final share in [0.1, 0.9]) {
        layout.resize(layout.root as ActionPaneSplit, share);
        final saved = layout.snapshot();
        expect(layout.restore(saved), isTrue);
        expect((layout.root as ActionPaneSplit).share, share);
      }
    },
  );

  test('a chapter never arranged starts as its repertoire was last arranged, '
      'another repertoire does not', () async {
    final fixture = await openSession('[Result "*"]\n\n1. e4 *');
    addTearDown(fixture.dispose);
    final settings = SettingsStore();
    addTearDown(settings.dispose);
    final explorer = explorerOver(fixture.session, settings: settings);
    addTearDown(explorer.dispose);
    final builder = ActionLayout(newWorkspaceTabs(), explorer);
    addTearDown(builder.dispose);
    final untouched = builder.snapshot();
    final memory = LayoutMemory(settings, [builder]);
    addTearDown(memory.dispose);
    void open(String repertoire, String chapter) => memory.select(
      Mode.repertoires.name,
      '/$repertoire/$chapter.pgn',
      builder,
      among: '/$repertoire',
    );
    open('KID', 'Main');
    builder.split(0, WorkspaceTab.explorer, PaneSplitDirection.right);
    final arranged = builder.snapshot();
    open('KID', 'Sidelines');
    expect(builder.snapshot(), arranged);
    open('Benko', 'Main');
    expect(builder.snapshot(), untouched);
  });

  group('Repertoires saved before it started as one pane with tabs', () {
    late ActionLayout builder;
    setUp(() async {
      final fixture = await openSession('[Result "*"]\n\n1. e4 *');
      addTearDown(fixture.dispose);
      final settings = SettingsStore();
      addTearDown(settings.dispose);
      final explorer = explorerOver(fixture.session, settings: settings);
      addTearDown(explorer.dispose);
      builder = ActionLayout(newWorkspaceTabs(), explorer)..startBuilding();
      addTearDown(builder.dispose);
    });

    /// What such a version wrote: Moves and Expectimax side by side.
    String before({
      double share = 0.5,
      List<String> right = const ['search'],
    }) => jsonEncode({
      'tree': {'direction': 'right', 'share': share, 'first': 0, 'second': 1},
      'active': 1,
      'board': 0.6,
      'book': true,
      'panes': {
        '0': {
          'open': ['moves'],
          'selected': 'moves',
          'empty': false,
        },
        '1': {'open': right, 'selected': right.last, 'empty': false},
      },
    });

    // 2.1.2 and before gave the moves 0.45; half each came after it.
    for (final share in [0.45, 0.5]) {
      test('as it started, the moves at $share, comes up as tabs, its board '
          'and book kept', () {
        expect(builder.restore(before(share: share)), isTrue);
        expect(builder.count, 1);
        expect(builder.openIn(0), [WorkspaceTab.moves, WorkspaceTab.search]);
        expect(builder.pane(0).selected, WorkspaceTab.moves);
        expect(builder.boardFraction, 0.6);
        expect(builder.book!.value, isTrue);
      });
    }

    test('that cannot be read leaves the tabs as they are', () {
      final now = builder.snapshot();
      final broken = jsonDecode(before()) as Map<String, Object?>;
      (broken['panes']! as Map).remove('1');
      for (final saved in ['', '[]', '{"tree":0}', jsonEncode(broken)]) {
        expect(builder.restore(saved), isFalse);
      }
      expect(builder.snapshot(), now);
    });

    test('is another mode\'s to split so by its own choice', () async {
      final fixture = await openSession('[Result "*"]\n\n1. e4 *');
      addTearDown(fixture.dispose);
      final settings = SettingsStore();
      addTearDown(settings.dispose);
      final explorer = explorerOver(fixture.session, settings: settings);
      addTearDown(explorer.dispose);
      final players = ActionLayout(newWorkspaceTabs(), explorer);
      addTearDown(players.dispose);
      expect(players.restore(before(share: 0.45)), isTrue);
      expect(players.count, 2);
    });

    test('arranged by the user stays as it was left', () {
      expect(builder.restore(before(share: 0.35)), isTrue);
      expect(builder.count, 2, reason: 'the divider was dragged');
      expect(builder.restore(before(right: ['search', 'replies'])), isTrue);
      expect(builder.count, 2, reason: 'a tool was opened');
    });

    test('and one split that way since stays split', () {
      builder.split(0, WorkspaceTab.search, PaneSplitDirection.right, from: 0);
      final saved = builder.snapshot();
      builder.joinAll();
      expect(builder.restore(saved), isTrue);
      expect(builder.count, 2);
      expect(builder.snapshot(), saved);
    });
  });

  group('only what the user changed is written', () {
    late SettingsStore settings;
    late PendingWrites pending;
    late ActionLayout layout;
    late LayoutMemory memory;
    setUp(() async {
      final fixture = await openSession('[Result "*"]\n\n1. e4 *');
      addTearDown(fixture.dispose);
      pending = PendingWrites();
      settings = SettingsStore()..pendingWrites = pending;
      addTearDown(settings.dispose);
      final explorer = explorerOver(fixture.session, settings: settings);
      addTearDown(explorer.dispose);
      layout = ActionLayout(viewerTabs(), explorer);
      addTearDown(layout.dispose);
      memory = LayoutMemory(settings, [layout]);
    });
    String key(String path) => jsonEncode(['pgnViewer', path]);

    test('files only looked at write nothing', () async {
      memory
        ..select(Mode.pgnViewer.name, '/a.pgn', layout)
        ..select(Mode.pgnViewer.name, '/b.pgn', layout)
        ..select(Mode.pgnViewer.name, '/a.pgn', layout)
        ..dispose();
      await pending.settle();
      expect(settings.value.workspaceLayouts, isEmpty);
    });

    test('a change is waited for until it is written, and a file looked at '
        'after it writes nothing', () async {
      memory.select(Mode.pgnViewer.name, '/a.pgn', layout);
      layout.resizeBoard(0.6);
      await pending.settleFor(memory);
      expect(settings.value.workspaceLayouts.keys, [key('/a.pgn')]);
      memory
        ..select(Mode.pgnViewer.name, '/b.pgn', layout)
        ..select(Mode.pgnViewer.name, '/c.pgn', layout)
        ..dispose();
      await pending.settle();
      expect(settings.value.workspaceLayouts.keys, [key('/a.pgn')]);
    });
  });
}
