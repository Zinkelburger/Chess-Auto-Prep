import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/workspace_requests.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/features/my_games/my_games_part.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' as store;
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';
import '../support/study_fixture.dart';
import '../support/viewer_fixture.dart';
import '../support/window_fixture.dart';

/// Each mode's documents are its own: going to a mode brings up the
/// document it had, never the one the last mode left on the board.
void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  final classics = collectionRef('Classic games');
  void keepClassics() => w.store.documents[classics] = store.Opened(
    threeGameFile,
    scriptedRevision(threeGameFile),
  );

  /// The whole of what the tab [id] says, on hover.
  String titleOf(Object id) => w.requests.documents.tabs.tabOf(id).hint ?? '';
  String shownTitle() => titleOf(w.requests.documents.tabs.selected);

  Future<void> go(Mode mode) async {
    w.requests.switchTo(mode);
    await pumpEventQueue();
  }

  test('a mode with nothing open shows a board of its own, not the file '
      'the last mode was reading', () async {
    keepClassics();
    await w.requests.openFile(classics, game: 1);
    expect(w.requests.mode, Mode.pgnViewer);

    await go(Mode.study);

    expect(w.requests.mode, Mode.study);
    expect(w.session.source, isNull);
    expect(w.session.isScratch, isTrue);
    expect(w.session.tree!.children, isEmpty);
    expect(shownTitle(), startsWith('Study · '));
    expect(titleOf(classics), 'PGN Viewer · Classic games');
  });

  test(
    'coming back to a mode brings back its document, game and move',
    () async {
      keepClassics();
      await w.requests.openFile(classics, game: 1);
      w.session.cursor.forward();
      w.session.cursor.forward();
      final cursor = w.session.cursor.value;

      await go(Mode.myGames);
      await go(Mode.pgnViewer);

      expect(w.session.source, classics);
      expect(w.session.game, 1);
      expect(w.session.cursor.value, cursor);
      expect(shownTitle(), 'PGN Viewer · Classic games');
    },
  );

  test('tab titles name the mode the document is in, not the mode on '
      'screen', () async {
    await w.requests.open(kidMain);
    expect(titleOf(kidMain), 'Repertoires · KID · Main');
    await go(Mode.pgnViewer);
    expect(titleOf(kidMain), 'Repertoires · KID · Main');
    w.requests.openFromPage(Mode.players, 'alex');
    await pumpEventQueue();
    expect(titleOf(kidMain), 'Repertoires · KID · Main');
    await go(Mode.repertoires);
    expect(w.session.source, kidMain);
    expect(shownTitle(), 'Repertoires · KID · Main');
  });

  test('visiting modes again opens no more tabs', () async {
    keepClassics();
    await w.requests.open(kidMain);
    await w.requests.openFile(classics, game: 0);
    w.requests.openFromPage(Mode.players, 'alex');
    const tour = [
      Mode.study,
      Mode.myGames,
      Mode.players,
      Mode.repertoires,
      Mode.pgnViewer,
    ];
    for (final mode in [...tour, ...tour]) {
      await go(mode);
    }
    final open = [...w.requests.documents.tabs.open];
    for (final mode in [...tour, ...tour]) {
      await go(mode);
      expect(w.requests.mode, mode);
    }
    expect(w.requests.documents.tabs.open, open);
    // The two files, the board of the person open, and one empty board.
    expect(open, hasLength(4));
    expect(w.session.source, classics);
    await go(Mode.repertoires);
    expect(w.session.source, kidMain);
  });

  test('an empty board goes with the user rather than multiplying', () async {
    expect(w.requests.documents.tabs.open, hasLength(1));
    for (final mode in [Mode.pgnViewer, Mode.study, Mode.myGames]) {
      await go(mode);
      expect(w.requests.documents.tabs.open, hasLength(1));
      expect(
        shownTitle(),
        startsWith(switch (mode) {
          Mode.pgnViewer => 'PGN Viewer',
          final mode => mode.label,
        }),
      );
    }
  });

  test(
    'a mode with a screen of its own leaves the document where it is',
    () async {
      await w.requests.open(kidMain);
      await go(Mode.players);
      expect(w.session.source, kidMain);
      await go(Mode.databases);
      await go(Mode.repertoires);
      expect(w.session.source, kidMain);
      expect(shownTitle(), 'Repertoires · KID · Main');
    },
  );

  test('closing a tab goes to the one that was up before it, in its '
      'mode', () async {
    keepClassics();
    await w.requests.open(kidMain);
    await go(Mode.pgnViewer);
    await w.requests.openFile(classics, game: 0);
    await w.requests.documents.close(classics);
    expect(w.requests.mode, Mode.repertoires);
    expect(w.session.source, kidMain);
    expect(shownTitle(), 'Repertoires · KID · Main');
  });

  test(
    'a request that hands a document to another mode takes it along',
    () async {
      keepClassics();
      await w.requests.openFile(classics, game: 0);
      // A study opened from elsewhere is up in Study, not the viewer's file.
      final study = studyRef('Openings');
      w.store.documents[study] = store.Opened(
        threeChapterStudy,
        scriptedRevision(threeChapterStudy),
      );
      expect(await w.requests.openStudy(study, chapter: 1), isA<RequestDone>());
      expect(w.requests.mode, Mode.study);
      expect(w.session.source, study);
      expect(shownTitle(), 'Study · Openings');

      // One set up on the puzzles goes to Repertoires on its own board.
      await go(Mode.myGames);
      w.requests.myGames.turnTo(MyGamesPart.puzzles);
      await pumpEventQueue();
      expect(
        await w.requests.analysis.openPosition(Fen.initial, side: Side.black),
        isA<RequestDone>(),
      );
      expect(w.requests.mode, Mode.repertoires);
      expect(w.session.isScratch, isTrue);
      expect(shownTitle(), startsWith('Repertoires · '));

      // A line read in Repertoires from the viewer is Repertoires’.
      await go(Mode.pgnViewer);
      expect(w.session.source, classics);
      expect(
        await w.requests.readInRepertoires(kidMain, const []),
        isA<RequestDone>(),
      );
      expect(w.requests.mode, Mode.repertoires);
      expect(titleOf(kidMain), 'Repertoires · KID · Main');
      expect(titleOf(classics), 'PGN Viewer · Classic games');
      expect(w.session.cursor.value, const NodePath.root());
    },
  );

  test('the document on the board handed to another mode goes with it, '
      'and comes back with that mode', () async {
    final study = studyRef('Openings');
    w.store.documents[study] = store.Opened(
      threeChapterStudy,
      scriptedRevision(threeChapterStudy),
    );
    await w.requests.openStudy(study, chapter: 1);
    expect(shownTitle(), 'Study · Openings');
    // Read in PGN Viewer: the same chapter, already on the board.
    expect(await w.requests.readInViewer(study, game: 1), isA<RequestDone>());
    expect(w.requests.mode, Mode.pgnViewer);
    expect(shownTitle(), 'PGN Viewer · Openings');

    await go(Mode.repertoires);
    await go(Mode.pgnViewer);
    expect(w.session.source, study);
    expect(w.session.game, 1);
  });

  test('a study handed to the viewer comes back with its game list when '
      'its tab is picked', () async {
    final study = studyRef('Openings');
    w.store.documents[study] = store.Opened(
      threeChapterStudy,
      scriptedRevision(threeChapterStudy),
    );
    await w.requests.openStudy(study, chapter: 1);
    await w.requests.readInViewer(study, game: 1);
    expect(w.viewer.file, study);
    keepClassics();
    await w.requests.openFile(classics, game: 0);
    expect(w.viewer.file, classics);

    await go(Mode.repertoires);
    await w.requests.documents.select(study);
    expect(w.requests.mode, Mode.pgnViewer);
    expect(w.session.source, study);
    expect(w.session.game, 1);
    expect(w.viewer.file, study);
  });

  test('Back after picking another mode\'s tab goes to the document and '
      'mode that were up before it', () async {
    final study = studyRef('Openings');
    w.store.documents[study] = store.Opened(
      threeChapterStudy,
      scriptedRevision(threeChapterStudy),
    );
    await w.requests.openStudy(study, chapter: 1);
    await go(Mode.repertoires);
    await w.requests.open(kidMain);

    await w.requests.documents.select(study);
    expect(w.requests.mode, Mode.study);
    expect(w.session.source, study);
    final back = w.requests.backTo!;
    expect(back.mode, Mode.repertoires);
    expect(back.source, kidMain);

    expect(await w.requests.back(), isA<RequestDone>());
    expect(w.requests.mode, Mode.repertoires);
    expect(w.session.source, kidMain);
  });

  test('Back and Forward bring back the analysis board each mode had, '
      'with its moves', () async {
    w.session.playMove('e2e4');
    final builderBoard = w.requests.documents.tabs.selected;
    await go(Mode.study);
    final studyBoard = w.requests.documents.tabs.selected;
    expect(studyBoard, isNot(builderBoard));
    w.session.playMove('d2d4');

    expect(await w.requests.back(), isA<RequestDone>());
    expect(w.requests.mode, Mode.repertoires);
    expect(w.requests.documents.tabs.selected, builderBoard);
    expect(w.session.tree!.children.single.san, 'e4');
    expect(shownTitle(), startsWith('Repertoires · '));
    expect(titleOf(studyBoard), startsWith('Study · '));

    expect(await w.requests.forward(), isA<RequestDone>());
    expect(w.requests.mode, Mode.study);
    expect(w.requests.documents.tabs.selected, studyBoard);
    expect(w.session.tree!.children.single.san, 'd4');
  });

  test('a file read in the viewer and handed to Study comes back in Study '
      'when its tab is picked', () async {
    // Inside Documents, so picking the viewer's tab reads it where it is.
    final study = ChapterRef.at('/Documents/studies/Openings.pgn');
    w.store.documents[study] = store.Opened(
      threeChapterStudy,
      scriptedRevision(threeChapterStudy),
    );
    await w.requests.readInViewer(study, game: 1);
    expect(shownTitle(), 'PGN Viewer · Openings');
    // Open in Study: the same chapter, already on the board.
    expect(await w.requests.openStudy(study, chapter: 1), isA<RequestDone>());
    expect(shownTitle(), 'Study · Openings');

    await go(Mode.repertoires);
    await w.requests.documents.select(study);
    expect(w.requests.mode, Mode.study);
    expect(w.session.source, study);
    expect(shownTitle(), 'Study · Openings');
  });
}
