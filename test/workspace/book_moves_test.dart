import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_heading.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart';
import 'package:chess_auto_prep/chess/uci_move.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/book/book_mark.dart';
import 'package:chess_auto_prep/workspace/book/book_moves.dart';
import 'package:chess_auto_prep/workspace/book/books.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_shelf.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../support/books_fixture.dart';
import '../support/scripted_files.dart';
import '../support/scripted_store.dart';
import '../support/session_fixture.dart';

/// The chapter on the board.
const italian = '''
// Color: White

[Event "Italian"]
[Result "*"]

1. e4 e5 2. Nf3 {Develops. [%eval 0.3]} 2... Nc6 3. Bc4 *
''';

/// Another chapter of the book, whose lines reach the Italian's position by
/// another order of moves.
const knights = '''
// Color: White

[Event "Knights"]
[Result "*"]

1. Nf3 Nc6 2. e4 e5 3. Bb5 {The Spanish.} *

[Event "Knights"]
[Result "*"]

1. Nf3 Nc6 2. e4 e5 3. Bb5 a6 4. Ba4 *

[Event "Knights"]
[Result "*"]

1. Nf3 Nc6 2. e4 e5 3. Bb5 Nf6 4. O-O *
''';

const najdorf = '''
// Color: Black

[Event "Najdorf"]
[Result "*"]

1. e4 c5 2. Nf3 d6 *
''';

/// The position after [moves], in UCI, from the start.
Fen after(List<String> moves) =>
    moves.fold(Fen.initial, (fen, uci) => moveNode(fen, parseUci(uci)!)!.fen);

