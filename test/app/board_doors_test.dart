// The ways a position comes onto a board from outside a file, on their
// own: a find from the Traps, Ctrl+V on a mode's own screen, and the
// board's entries in the menus.
import 'dart:async';

import 'package:chess_auto_prep/app/board_doors.dart';
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/finds.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/finds_store.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:chess_auto_prep/ui/app_keys.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/repertoire_sides.dart';
import '../support/scripted_files.dart';
import '../support/scripted_store.dart';
import '../support/window_fixture.dart';

void main() {
  late WindowFixture w;
  late bool inspecting;
  late BoardDoors doors;
  setUp(() {
    w = WindowFixture();
    inspecting = false;
    doors = BoardDoors(
      requests: w.requests,
      workspace: w.parts.workspace,
      inspecting: () => inspecting,
    );
  });
  tearDown(() => w.dispose());

  KeptFind kept(Fen root, List<String> sans) => KeptFind(
    id: 1,
    find: Find(
      kind: FindKind.trap,
      sans: sans,
      ply: sans.length,
      keyPly: 0,
      fen: root,
      evalCp: 0,
      lossCp: 0,
      share: 0,
      reach: 1,
      worth: 1,
    ),
    side: Side.black,
    rootFen: root,
    elo: 1500,
    foundAt: DateTime(2026),
  );

  group('a find', () {
    late List<String> line;
    late Fen root;
    setUp(() async {
      await w.requests.open(kidMain);
      root = w.session.tree!.rootFen;
      line = [for (final node in w.session.tree!.mainLine.take(2)) node.san];
    });

    test('the open chapter plays is shown in it', () async {
      doors.openFind(kept(root, line));
      await pumpEventQueue();
      expect(w.session.source, kidMain);
      expect(w.session.cursor.value, NodePath.of(const [0, 0]));
    });

    test('goes to an analysis board while the Analysis tab is up', () async {
      inspecting = true;
      doors.openFind(kept(root, line));
      await pumpEventQueue();
      expect(w.session.isScratch, isTrue);
    });

    test('from another position goes to an analysis board', () async {
      const elsewhere = Fen(
        'rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1',
      );
      doors.openFind(kept(elsewhere, const ['d5']));
      await pumpEventQueue();
      expect(w.session.isScratch, isTrue);
    });
  });

  test('on an analysis board, a find goes to another', () async {
    w.session.playMove('d2d4');
    doors.openFind(kept(Fen.initial, const ['d4']));
    await pumpEventQueue();
    expect(w.session.isScratch, isTrue);
    expect(w.requests.documents.tabs.open, hasLength(2));
    expect(w.session.lookedAt, isNull, reason: 'for no chapter');
  });

  test('a find looked at from a chapter has a tab that names it and its '
      'repertoire, until something else takes the board', () async {
    final documents = w.requests.documents;
    String up() => documents.tabs.tabs
        .firstWhere((tab) => tab.id == documents.tabs.selected)
        .title;
    await w.requests.open(kidMain);
    doors.openFind(kept(Fen.initial, const ['a4']));
    await pumpEventQueue();
    expect(up(), 'Trap · KID');
    // From there to the next, it is still looked at for that chapter.
    doors.openFind(kept(Fen.initial, const ['b4']));
    await pumpEventQueue();
    expect(up(), 'Trap · KID');
    expect(w.session.lookedAt?.from, kidMain);
    // It outlives the window.
    final place = documents.files.last;
    expect(place.path, kidMain.path);
    expect(place.board, isNotNull);
    expect(documents.boards.single.name, 'Trap');
    // A line of something else on the same board says nothing of it.
    await w.requests.analysis.openLine(
      root: Fen.initial,
      sans: const ['c4'],
      ply: 1,
      side: Side.white,
    );
    expect(w.session.lookedAt, isNull);
    expect(up(), startsWith('Analysis'));
  });

  test('finds looked at one after another share a board, until something is '
      'played on it', () async {
    List<String> line() => [
      for (final node in w.session.tree!.mainLine) node.san,
    ];
    await w.requests.open(kidMain);
    doors.openFind(kept(Fen.initial, const ['a4']));
    await pumpEventQueue();
    final tabs = w.requests.documents.tabs.open.length;
    doors.openFind(kept(Fen.initial, const ['b4']));
    await pumpEventQueue();
    expect(line(), ['b4']);
    expect(w.requests.documents.tabs.open, hasLength(tabs));
    // Back at the chapter, the next one takes that board again.
    await w.requests.open(kidMain);
    doors.openFind(kept(Fen.initial, const ['c4']));
    await pumpEventQueue();
    expect(line(), ['c4']);
    expect(w.requests.documents.tabs.open, hasLength(tabs));
    w.session.playMove('e7e5');
    doors.openFind(kept(Fen.initial, const ['h4']));
    await pumpEventQueue();
    expect(line(), ['h4']);
    expect(w.requests.documents.tabs.open, hasLength(tabs + 1));
  });

  test('a find whose tab was closed can be had back after the next one is '
      'looked at, and then gives way again', () async {
    final documents = w.requests.documents;
    List<String> line() => [
      for (final node in w.session.tree!.mainLine) node.san,
    ];
    await w.requests.open(kidMain);
    doors.openFind(kept(Fen.initial, const ['a4']));
    await pumpEventQueue();
    await documents.closeUp();
    doors.openFind(kept(Fen.initial, const ['b4']));
    await pumpEventQueue();
    final second = documents.tabs.selected;
    await documents.reopen();
    expect(line(), ['a4']);
    await documents.close(second);
    final tabs = documents.tabs.open.length;
    doors.openFind(kept(Fen.initial, const ['c4']));
    await pumpEventQueue();
    expect(line(), ['c4']);
    expect(documents.tabs.open, hasLength(tabs));
  });

  test('after a restart the next find takes the last one\'s tab, but not that '
      'of one played on', () async {
    Future<int> tabsAfterRestart() async {
      final documents = w.requests.documents;
      final next = WindowFixture();
      addTearDown(next.dispose);
      next.requests.documents.bringBack(
        documents.files,
        boards: documents.boards,
      );
      await next.requests.open(kidMain);
      final open = next.requests.documents.tabs.open.length;
      BoardDoors(
        requests: next.requests,
        workspace: next.parts.workspace,
        inspecting: () => false,
      ).openFind(kept(Fen.initial, const ['b4']));
      await pumpEventQueue();
      return next.requests.documents.tabs.open.length - open;
    }

    await w.requests.open(kidMain);
    doors.openFind(kept(Fen.initial, const ['a4']));
    await pumpEventQueue();
    expect(await tabsAfterRestart(), 0);
    w.session.playMove('e7e5');
    await pumpEventQueue();
    expect(await tabsAfterRestart(), 1);
  });

  test('a delayed paste preserves another scratch tab’s analysis', () async {
    final clipboard = Completer<String>();
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method != 'Clipboard.getData') return null;
      return {'text': await clipboard.future};
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    final documents = w.requests.documents;
    final inspection = w.parts.workspace.inspection!;
    w.session.playMove('e2e4');
    final sicilianTab = documents.tabs.selected;
    expect(await inspection.show(), isTrue);
    inspection.session.playMove('e7e5');
    inspection.session.cursor.back();
    inspection.session.playMove('c7c5');
    final variation = inspection.session.cursor.value;
    Iterable<String> savedLine() =>
        inspection.session.tree!.lineTo(variation).map((move) => move.san);
    inspection.hide();

    await w.requests.analysis.newEmptyAnalysis();
    expect(documents.tabs.selected, isNot(sicilianTab));
    inspecting = await inspection.show();
    expect(inspecting, isTrue);
    final pending = doors.paste();

    await documents.select(sicilianTab);
    inspecting = await inspection.show();
    expect(inspecting, isTrue);
    expect(savedLine(), ['e4', 'c5']);
    clipboard.complete('1. d4 d5 *');
    await pending;

    inspection.hide();
    expect(await inspection.show(), isTrue);
    expect(savedLine(), ['e4', 'c5']);
  });

  test('a Lichess link pasted in the Analysis tab stays in that tab', () async {
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? {'text': 'https://lichess.org/AbCd1234/black#1'}
          : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final inspection = w.parts.workspace.inspection!;
    w.session.playMove('d2d4');
    inspecting = await inspection.show();
    await doors.paste();
    expect(inspection.session.cursor.currentMove?.san, 'e4');
    expect(inspection.session.orientation, Side.black);
    expect(w.session.cursor.currentMove?.san, 'd4');
  });

  test('on the Analysis tab a link answered once another game is up leaves '
      'both boards alone', () async {
    const file = '[Event "a"]\n\n1. c4 *\n\n[Event "b"]\n\n1. b3 *\n';
    final games = ChapterRef.at('/Documents/pgn_collections/two.pgn');
    w.store.documents[games] = Opened(file, scriptedRevision(file));
    await w.requests.openFile(games);
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? {'text': 'https://lichess.org/AbCd1234'}
          : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final inspection = w.parts.workspace.inspection!;
    inspecting = await inspection.show();
    final gate = Completer<void>();
    w.lichess.holdGame = gate.future;
    final pasting = doors.paste();
    await pumpEventQueue();
    expect(w.requests.status.text, startsWith('Getting that game'));
    w.session.showGame(1);
    gate.complete();
    await pasting;
    expect(inspection.session.cursor.currentMove?.san, isNot('e4'));
    expect(w.requests.status.text, isNull);
  });

  group('Ctrl+V on a mode\'s own screen', () {
    Future<void> screen(WidgetTester tester, {bool field = false}) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: doors.onScreen(
              Focus(
                autofocus: !field,
                child: field
                    ? const TextField(autofocus: true)
                    : const SizedBox(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.runAsync(() => pumpEventQueue());
    }

    testWidgets('pastes, and says what the clipboard held', (tester) async {
      await screen(tester);
      await ctrl(tester, LogicalKeyboardKey.keyC);
      expect(w.requests.status.text, isNull);
      await ctrl(tester, LogicalKeyboardKey.keyV);
      expect(
        w.requests.status.text,
        'Nothing to paste: copy a PGN or FEN first.',
      );
    });

    testWidgets('is the field\'s while a field has the caret', (tester) async {
      await screen(tester, field: true);
      await ctrl(tester, LogicalKeyboardKey.keyV);
      expect(w.requests.status.text, isNull);
    });

    test('a mode without a screen of its own gets none', () {
      expect(doors.onScreen(null), isNull);
    });
  });

  group('the board\'s entries in the menus', () {
    Future<BuildContext> context(WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      return tester.element(find.byType(SizedBox));
    }

    List<String> labels(List<AppAction> actions) => [
      for (final action in actions) action.label,
    ];

    testWidgets('paste the clipboard unless told to take a FEN only', (
      tester,
    ) async {
      final at = await context(tester);
      expect(labels(doors.entries(at)), ['Edit position', AppKey.paste.action]);
      expect(labels(doors.entries(at, paste: false)).last, 'Paste FEN');
    });

    testWidgets('save only the scratch board chosen before a paste completes', (
      tester,
    ) async {
      final at = await context(tester);
      final clipboard = Completer<String>();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        return switch (call.method) {
          'Clipboard.getData' => {'text': await clipboard.future},
          'Clipboard.hasStrings' => {'value': true},
          _ => null,
        };
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      w.session.playMove('e2e4');
      expect(w.session.cursor.currentMove?.san, 'e4');
      final paste = doors.paste();
      final actions = boardActions(
        at,
        doors: doors,
        library: w.library,
        onAnalyze: null,
      );
      actions
          .singleWhere((action) => action.label == 'Save to repertoire')
          .run!();
      await tester.pumpAndSettle();
      await tester.tap(find.text('New repertoire'));
      await tester.pumpAndSettle();

      clipboard.complete('1. d4 *');
      await paste;
      await tester.enterText(
        find.widgetWithText(TextField, 'Repertoire name'),
        'White lines',
      );
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      final target = ref('White lines', 'Main');
      final saved = w.store.documents[target];
      if (saved == null) {
        expect(
          w.requests.status.text,
          isNotEmpty,
          reason: 'explain the declined save',
        );
        expect(w.requests.status.isProblem, isTrue);
      } else {
        final chapter = parseChapter(
          name: target.name,
          text: (saved as Opened).text,
        );
        expect(chapter.tree.mainLine.map((move) => move.san), ['e4']);
      }
    });

    testWidgets('take a FEN only over a repertoire file, where Ctrl+V makes '
        'a repertoire', (tester) async {
      final at = await context(tester);
      final library = w.parts.documents.library;
      List<String> board({VoidCallback? onAnalyze}) => labels(
        boardActions(at, doors: doors, library: library, onAnalyze: onAnalyze),
      );
      w.requests.switchTo(Mode.repertoires);
      expect(board(), contains('Save to repertoire'));
      expect(board(), contains(AppKey.paste.action));
      expect(board(), isNot(contains(AppKey.analysisBoard.action)));
      expect(board(onAnalyze: () {}).first, AppKey.analysisBoard.action);
      await tester.runAsync(() => w.requests.open(kidMain));
      expect(board(), contains('Paste FEN'));
      expect(board(), isNot(contains('Save to repertoire')));
      w.requests.toTrain();
      expect(board(), contains('Paste FEN'));
      w.requests.switchTo(Mode.pgnViewer);
      expect(board(), contains(AppKey.paste.action));
    });
  });
}
