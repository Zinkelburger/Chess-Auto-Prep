// A step that names two files and is refused with nothing written, over real
// files: the player is told why, and the chapter on screen takes and saves
// the next edit.
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/chess/pgn/games_written.dart';
import 'package:chess_auto_prep/chess/pgn/line_moves.dart';
import 'package:chess_auto_prep/features/library/library.dart';
import 'package:chess_auto_prep/features/library/library_state.dart';
import 'package:chess_auto_prep/storage/book_list.dart';
import 'package:chess_auto_prep/storage/chapter_directory.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' as storage;
import 'package:chess_auto_prep/storage/training_rows.dart';
import 'package:chess_auto_prep/workspace/book/books.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../storage/store_fixture.dart';
import '../support/viewer_fixture.dart';

const _course =
    '// Color: White\n\n'
    '[Event "King"]\n[ChapterName "A"]\n[LineID "king"]\n\n1. e4 *\n\n'
    '[Event "Queen"]\n[ChapterName "A"]\n[LineID "queen"]\n\n1. d4 *\n\n'
    '[Event "Sibling"]\n[ChapterName "Sibling"]\n[LineID "sib"]\n\n1. c4 *\n';
const _other =
    '// Color: White\n\n[Event "Reti"]\n[LineID "reti"]\n\n1. Nf3 *\n';

