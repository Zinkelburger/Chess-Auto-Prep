import 'dart:async';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/request_result.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/features/library/library_state.dart';
import 'package:chess_auto_prep/features/study/studies_state.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/saved_place.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../support/monkey/monkey_outside.dart' show MemoryDrafts;
import '../support/scripted_input.dart';
import '../support/scripted_store.dart';
import '../support/study_fixture.dart';
import '../support/viewer_fixture.dart';
import '../support/window_fixture.dart';

/// A document tab is its document, whatever that is called: it goes along
/// when the file, its folder or the chapter in it is renamed, and goes when
/// the document is deleted or closed. It belongs to the mode that asked for
/// it, and takes no unsaved work with it.
void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  final mainline = ChapterRef.at('/repertoires/KID/Mainline.pgn');
  final sidelines = ChapterRef.at('/repertoires/KID/Sidelines.pgn');
  final games = collectionRef('Games');
  final course = ChapterRef.at('/repertoires/Course/Course.pgn');
  ChapterRef part(String section) =>
      ChapterRef.at(course.path, section: section);

  void put(DocumentRef ref, String text) =>
      w.store.documents[ref] = Opened(text, scriptedRevision(text));

  /// The whole of what each tab says, on hover; a page has its name alone.
  List<String> titles() {
    final tabs = w.requests.documents.tabs;
    return [
      for (final id in tabs.open) tabs.tabOf(id).hint ?? tabs.tabOf(id).title,
    ];
  }

  Future<void> go(Mode mode) async {
    w.requests.switchTo(mode);
    await pumpEventQueue();
  }

  /// The course read from the list, on [section].
  Future<void> openCourse(String section) async {
    put(course, _course);
    w.chapterFiles.listing = Repertoires([
      RepertoireFolder(
        name: 'Course',
        path: '/repertoires/Course',
        modified: DateTime(2026),
        chapters: [part('Open games'), part('Sicilian'), part('French')],
      ),
    ]);
    await w.library.refresh();
    await w.requests.open(part(section));
  }

  group('renamed', () {
    test('the open chapter keeps its one tab, which closes', () async {
      await w.requests.open(kidMain);
      await w.requests.documents.closeIfBlank(
        w.requests.documents.tabs.open.first,
      );
      expect(titles(), ['Repertoires · KID · Main']);

      final renamed = await w.library.renameChapter(kidMain, 'Mainline');
      expect(renamed, isA<LibraryDone>());
      expect(titles(), ['Repertoires · KID · Mainline']);
      expect(w.requests.documents.tabs.selected, mainline);

      await w.requests.documents.close(mainline);
      expect(titles(), ['Repertoires · Analysis']);
      expect(w.requests.status.text, isNull);
    });

    group('a board looked at for a chapter says its new name', () {
      Future<Object> lookAt() async {
        await w.requests.open(kidMain);
        await w.requests.analysis.openLine(
          root: Fen.initial,
          sans: const ['a4'],
          ply: 1,
          side: Side.black,
          lookedAt: (what: 'Trap', from: kidMain),
        );
        return w.requests.documents.tabs.selected;
      }

      test('though the chapter itself has no tab', () async {
        final board = await lookAt();
        await w.requests.documents.close(kidMain);
        await w.library.refresh();
        final folder = w.library.repertoires.firstWhere((f) => f.name == 'KID');
        await w.library.renameRepertoire(folder, 'Kings');
        expect(w.requests.documents.tabs.tabOf(board).title, 'Trap · Kings');
      });

      test('though its own tab was closed meanwhile', () async {
        final board = await lookAt();
        await w.requests.documents.close(board);
        await w.library.renameChapter(kidMain, 'Mainline');
        await w.requests.documents.reopen();
        expect(w.requests.documents.tabs.selected, board);
        expect(w.session.lookedAt?.from, mainline);
      });
    });

    test('a study does too', () async {
      final study = studyRef('Openings');
      put(study, threeChapterStudy);
      await w.requests.openStudy(study, chapter: 1);
      expect(await w.studies.rename(study, 'Lines'), isA<StudyDone>());
      expect(titles(), ['Study · Lines']);
      expect(w.session.game, 1);
    });

    test('a folder takes along the tabs of its other chapters, where they '
        'stood, with their place and their undo', () async {
      put(sidelines, _sideline);
      await w.requests.open(sidelines);
      w.session.setComment(NodePath.of(const [0]), 'Saved note');
      await w.saver.flush();
      w.session.cursor.forward();
      await w.requests.open(kidMain);
      await w.requests.open(benkoMain);
      await w.requests.open(kidMain);
      final before = titles();

      await w.library.refresh();
      final folder = w.library.repertoires.firstWhere((f) => f.name == 'KID');
      expect(
        await w.library.renameRepertoire(folder, 'Kings'),
        isA<LibraryDone>(),
      );
      expect(titles(), [
        for (final title in before) title.replaceFirst('KID', 'Kings'),
      ]);

      final moved = ChapterRef.at('/repertoires/Kings/Sidelines.pgn');
      await w.requests.documents.select(moved);
      expect(w.session.source, moved);
      expect(w.session.cursor.value, NodePath.of(const [0]));
      expect(w.session.canUndo, isTrue);
      await w.session.undo();
      expect(w.session.commentAt(NodePath.of(const [0])), isNull);
    });

    test('a chapter of a course file, on the board or in its tab, and '
        'back again on undo', () async {
      await openCourse('Sicilian');
      await w.requests.open(part('Open games'));
      final before = titles();

      expect(
        await w.library.renameChapter(part('Open games'), '1 e4 e5'),
        isA<LibraryDone>(),
      );
      expect(titles(), [before[0], 'Repertoires · Course · 1 e4 e5']);
      expect(
        await w.library.renameChapter(part('Sicilian'), '1 e4 c5'),
        isA<LibraryDone>(),
      );
      expect(titles(), [
        'Repertoires · Course · 1 e4 c5',
        'Repertoires · Course · 1 e4 e5',
      ]);

      await w.session.undo();
      await pumpEventQueue();
      expect(titles(), [
        'Repertoires · Course · Sicilian',
        'Repertoires · Course · 1 e4 e5',
      ]);
      await w.session.undo();
      await pumpEventQueue();
      expect(titles(), before);
      await w.requests.documents.select(part('Sicilian'));
      expect(w.session.source, part('Sicilian'));
    });

    test('a chapter of a course file that is not on the board', () async {
      await openCourse('Sicilian');
      await w.requests.open(benkoMain);
      expect(
        await w.library.renameChapter(part('Sicilian'), '1 e4 c5'),
        isA<LibraryDone>(),
      );
      expect(titles(), [
        'Repertoires · Course · 1 e4 c5',
        'Repertoires · benko · Main',
      ]);
      await w.requests.documents.select(part('1 e4 c5'));
      expect(w.session.source, part('1 e4 c5'));
    });

    test('its unsaved edits stay on it', () async {
      await w.requests.open(kidMain);
      w.session.holdsEdits = true;
      w.session.setComment(NodePath.of(const [0]), 'Held note');
      await w.library.renameChapter(kidMain, 'Mainline');
      expect(titles().last, 'Repertoires · KID · Mainline');
      await w.requests.open(benkoMain);
      await w.requests.documents.select(mainline);
      expect(w.session.hasHeldEdits, isTrue);
      expect(
        w.session.commentAt(NodePath.of(const [0])),
        startsWith('Held note'),
      );
    });

    test('its tab comes back at the next launch', () async {
      final kept = WindowFixture(settings: SettingsStore());
      addTearDown(kept.dispose);
      await kept.parts.start();
      await kept.parts.resumed;
      await pumpEventQueue();
      await kept.requests.open(kidMain);
      await kept.requests.open(benkoMain);
      final folder = kept.library.repertoires.firstWhere(
        (f) => f.name == 'KID',
      );
      await kept.library.renameRepertoire(folder, 'Kings');
      expect(kept.settings.value.openTabs, [
        SavedPlace(
          mode: Mode.repertoires.name,
          path: '/repertoires/Kings/Main.pgn',
        ),
        SavedPlace(mode: Mode.repertoires.name, path: benkoMain.path),
      ]);
    });

    test('Back goes to it under its new name', () async {
      await w.requests.open(kidMain);
      await go(Mode.study);
      await w.library.renameChapter(kidMain, 'Mainline');
      expect(await w.requests.back(), isA<RequestDone>());
      expect(w.session.source, mainline);
    });
  });

  group('deleted', () {
    test('the only open chapter goes with its tab, and stays away', () async {
      await w.requests.open(kidMain);
      expect(await w.library.deleteChapter(kidMain), isA<LibraryDone>());
      await pumpEventQueue();
      expect(titles(), ['Repertoires · Analysis']);
      expect(w.session.isScratch, isTrue);

      await go(Mode.pgnViewer);
      await go(Mode.repertoires);
      expect(titles(), ['Repertoires · Analysis']);
      expect(w.requests.status.text, isNull);
    });

    test('the open chapter gives way to the next of its mode', () async {
      await w.requests.open(benkoMain);
      await w.requests.open(kidMain);
      await w.library.deleteChapter(kidMain);
      await pumpEventQueue();
      expect(w.session.source, benkoMain);
      expect(titles(), ['Repertoires · benko · Main']);
    });

    test('a study goes with its tab, and no other mode’s analysis takes '
        'its place', () async {
      w.session.playMove('e2e4');
      final study = studyRef('Openings');
      put(study, threeChapterStudy);
      await w.requests.openStudy(study);
      expect(await w.studies.delete(study), isA<StudyDone>());
      await pumpEventQueue();
      expect(w.requests.mode, Mode.study);
      expect(w.session.tree!.children, isEmpty);
      expect(titles(), ['Repertoires · Analysis', 'Study · Analysis 2']);
      await go(Mode.repertoires);
      expect(w.session.tree!.children.single.san, 'e4');
    });

    test('a chapter that is not on the board', () async {
      await w.requests.open(kidMain);
      await w.requests.open(benkoMain);
      await w.library.deleteChapter(kidMain);
      expect(titles(), ['Repertoires · benko · Main']);
      expect(w.session.source, benkoMain);
    });

    test('a chapter of a course file, on the board or not', () async {
      await openCourse('Sicilian');
      await w.requests.open(part('French'));
      await w.requests.open(benkoMain);
      await w.library.deleteChapter(part('French'));
      expect(titles(), [
        'Repertoires · Course · Sicilian',
        'Repertoires · benko · Main',
      ]);
      await w.requests.documents.select(part('Sicilian'));
      await w.library.deleteChapter(part('Sicilian'));
      await pumpEventQueue();
      expect(titles(), [
        'Repertoires · Course · Open games',
        'Repertoires · benko · Main',
      ]);
      expect(w.session.source, part('Open games'));
    });

    test('unsaved edits on it are kept in their checkpoint', () async {
      final drafts = MemoryDrafts();
      final held = WindowFixture(viewerDrafts: drafts);
      addTearDown(held.dispose);
      await held.parts.start();
      await held.requests.open(kidMain);
      held.session.holdsEdits = true;
      held.session.setComment(NodePath.of(const [0]), 'Held note');
      await held.library.deleteChapter(kidMain);
      await pumpEventQueue();
      expect(held.requests.documents.tabs.isOpen(kidMain), isFalse);
      expect(drafts.kept[kidMain.path]?.text, contains('Held note'));
    });

    test('by another program, it is passed over for the next tab of the '
        'mode, and stays', () async {
      put(sidelines, _sideline);
      await w.requests.open(sidelines);
      await w.requests.open(kidMain);
      await w.requests.open(benkoMain);
      w.store.documents.remove(kidMain);
      await w.requests.documents.close(benkoMain);
      expect(w.session.source, sidelines);
      expect(titles(), [
        'Repertoires · KID · Sidelines',
        'Repertoires · KID · Main',
      ]);
      expect(w.requests.status.text, 'Main is no longer on disk');
    });

    test('out of reach for a moment, the tabs of a mode are all there when '
        'its files are back', () async {
      put(sidelines, _sideline);
      await w.requests.open(sidelines);
      await w.requests.open(kidMain);
      await w.requests.open(benkoMain);
      final before = titles();
      await go(Mode.study);
      final files = {...w.store.documents};
      w.store.documents.clear();
      await go(Mode.repertoires);
      expect(w.session.isScratch, isTrue);
      expect(w.requests.status.text, 'Main is no longer on disk');
      expect(titles(), containsAll(before.skip(1)));
      w.store.documents.addAll(files);
      await w.requests.documents.select(kidMain);
      expect(w.session.source, kidMain);
    });

    test('Back to it says so', () async {
      final study = studyRef('Openings');
      put(study, threeChapterStudy);
      await w.requests.open(benkoMain);
      await w.requests.open(kidMain);
      await w.requests.openStudy(study);
      await w.library.deleteChapter(kidMain);
      await pumpEventQueue();
      expect(await w.requests.back(), isA<RequestRefused>());
      expect(w.requests.mode, Mode.repertoires);
      expect(w.session.source, benkoMain);
      expect(w.requests.status.text, 'Main is no longer on disk');
    });

    test('after staying with a study’s unsaved words, the study leaves '
        'its own mode a board', () async {
      final study = studyRef('Openings');
      put(study, threeChapterStudy);
      await w.requests.openStudy(study);
      w.session.setComment(NodePath.of(const [0]), 'Words');
      w.store.saves.add(const Conflict(null));
      await w.saver.flush();
      expect(
        await w.requests.readInRepertoires(kidMain, []),
        isA<RequestDropped>(),
      );
      await w.library.reloadOpenChapter();
      await w.studies.delete(study);
      await pumpEventQueue();
      expect(w.requests.mode, Mode.study);
      expect(w.requests.documents.modeOnBoard, Mode.study);
    });

    test('by another program, a mode whose only file it was has its own '
        'empty board', () async {
      put(games, threeGameFile);
      await w.requests.openFile(games);
      await go(Mode.repertoires);
      await w.requests.open(kidMain);
      w.store.documents.remove(games);
      await go(Mode.pgnViewer);
      expect(w.requests.mode, Mode.pgnViewer);
      expect(w.session.isScratch, isTrue);
      expect(titles(), contains('Repertoires · KID · Main'));
      expect(w.requests.status.text, 'Games is no longer on disk');
    });

    test('by another program, its tab says so when it is picked, and goes, '
        'but not with unsaved edits', () async {
      await w.requests.open(kidMain);
      w.session.holdsEdits = true;
      w.session.setComment(NodePath.of(const [0]), 'Held note');
      put(sidelines, _sideline);
      await w.requests.open(sidelines);
      await w.requests.open(benkoMain);
      w.store.documents
        ..remove(kidMain)
        ..remove(sidelines);
      await w.requests.documents.select(sidelines);
      expect(w.requests.status.text, 'Sidelines is no longer on disk');
      expect(titles(), [
        'Repertoires · KID · Main',
        'Repertoires · benko · Main',
      ]);
      await w.requests.documents.select(kidMain);
      expect(titles(), contains('Repertoires · KID · Main'));
      expect(w.session.source, benkoMain);
    });
  });

  group('Close file', () {
    test('closes the tab, and the file stays away', () async {
      put(games, threeGameFile);
      await w.requests.openFile(games);
      expect(await w.requests.closeFile(), isA<RequestDone>());
      expect(titles(), ['PGN Viewer · Analysis']);
      await go(Mode.study);
      await go(Mode.pgnViewer);
      expect(w.session.isScratch, isTrue);
      expect(titles(), ['PGN Viewer · Analysis']);
    });

    test('brings up the next file of the mode, with its game list', () async {
      final more = collectionRef('More games');
      put(games, threeGameFile);
      put(more, threeGameFile);
      await w.requests.openFile(games);
      await w.requests.openFile(more);
      expect(await w.requests.closeFile(), isA<RequestDone>());
      expect(w.session.source, games);
      expect(w.viewer.file, games);
    });

    test('goes to what was up before it, in another mode too, and leaves its '
        'own mode an empty board', () async {
      put(games, threeGameFile);
      await w.requests.openFile(games);
      await go(Mode.repertoires);
      w.session.playMove('e2e4');
      await go(Mode.pgnViewer);
      expect(w.session.source, games);
      expect(await w.requests.closeFile(), isA<RequestDone>());
      expect(w.requests.mode, Mode.repertoires);
      expect(w.session.tree!.children.single.san, 'e4');
      await go(Mode.pgnViewer);
      expect(w.session.tree!.children, isEmpty);
      expect(titles(), ['Repertoires · Analysis', 'PGN Viewer · Analysis 2']);
    });
  });

  test('renamed while its tab is brought back and another file is asked for, '
      'held edits still come back from a list', () async {
    put(sidelines, _sideline);
    await w.requests.open(sidelines);
    w.session.holdsEdits = true;
    w.session.setComment(NodePath.of(const [0]), 'Held note');
    await w.requests.open(kidMain);
    await w.requests.open(benkoMain);
    final gate = w.store.readEarly = Completer<void>();
    final picking = w.requests.documents.select(kidMain);
    await pumpEventQueue();
    await w.library.renameChapter(kidMain, 'Mainline');
    final other = w.requests.open(benkoMain);
    await pumpEventQueue();
    gate.complete();
    await Future.wait([picking, other]);
    await w.requests.open(sidelines);
    await pumpEventQueue();
    expect(w.session.hasHeldEdits, isTrue);
    expect(
      w.session.commentAt(NodePath.of(const [0])),
      startsWith('Held note'),
    );
  });

  group('still being read when the user goes elsewhere', () {
    /// Asks with [ask] and goes to [mode] before the disk answers.
    Future<void> gone(Future<Object?> Function() ask, Mode mode) async {
      w.store.hold = true;
      final asking = ask();
      await pumpEventQueue();
      w.requests.switchTo(mode);
      await pumpEventQueue();
      w.store.hold = false;
      w.store.releaseAll();
      await asking;
      await pumpEventQueue();
    }

    test('to a page, the chapter is up when they return', () async {
      await w.requests.open(benkoMain);
      await gone(() => w.requests.open(kidMain), Mode.databases);
      expect(titles().last, 'Repertoires · KID · Main');
      await go(Mode.repertoires);
      expect(w.requests.mode, Mode.repertoires);
      expect(w.session.source, kidMain);
    });

    test('to its own mode, by way of a page, it comes up', () async {
      final more = collectionRef('More games');
      put(games, threeGameFile);
      put(more, threeGameFile);
      await w.requests.openFile(games);
      await go(Mode.repertoires);
      await w.requests.open(kidMain);
      w.store.hold = true;
      final asking = w.requests.openFile(more);
      await pumpEventQueue();
      await go(Mode.databases);
      await gone(() => asking, Mode.pgnViewer);
      expect(w.requests.mode, Mode.pgnViewer);
      expect(w.session.source, more);
    });

    test(
      'to Repertoires, the move found in another mode is up there',
      () async {
        final study = studyRef('Openings');
        put(study, threeChapterStudy);
        await w.requests.open(benkoMain);
        await w.requests.openStudy(study);
        await gone(
          () => w.requests.readInRepertoires(kidMain, []),
          Mode.repertoires,
        );
        expect(w.requests.mode, Mode.repertoires);
        expect(w.session.source, kidMain);
      },
    );

    test('to a mode with nothing open, it does not come up there', () async {
      await gone(() => w.requests.open(kidMain), Mode.pgnViewer);
      expect(w.requests.mode, Mode.pgnViewer);
      expect(w.session.isScratch, isTrue);
      expect(titles().where((title) => title.contains('Main')), isEmpty);
    });

    test(
      'a study on its way does not come up in the mode returned to',
      () async {
        final study = studyRef('Openings');
        put(study, threeChapterStudy);
        await w.requests.open(kidMain);
        await gone(() => w.requests.openStudy(study), Mode.repertoires);
        expect(w.requests.mode, Mode.repertoires);
        expect(w.session.source, kidMain);
      },
    );

    test('a move found in another mode is read in Repertoires, or not at '
        'all', () async {
      await go(Mode.study);
      await gone(() => w.requests.readInRepertoires(kidMain, []), Mode.study);
      expect(w.requests.mode, Mode.study);
      expect(w.session.isScratch, isTrue);

      await gone(
        () => w.requests.readInRepertoires(kidMain, []),
        Mode.databases,
      );
      expect(w.requests.mode, Mode.databases);
      expect(titles().last, 'Repertoires · KID · Main');
      await go(Mode.study);
      expect(w.session.isScratch, isTrue);
      await go(Mode.repertoires);
      expect(w.session.source, kidMain);
    });

    test('another mode’s tab does not come up in the mode kept to', () async {
      final study = studyRef('Openings');
      put(study, threeChapterStudy);
      await w.requests.openStudy(study);
      await go(Mode.repertoires);
      await w.requests.open(kidMain);
      await gone(() => w.requests.documents.select(study), Mode.repertoires);
      expect(w.requests.mode, Mode.repertoires);
      expect(w.session.source, kidMain);
      expect(titles(), contains('Study · Openings'));
    });

    /// Asks for a viewer file and [then] something else before it is read.
    Future<void> overtaken(Future<Object?> Function() then) async {
      put(games, threeGameFile);
      w.store.hold = true;
      final asking = w.requests.openFile(games);
      await pumpEventQueue();
      expect(w.requests.mode, Mode.pgnViewer);
      await then();
      w.store.hold = false;
      w.store.releaseAll();
      await asking;
      await pumpEventQueue();
    }

    test('picking the tab that is up goes back to its mode', () async {
      await w.requests.open(kidMain);
      await overtaken(() => w.requests.documents.select(kidMain));
      expect(w.requests.mode, Mode.repertoires);
      expect(w.session.source, kidMain);
      expect(titles(), contains('Repertoires · KID · Main'));
    });

    test('called off for a paste that comes to nothing, the viewer is left '
        'with a board of its own', () async {
      w.dispose();
      w = WindowFixture(
        input: ScriptedInput()..clipboardText = 'nothing of chess',
      );
      await w.requests.open(kidMain);
      await overtaken(w.requests.analysis.paste);
      expect(w.requests.mode, Mode.pgnViewer);
      expect(w.requests.documents.modeOnBoard, Mode.pgnViewer);
      expect(w.session.isScratch, isTrue);
      expect(titles(), contains('Repertoires · KID · Main'));
      expect(
        w.requests.status.text,
        isNotNull,
        reason: 'why nothing was pasted',
      );
    });

    test('a file asked for while a closed tab’s next one is read comes '
        'up', () async {
      put(games, threeGameFile);
      await w.requests.open(benkoMain);
      await w.requests.open(kidMain);
      w.store.hold = true;
      final closing = w.requests.documents.close(kidMain);
      await pumpEventQueue();
      final asking = w.requests.openFile(games);
      await pumpEventQueue();
      w.store.hold = false;
      w.store.releaseAll();
      await closing;
      expect(await asking, isA<RequestDone>());
      expect(w.requests.mode, Mode.pgnViewer);
      expect(w.session.source, games);
    });

    test('called off for a new board, the board is the viewer’s', () async {
      await overtaken(w.requests.analysis.newEmptyAnalysis);
      expect(w.requests.documents.modeOnBoard, Mode.pgnViewer);
    });

    test('a position set up from a page goes to Repertoires', () async {
      await go(Mode.databases);
      await w.requests.analysis.openPosition(
        const Fen('8/5k2/8/3K4/3P4/8/8/8 w - - 0 1'),
        side: Side.white,
      );
      expect(w.requests.mode, Mode.repertoires);
      final tabs = w.requests.documents.tabs;
      expect(tabs.selected, w.session.analysisPage);
      expect(tabs.tabOf(tabs.selected).hint, startsWith('Repertoires · '));
    });
  });

  group('Discard', () {
    Future<void> openGames() async {
      put(games, threeGameFile);
      await w.requests.openFile(games);
      w.session.holdsEdits = true;
    }

    test('stays on the game that is up', () async {
      await openGames();
      w.session.setComment(NodePath.of(const [0]), 'Held note');
      w.viewer.showGame(2);
      w.session.cursor.forward();
      w.session.discardHeld();
      expect(w.session.game, 2);
      expect(w.session.cursor.value, NodePath.of(const [0]));
      expect(w.session.hasHeldEdits, isFalse);
      w.viewer.showGame(0);
      expect(w.session.commentAt(NodePath.of(const [0])), isNull);
    });

    test('of a tab’s edits brought back on another game, too', () async {
      await openGames();
      w.session.setComment(NodePath.of(const [0]), 'Held note');
      w.viewer.showGame(1);
      await w.requests.analysis.newAnalysisBoard();
      await w.requests.documents.select(games);
      expect(w.session.game, 1);
      expect(w.session.hasHeldEdits, isTrue);
      w.session.discardHeld();
      expect(w.session.game, 1);
    });
  });
}

const _sideline = '''
// Color: White

[Event "Sidelines"]

1. d4 Nf6 *
''';

const _course = '''
// Color: White

[Event "Ruy"]
[ChapterName "Open games"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 *

[Event "Alapin"]
[ChapterName "Sicilian"]

1. e4 c5 2. c3 *

[Event "Advance"]
[ChapterName "French"]

1. e4 e6 2. d4 d5 3. e5 *
''';
