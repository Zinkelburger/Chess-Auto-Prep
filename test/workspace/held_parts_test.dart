import 'package:chess_auto_prep/chess/pgn/chapter_sections.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' show Opened;
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';

const _course = '''
// Color: White

[Event "Ruy"]
[ChapterName "Open games"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 *

[Event "Alapin"]
[ChapterName "Sicilian"]

1. e4 c5 2. c3 *

[Event "Notes"]

1. d4 *
''';

/// Edits held off a file belong to the file: they stay with it whichever of
/// its chapters or games is up.
void main() {
  const path = '/repertoires/Course/Course.pgn';
  final open = ChapterRef.at(path, section: 'Open games');
  final sicilian = ChapterRef.at(path, section: 'Sicilian');
  final unnamed = ChapterRef.at(path);
  late ScriptedDocumentStore store;
  late DocumentSaver saver;
  late DocumentSession session;

  setUp(() async {
    store = ScriptedDocumentStore()
      ..documents[unnamed] = Opened(_course, scriptedRevision(_course));
    saver = DocumentSaver(store, delay: Duration.zero);
    session = DocumentSession(store, saver);
    await session.open(open);
    session.holdsEdits = true;
  });
  tearDown(() {
    session.dispose();
    saver.dispose();
  });

  String onDisk() => (store.documents[unnamed]! as Opened).text;

  test('another chapter of the file is shown with them held, and Save writes '
      'the edits of both', () async {
    session.playMove('c2c4');
    expect(await session.open(sicilian), isA<DocumentOpened>());
    expect(session.source, sicilian);
    expect(session.chapter!.name, 'Sicilian');
    expect(session.tree!.children.single.children.single.san, 'c5');
    expect(session.hasHeldEdits, isTrue);
    session.setComment(NodePath.of(const [0]), 'Best by test');
    expect(onDisk(), _course);

    session.keepHeld();
    await saver.flush();
    expect(saver.settled, isTrue);
    expect(onDisk(), contains('1. c4'));
    expect(onDisk(), contains('{Best by test}'));
    expect(session.source, sicilian);

    // The next edit is written to the chapter up.
    session.holdsEdits = false;
    session.setComment(NodePath.of(const [0]), 'Again');
    await saver.flush();
    expect(onDisk(), contains('{Again}'));
    expect(saver.settled, isTrue);
  });

  test('one game of the file is trained as the file has it, whichever '
      'chapter the edits were made in', () async {
    session.playMove('c2c4');
    expect(await session.open(unnamed, game: 1), isA<DocumentOpened>());
    expect(session.chapter!.lines[1].text, contains('Alapin'));
    expect(session.savedChapter?.game, 1);
    expect(
      session.savedChapter!.tree.children.single.children.single.san,
      'c5',
    );
    expect(await session.open(unnamed, game: 2), isA<DocumentOpened>());
    expect(session.savedChapter?.tree.children.single.san, 'd4');
  });

  test('a file opened as a whole is shown whole with its edits held, as it '
      'is off the disk', () async {
    const named = '[Event "Ruy"]\n[ChapterName "Open games"]\n\n1. e4 e5 *\n';
    store.documents[unnamed] = Opened(named, scriptedRevision(named));
    await session.reloadFromDisk();
    session.playMove('c2c4');
    expect(await session.open(unnamed), isA<DocumentOpened>());
    expect(session.source, unnamed);
    expect(session.chapter!.name, 'Course');
    expect(session.chapter!.lines, hasLength(2));
    expect(session.hasHeldEdits, isTrue);
    expect(session.savedChapter!.name, 'Course');

    session.relocated(ChapterRef.at('/repertoires/Course/Moved.pgn'));
    expect(session.chapter!.name, 'Moved');
    expect(session.savedChapter!.name, 'Moved');
  });

  test('undo goes to the chapter the edit was made in; Discard stays on the '
      'one up', () async {
    session.playMove('c2c4');
    await session.open(sicilian);
    expect(await session.undo(), isA<Restored>());
    expect(session.source, open);
    expect(session.hasHeldEdits, isFalse);
    expect(await session.redo(), isA<Restored>());
    expect(session.source, open);
    expect(session.tree!.children.map((m) => m.san), ['e4', 'c4']);

    await session.open(sicilian);
    session.discardHeld();
    expect(session.source, sicilian);
    expect(session.hasHeldEdits, isFalse);
    expect(session.tree!.children.single.children.single.san, 'c5');
    expect(onDisk(), _course);
    session.holdsEdits = false;
    session.playMove('d2d4');
    await saver.flush();
    expect(saver.settled, isTrue);
    expect(onDisk(), contains('[ChapterName "Sicilian"]'));
  });

  test('one game of the file is shown with them held, and undo keeps showing '
      'games', () async {
    session.playMove('c2c4');
    final file = ChapterRef.at(path);
    expect(await session.open(file, game: 1), isA<DocumentOpened>());
    expect(session.game, 1);
    expect(session.gameCount, 4);
    expect(session.hasHeldEdits, isTrue);
    expect(await session.undo(), isA<Restored>());
    expect(session.game, isNotNull);
    expect(session.hasHeldEdits, isFalse);
    expect(onDisk(), _course);
  });

  test('a chapter or game the file does not have leaves everything as it '
      'was', () async {
    session.playMove('c2c4');
    final shown = session.chapter;
    expect(
      await session.open(ChapterRef.at(path, section: 'Dutch')),
      isA<OpenFailed>(),
    );
    expect(await session.open(unnamed, game: 9), isA<OpenFailed>());
    expect(session.chapter, same(shown));
    expect(session.source, open);
    expect(session.hasHeldEdits, isTrue);
  });

  test('the saved chapter leaves held edits out, on the chapter up', () async {
    final saved = session.chapter;
    session.playMove('c2c4');
    expect(session.savedChapter, same(saved));
    await session.open(sicilian);
    final other = session.savedChapter!;
    expect(other.name, 'Sicilian');
    expect(session.savedChapter, same(other));
    session.setComment(NodePath.of(const [0]), 'Held');
    expect(session.savedChapter, same(other));
    session.keepHeld();
    expect(session.savedChapter, same(session.chapter));
  });

  test('a file renamed shows its new name on the chapter with none of its '
      'own, after an edit too', () async {
    session.holdsEdits = false;
    await session.open(unnamed);
    expect(session.chapter!.name, 'Course');
    session.relocated(ChapterRef.at('/repertoires/Course/Classics.pgn'));
    expect(session.chapter!.name, 'Classics');
    session.playMove('c2c4');
    expect(session.chapter!.name, 'Classics');
  });

  test('renaming the file leaves the names of its chapters alone in held '
      'edits', () async {
    session.playMove('c2c4');
    await session.open(sicilian);
    session.setComment(NodePath.of(const [0]), 'Held');
    session.relocated(ChapterRef.at('/repertoires/Course/Classics.pgn'));
    expect(session.chapter!.name, 'Sicilian');
    await session.undo();
    expect(session.chapter!.name, 'Sicilian');
    await session.undo();
    expect(session.chapter!.name, 'Open games');
  });

  test('Reload after a chapter was renamed here and the file changed outside '
      'shows a chapter the file has', () async {
    const outside = '$_course\n[Event "Outside"]\n\n1. a3 *\n';
    store.documents[unnamed] = Opened(outside, scriptedRevision(outside));
    session.applyToFile(
      (file) => sectionRenamed(file, 'Open games', 'Ruy'),
      section: 'Ruy',
    );
    await saver.flush();
    expect(saver.state, isA<SaveConflict>());
    expect(await session.reloadFromDisk(), isA<DocumentOpened>());
    expect(saver.settled, isTrue);
    expect(session.source, open);
    expect(session.chapter!.name, 'Open games');
    expect(onDisk(), outside);
  });

  test(
    'a line played after the only chapter was given a name joins it',
    () async {
      const plain = '[Event "Ruy"]\n\n1. e4 e5 2. Nf3 *\n';
      final ref = ChapterRef.at('/repertoires/Plain.pgn');
      store.documents[ref] = Opened(plain, scriptedRevision(plain));
      await session.open(ref);
      session
        ..holdsEdits = false
        ..applyToFile((file) => sectionRenamed(file, null, 'Open games'))
        ..playMove('d2d4');
      await saver.flush();
      final text = (store.documents[ref]! as Opened).text;
      expect(text, contains('1. d4'));
      expect(sectionsInText(text), ['Open games']);

      // Undo takes the name back, and the chapter is called by it no more.
      while (session.canUndo) {
        expect(await session.undo(), isA<Restored>());
      }
      expect((store.documents[ref]! as Opened).text, plain);
      expect(session.source, ref);
    },
  );
}