void main() {
  late StoreFixture disk;
  late Books books;
  late DocumentSaver saver;
  late DocumentSession session;
  late Library library;
  late ChapterRef chapter;
  late ChapterRef other;
  late File bookFile;

  setUp(() async {
    disk = await StoreFixture.create();
    chapter = ChapterRef.at(
      disk.ref('repertoires/Course/Course.pgn').path,
      section: 'A',
    );
    other = ChapterRef.at(disk.ref('repertoires/Course/Other.pgn').path);
    await disk.put(chapter, _course);
    await disk.put(other, _other);
    bookFile = File(p.join(disk.support.path, 'books.json'));
    await bookFile.writeAsString(
      BookList(
        active: 'one',
        books: [
          Book(
            id: 'one',
            name: 'Preparation',
            chapters: {const BookChapter('Course/Course.pgn', 'A')},
          ),
        ],
      ).encode(),
    );
    final root = p.join(disk.documents.path, 'repertoires');
    books = Books(store: disk.store.books, root: root);
    await books.load();
    saver = DocumentSaver(disk.store, delay: Duration.zero, books: books);
    session = DocumentSession(disk.store, saver);
    library = Library(
      files: ChapterDirectory(Directory(root), recovery: disk.store.recovery),
      documents: disk.store,
      saver: saver,
      session: session,
      picker: ScriptedPicker(),
      root: root,
      books: books,
    );
    await library.refresh();
    await session.open(chapter);
  });
  tearDown(() async {
    library.dispose();
    session.dispose();
    saver.dispose();
    books.dispose();
    await disk.dispose();
  });

  Future<String> onDisk(ChapterRef ref) => File(ref.path).readAsString();

  /// A note typed now reaches the file.
  Future<void> stillTakesAndSavesAnEdit() async {
    expect(saver.referencesPending, isFalse);
    session.cursor.forward();
    session.setComment(session.cursor.value, 'typed afterwards');
    expect(session.refusedEdit, isNull);
    await saver.flush();
    expect(saver.state, isA<Saved>());
    expect(await onDisk(chapter), contains('typed afterwards'));
  }

  Future<void> moveQueenLine() async {
    expect(await library.moveLines(games: {1}, to: other), isA<LibraryDone>());
    expect(await onDisk(chapter), isNot(contains('"queen"')));
    expect(await onDisk(other), contains('"queen"'));
  }

  test('undoing a rename after a book changed', () async {
    expect(await library.renameChapter(chapter, 'B'), isA<LibraryDone>());
    books.rename(books.active, 'Winter open');
    await books.settled;
    final kept = await bookFile.readAsString();
    final renamed = await onDisk(chapter);
    final undone = await session.undo();
    expect(
      (undone as UndoRefused).reason,
      'Could not do that: your books have changed since the rename.',
    );
    expect(await onDisk(chapter), renamed);
    expect(await bookFile.readAsString(), kept);
    await stillTakesAndSavesAnEdit();
  });

  test('undoing a line move after more training', () async {
    final streaks = File(p.join(disk.documents.path, streaksFile));
    await streaks.writeAsString(
      '$streaksHeader\n${chapter.path},queen,0,3,1\n',
    );
    await moveQueenLine();
    final trained = '${await streaks.readAsString()}${other.path},reti,0,1,0\n';
    await streaks.writeAsString(trained);
    final moved = await onDisk(chapter);
    final undone = await session.undo();
    expect(
      (undone as UndoRefused).reason,
      'Could not do that: training progress has changed since the lines were '
      'moved.',
    );
    expect(await onDisk(chapter), moved);
    expect(await streaks.readAsString(), trained);
    await stillTakesAndSavesAnEdit();
  });

  for (final deleted in [false, true]) {
    test('undoing a line move after the other chapter was '
        '${deleted ? 'deleted' : 'edited'}', () async {
      await moveQueenLine();
      final moved = await onDisk(chapter);
      final file = File(other.path);
      deleted
          ? await file.delete()
          : await file.writeAsString(_other.replaceFirst('Nf3', 'b3'));
      final undone = await session.undo();
      expect(
        (undone as UndoRefused).reason,
        'Could not do that: the other chapter has changed since the lines '
        'were moved.',
      );
      expect(await onDisk(chapter), moved);
      await stillTakesAndSavesAnEdit();
    });
  }

  test('a line move into a chapter that changed on the way', () async {
    final read = await disk.store.open(other) as storage.Opened;
    final prepared = await session.externalEdits.prepare(
      (c) => linesTakenOut(c, games: {1}),
    );
    await File(other.path).writeAsString(_other.replaceFirst('Nf3', 'b3'));
    final result = await session.externalEdits.commit(
      prepared as PreparedDocumentEdit,
      (primary) => disk.store.savePair(
        primary,
        storage.DocumentEdit(
          ref: other,
          text: '$_other\n[Event "Queen"]\n[LineID "queen"]\n\n1. d4 *\n',
          expected: read.revision,
          scope: GamesEdited(GamesWritten(appended: 1)),
        ),
        operationId: 'line-move',
      ),
    );
    expect(result, isA<storage.Conflict>());
    // It is the other file that changed: this one is as it was.
    expect(saver.state, isA<Saved>());
    expect(await onDisk(chapter), _course);
    await stillTakesAndSavesAnEdit();
  });

  for (final (what, bytes) in <(String, List<int>)>[
    ('is not JSON', utf8.encode('{"version": 1, "books": [')),
    ('was left as zeros by a crash', List.filled(64, 0)),
    ('is not text', [0x7b, 0xff, 0xfe]),
    ('is of a newer version', utf8.encode('{"version": 2, "books": []}')),
  ]) {
    test('renaming a chapter while books.json $what', () async {
      final logged = loggedFromNow();
      await bookFile.writeAsBytes(bytes);
      await books.load();
      expect(await library.renameChapter(chapter, 'B'), isA<LibraryDone>());
      expect(await onDisk(chapter), contains('[ChapterName "B"]'));
      expect(await bookFile.readAsBytes(), bytes);
      expect(
        logged.map((entry) => entry.action),
        contains(contains('leave the unreadable')),
      );
      expect(disk.quarantined(), isEmpty);
      await stillTakesAndSavesAnEdit();
      // The rename and the note go back as any other.
      expect(await session.undo(), isA<Restored>());
      expect(await session.undo(), isA<Restored>());
      expect(await onDisk(chapter), _course);
      expect(await bookFile.readAsBytes(), bytes);
    });
  }

  test('renaming a chapter a book names in a books.json that begins with a '
      'byte-order mark', () async {
    final marked = '\ufeff${await bookFile.readAsString()}';
    await bookFile.writeAsString(marked);
    await books.load();
    expect(await library.renameChapter(chapter, 'B'), isA<LibraryDone>());
    final now = await bookFile.readAsBytes();
    expect(now.take(3), [0xef, 0xbb, 0xbf]);
    expect(utf8.decode(now), contains('"section":"B"'));
    await stillTakesAndSavesAnEdit();
    expect(await session.undo(), isA<Restored>());
    expect(await session.undo(), isA<Restored>());
    expect(await bookFile.readAsBytes(), utf8.encode(marked));
  });

  test('renaming a chapter after books.json was damaged unseen takes one '
      'retry', () async {
    await bookFile.writeAsString('damaged');
    expect(await library.renameChapter(chapter, 'B'), isA<LibraryFailure>());
    await session.retrySave();
    expect(await onDisk(chapter), contains('[ChapterName "B"]'));
    expect(await bookFile.readAsString(), 'damaged');
    await stillTakesAndSavesAnEdit();
  });

  test('renaming a chapter a book names beside an entry that cannot be read '
      'takes the book along', () async {
    final json =
        jsonDecode(await bookFile.readAsString()) as Map<String, Object?>;
    final book = (json['books']! as List).single as Map<String, Object?>;
    const bad = {'path': '../Up.pgn', 'section': null};
    (book['chapters']! as List).add(bad);
    await bookFile.writeAsString(jsonEncode(json));
    await books.load();
    expect(await library.renameChapter(chapter, 'B'), isA<LibraryDone>());
    final now = jsonDecode(await bookFile.readAsString()) as Map;
    expect(((now['books'] as List).single as Map)['chapters'], [
      {'path': 'Course/Course.pgn', 'section': 'B'},
      bad,
    ]);
    await stillTakesAndSavesAnEdit();
  });
}
