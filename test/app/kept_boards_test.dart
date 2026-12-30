// The analysis boards in the tabs, kept in a real folder, come back at the
// next launch with their moves, notes, place and side.
import 'dart:io';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/analysis_boards.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/window_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory support;
  setUp(() => support = Directory.systemTemp.createTempSync('kept-boards'));
  tearDown(() => support.deleteSync(recursive: true));

  /// One run of the app, over what the one before left.
  Future<WindowFixture> launch([Settings settings = const Settings()]) async {
    final w = WindowFixture(
      settings: SettingsStore(initial: settings),
      analysisBoards: AnalysisBoardFiles(support),
      exitWait: const Duration(seconds: 5),
    );
    await w.parts.start();
    await w.parts.resumed;
    await pumpEventQueue();
    return w;
  }

  /// Closes [w] as its close button does; answers the settings it left.
  Future<Settings> close(WindowFixture w) async {
    w.parts.prepareToClose();
    expect(await w.parts.exit.mayClose(), isTrue);
    final settings = w.settings.value;
    w.dispose();
    return settings;
  }

  List<String> titles(WindowFixture w) {
    final tabs = w.requests.documents.tabs;
    return [for (final id in tabs.open) tabs.tabOf(id).title];
  }

  List<File> files() {
    final folder = Directory(p.join(support.path, AnalysisBoardFiles.folder));
    return folder.existsSync()
        ? folder.listSync().whereType<File>().toList()
        : const [];
  }

  test('the board left up is up again: its moves, notes, place and side, '
      'more than once', () async {
    var w = await launch();
    w.session
      ..playMove('f2f4')
      ..playMove('d7d5')
      ..setComment(NodePath.of([0]), 'Bird')
      ..cursor.goTo(NodePath.of([0]))
      ..playMove('e7e5')
      ..flip();
    expect(w.session.orientation, Side.black);
    final at = w.session.cursor.value;
    var left = await close(w);

    for (var run = 0; run < 2; run++) {
      w = await launch(left);
      expect(titles(w), ['Analysis']);
      expect(w.session.isScratch, isTrue);
      expect(w.session.cursor.value, at);
      expect(w.session.cursor.currentMove?.san, 'e5');
      expect(w.session.orientation, Side.black);
      final f4 = w.session.tree!.nodeAt(NodePath.of([0]))!;
      expect(f4.children.map((move) => move.san), ['d5', 'e5']);
      expect(f4.comment, 'Bird');
      expect(w.requests.backTo, isNull);
      expect(w.requests.status.text, isNull);
      left = await close(w);
    }
  });

  test('several come back in their places among the files, and each opens '
      'when picked', () async {
    var w = await launch();
    w.session.playMove('e2e4');
    await w.requests.open(kidMain);
    await w.requests.documents.newBoard();
    w.session.playMove('d2d4');
    await w.requests.documents.select(kidMain);
    await pumpEventQueue();
    expect(titles(w), ['Analysis', 'KID', 'Analysis 2']);

    w = await launch(await close(w));
    addTearDown(w.dispose);
    expect(titles(w), ['Analysis', 'KID', 'Analysis 2']);
    expect(w.session.source, kidMain);
    final tabs = w.requests.documents.tabs;
    await w.requests.documents.select(tabs.open.last);
    expect(w.session.cursor.currentMove?.san, 'd4');
    await w.requests.documents.select(tabs.open.first);
    expect(w.session.cursor.currentMove?.san, 'e4');
  });

  test('a board comes back in its mode', () async {
    var w = await launch();
    w.requests.switchTo(Mode.study);
    await pumpEventQueue();
    w.session.playMove('c2c4');
    w = await launch(await close(w));
    addTearDown(w.dispose);
    expect(w.requests.mode, Mode.study);
    expect(w.session.cursor.currentMove?.san, 'c4');
  });

  test('behind a page, it waits in its tab', () async {
    var w = await launch();
    w.session.playMove('c2c4');
    w.requests.switchTo(Mode.databases);
    await pumpEventQueue();
    w = await launch(await close(w));
    addTearDown(w.dispose);
    expect(w.requests.mode, Mode.databases);
    expect(titles(w), ['Analysis', 'Databases']);
    await w.requests.documents.select(w.requests.documents.tabs.open.first);
    expect(w.session.cursor.currentMove?.san, 'c4');
  });

  test('one closed, or with nothing on it, is not kept', () async {
    var w = await launch();
    w.session.playMove('e2e4');
    w.parts.windowLeft();
    await w.parts.env.pendingWrites.settle();
    expect(files(), hasLength(1));
    await w.requests.documents.close(w.requests.documents.tabs.selected);
    w.parts.windowLeft();
    await w.parts.env.pendingWrites.settle();
    expect(files(), isEmpty);
    w.session.playMove('d2d4');
    await w.session.undo();
    final left = await close(w);
    expect(files(), isEmpty);
    expect(left.lastPlace?.board, isNull);
    w = await launch(left);
    addTearDown(w.dispose);
    expect(titles(w), ['Analysis']);
    expect(w.session.tree?.children, isEmpty);
  });

  test('a change is written within moments, with no close: a crash loses '
      'none of it', () async {
    final w = await launch();
    w.session.playMove('g2g4');
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    await w.parts.env.pendingWrites.settle();
    final left = w.settings.value;
    final after = await launch(left);
    addTearDown(after.dispose);
    addTearDown(w.dispose);
    expect(after.session.cursor.currentMove?.san, 'g4');
  });

  test('a board that cannot be read costs only itself; with the settings '
      'lost a board still has its tab', () async {
    var w = await launch();
    w.session.playMove('e2e4');
    await w.requests.documents.newBoard();
    w.session.playMove('d2d4');
    await pumpEventQueue();
    final left = await close(w);
    final broken = files().singleWhere(
      (file) => file.readAsStringSync().contains('1. e4'),
    );
    broken.writeAsStringSync('gone wrong');

    w = await launch(left);
    expect(titles(w), ['Analysis 2']);
    expect(w.session.cursor.currentMove?.san, 'd4');
    await close(w);

    w = await launch();
    addTearDown(w.dispose);
    expect(titles(w), contains('Analysis 2'));
  });

  test('a board the disk will not take is asked about at the close', () async {
    File(p.join(support.path, AnalysisBoardFiles.folder)).writeAsStringSync('');
    final w = await launch();
    addTearDown(w.dispose);
    w.session.playMove('e2e4');
    w.parts.windowLeft();
    expect(
      await w.parts.env.pendingWrites.settle(),
      contains('It was not kept for the next launch.'),
    );
  });
}