void main() {
  late SessionFixture fixture;
  late ScriptedFiles files;
  late RepertoireShelf shelf;
  late Books books;
  late BookMoves moves;

  Future<void> read({Set<String> book = const {'e4', 'Black'}}) async {
    books = booksWith(book);
    moves = BookMoves(session: fixture.session, shelf: shelf, books: books)
      ..watch();
    addTearDown(moves.dispose);
    await pumpEventQueue();
  }

  setUp(() async {
    fixture = await openSession(italian, name: 'Italian', repertoire: 'e4');
    addTearDown(fixture.dispose);
    void put(String repertoire, String name, String text) =>
        fixture.store.documents[chapterRef(repertoire, name)] = Opened(
          text,
          scriptedRevision(text),
        );
    put('e4', 'Knights', knights);
    put('Black', 'Najdorf', najdorf);
    files = ScriptedFiles(
      listing: Repertoires([
        folder('e4', ['Italian', 'Knights']),
        folder('Black', ['Najdorf']),
      ]),
    );
    shelf = RepertoireShelf(files: files, documents: fixture.store);
    addTearDown(shelf.dispose);
  });

  final fourKnights = after(['e2e4', 'e7e5', 'g1f3', 'b8c6']);

  test('the book plays what any of its chapters does at the position, by any '
      'order of moves, most lines first', () async {
    await read();
    final here = moves.at(fourKnights, Side.white, repertoire: 'e4');
    expect([for (final move in here.moves) move.san], ['Bb5', 'Bc4']);
    final spanish = here.leadingTo(
      after(['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1b5']),
    )!;
    expect(spanish.chapters, [(name: 'Knights', note: 'The Spanish.')]);
    // To a reader elsewhere the chapter says which repertoire it is in.
    expect(
      moves.at(fourKnights, Side.white).moves.first.chapters.single.name,
      'e4 · Knights',
    );
    expect(
      here.leadingTo(after(['e2e4', 'e7e5', 'g1f3', 'b8c6', 'd2d4'])),
      isNull,
    );
  });

  test('it is the book of the side asked for', () async {
    await read();
    final afterE4 = after(['e2e4']);
    expect(moves.at(afterE4, Side.black).moves.single.san, 'c5');
    expect(moves.at(afterE4, Side.white).moves.single.san, 'e5');
  });

  test('a reply of theirs that comes to a position the book answers is in '
      'it; a move of ours that only gets there is not', () async {
    await read(book: {'e4'});
    // The Knights chapter answers 1.Nf3 Nc6; nothing here plays 1.Nf3 e5.
    final afterNf3 = after(['g1f3']);
    expect(
      [for (final move in moves.at(afterNf3, Side.white).moves) move.san],
      ['Nc6'],
    );
    final flank = after(['g1f3', 'e7e5']);
    // 1.Nf3 e5 2.e4 is the Italian's position after 2.Nf3, but no chapter
    // says to play it from here.
    expect(
      moves.at(flank, Side.white).leadingTo(after(['g1f3', 'e7e5', 'e2e4'])),
      isNull,
    );
    // 1.e4 Nc6 2.Nf3 is where 1.Nf3 Nc6 2.e4 comes to, and theirs to play:
    // 2...e5 is the Knights chapter's 2...e5.
    final transposed = after(['e2e4', 'b8c6', 'g1f3']);
    expect(
      moves
          .at(transposed, Side.white, repertoire: 'e4')
          .leadingTo(after(['e2e4', 'b8c6', 'g1f3', 'e7e5']))
          ?.chapters
          .map((chapter) => chapter.name),
      ['Knights'],
    );
    // 1.Nf3 Nf6 is in no chapter, and answered in none.
    expect(
      moves.at(afterNf3, Side.white).leadingTo(after(['g1f3', 'g8f6'])),
      isNull,
    );
  });

  test('a reply no chapter writes from here is marked when the position '
      'after it is answered', () async {
    // 1.e4 Nc6 is not written; 1.Nf3 Nc6 2.e4 is, with Black to move after.
    const french = '''
// Color: White

[Event "French"]
[Result "*"]

1. d4 e6 2. e4 d5 3. Nc3 *
''';
    fixture.store.documents[chapterRef('e4', 'Knights')] = Opened(
      french,
      scriptedRevision(french),
    );
    await read(book: {'e4'});
    final afterE4E6 = after(['e2e4', 'e7e6', 'd2d4']);
    final here = moves.at(afterE4E6, Side.white);
    expect([for (final move in here.moves) move.san], ['d5']);
    // With the queen's pawn moved twice nothing is reached.
    final other = after(['e2e4', 'd7d5', 'd2d4']);
    final into = moves
        .at(other, Side.white, repertoire: 'e4')
        .leadingTo(after(['e2e4', 'd7d5', 'd2d4', 'e7e6']))!;
    expect(moves.at(other, Side.white).moves, isEmpty);
    expect(into.chapters.single.name, 'Knights');
  });

  test(
    'the chapter on the board counts as it stands, in the book or not',
    () async {
      await read(book: {'Black'});
      expect(moves.chapters(Side.white), isEmpty);
      expect(moves.at(Fen.initial, Side.white).moves.single.san, 'e4');
      fixture.session.playMove('d2d4');
      expect(
        [for (final move in moves.at(Fen.initial, Side.white).moves) move.san],
        ['e4', 'd4'],
      );
    },
  );

  test('a chapter is its own side\'s whichever way the board is turned; a '
      'game is the board\'s', () async {
    await read();
    fixture.session.flip();
    expect(fixture.session.orientation, Side.black);
    expect(moves.side, Side.white);
    final walked = moves.walked();
    expect(walked.answersInOpen(Fen.initial.position), isTrue);
    expect([for (final (ref, _) in walked.others) ref.name], ['Knights']);
    await fixture.session.open(fixture.ref, game: 0);
    fixture.session.flip();
    expect(moves.side, fixture.session.orientation);
  });

  test('the chapter\'s own saves read nothing until another is open', () async {
    await read();
    final opened = fixture.store.opens;
    shelf.forget(fixture.ref.path);
    await pumpEventQueue();
    expect(fixture.store.opens, opened);
    shelf.forget(chapterRef('e4', 'Knights').path);
    await pumpEventQueue();
    expect(shelf.stale, isFalse);
    expect(
      fixture.store.opens,
      opened + 2,
      reason: 'the two that changed, not the third',
    );
  });

  test('a pass, written to show a threat, is no move of the book', () async {
    const threat =
        '// Color: White\n\n[Event "x"]\n\n1. e4 e5 2. -- d5 *\n\n'
        '[Event "y"]\n\n1. e4 e5 2. Nf3 *\n';
    fixture.store.documents[chapterRef('e4', 'Knights')] = Opened(
      threat,
      scriptedRevision(threat),
    );
    await read(book: {'e4'});
    final here = moves.at(after(['e2e4', 'e7e5']), Side.white);
    expect([for (final move in here.moves) move.san], ['Nf3']);
  });

  test('a game of a file and a draft beside it are not in the book', () async {
    files.listing = Repertoires([
      RepertoireFolder(
        name: 'e4',
        path: '/repertoires/e4',
        modified: DateTime(2026),
        chapters: [
          const ChapterRef(
            repertoire: 'e4',
            name: 'Knights',
            path: '/repertoires/e4/Knights.pgn',
            heading: ChapterHeading(draft: true),
          ),
        ],
      ),
    ]);
    await fixture.session.open(fixture.ref, game: 0);
    await read();
    expect(moves.at(Fen.initial, Side.white).moves, isEmpty);
  });

  test('nothing is read until a table shows marks, and a change is read '
      'while the last marks stay', () async {
    books = booksWith({'e4'});
    moves = BookMoves(session: fixture.session, shelf: shelf, books: books);
    addTearDown(moves.dispose);
    await pumpEventQueue();
    expect(files.listings, 0);
    moves.watch();
    await pumpEventQueue();
    expect(moves.at(fourKnights, Side.white).moves, hasLength(2));

    fixture.store.documents[chapterRef('e4', 'Knights')] = Opened(
      najdorf,
      scriptedRevision(najdorf),
    );
    shelf.forget();
    expect(moves.at(fourKnights, Side.white).moves, hasLength(2));
    await pumpEventQueue();
    expect(moves.at(fourKnights, Side.white).moves.single.san, 'Bc4');

    moves.unwatch();
    final read = files.listings;
    shelf.forget();
    await pumpEventQueue();
    expect(files.listings, read);
  });

  test('the moves beside a table are the ones it has no row for', () async {
    await read();
    final here = moves.at(fourKnights, Side.white);
    final beside = here.beside([
      after(['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1b5']),
    ]);
    expect([for (final move in beside) move.san], ['Bc4']);
    expect(BookHere.nothing.beside([Fen.initial]), isEmpty);
  });

  test('the mark says which chapters play the move and their words, without '
      'the machine\'s', () async {
    await read();
    final reply = moves.at(after(['e2e4', 'e7e5']), Side.white).moves.single;
    expect(BookMark(reply).tip, 'In e4 · Italian: Develops.');

    BookMove played(List<(String, String)> chapters) => BookMove(
      uci: 'e2e4',
      san: 'e4',
      after: after(['e2e4']),
      chapters: [for (final (name, note) in chapters) (name: name, note: note)],
    );
    expect(
      BookMark(played([for (var i = 1; i < 6; i++) ('Ch $i', '')])).tip,
      'In Ch 1\nIn Ch 2\nIn Ch 3\nIn 2 more chapters',
    );
    final long = BookMark(played([('Long', 'word ' * 100)])).tip;
    expect(long, endsWith('word…'));
    expect(long.length, lessThan(140));
  });
}
