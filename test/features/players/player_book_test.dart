// What the person open plays into the user's book, as the My book tab and
// the openings table ask it: for either colour, from the games the filters
// keep, worked out again when the games or the book change and not before;
// the lines to train; and the books that cannot be read.
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:chess_auto_prep/features/players/player_book.dart';
import 'package:chess_auto_prep/storage/book_file.dart';
import 'package:chess_auto_prep/storage/book_list.dart';
import 'package:chess_auto_prep/storage/book_snapshot.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/book/book_moves.dart';
import 'package:chess_auto_prep/workspace/book/books.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../../support/opponent_fixture.dart';
import '../../support/scripted_store.dart';
import '../../support/window_fixture.dart';

/// A books file that is there and cannot be read.
final class _Unreadable implements BookStore {
  @override
  Future<BookList> read() => throw const FormatException('not JSON');
  @override
  Future<BookSnapshot> snapshot() => throw const FormatException('not JSON');
  @override
  Future<BookSnapshot> write(BookList books) =>
      throw const FormatException('not JSON');
}

const _black = {'Main': '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 *'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WindowFixture w;
  late Player player;
  PlayerBook book() => w.parts.players.book;

  /// The repertoire KID, as Black, holds [text] from now on.
  void writeBook(String text) {
    final chapter = '// Color: Black\n\n[Event "1"]\n\n$text\n';
    w.store.documents[kidMain] = Opened(chapter, scriptedRevision(chapter));
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  setUp(() async {
    w = WindowFixture();
    final games =
        gamesOfAlex([
          (6, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6'),
          (4, '1. e4 e5 2. Nf3 Nc6 3. d4 exd4'),
        ]) +
        gamesOfAlex([(2, '1. e4 c5')], side: Side.black);
    const ref = DocumentRef('/collections/alex.pgn');
    w.store.documents[ref] = Opened(games, scriptedRevision(games));
    player = Player.create('Alex').edited({
      'pgn_files': [ref.path],
    });
    writeBook(_black['Main']!);
    await w.parts.books.load();
    await w.parts.players.directory.save(player);
    await w.library.refresh();
    await w.parts.players.analysis.select(player);
  });
  tearDown(() => w.dispose());

  test('nothing is read until something shows it', () async {
    await settle();
    expect(book().reading, isTrue);
    book().watch();
    await settle();
    expect(book().reading, isFalse);
    expect(book().has(Side.black), isTrue);
    expect(book().has(Side.white), isFalse);
  });

  test('the ways of their games into the book, kept until the games or the '
      'book change', () async {
    book().watch();
    await settle();
    final found = book().as(Side.white);
    expect(found.games, 10);
    expect([for (final line in found.lines) line.sans.last], ['Bb5', 'd4']);
    expect(found.gaps, 1);
    expect(book().as(Side.white), same(found));
    expect(book().as(Side.black).lines, isEmpty);

    w.parts.players.analysis.search('Bob 1');
    expect(book().as(Side.white).games, 4);
    w.parts.players.analysis.search('');

    writeBook(
      '${_black['Main']}\n\n[Event "2"]\n\n1. e4 e5 2. Nf3 Nc6 3. d4 exd4 *',
    );
    w.shelf.forget();
    await settle();
    expect(book().as(Side.white).gaps, 0);
  });

  test('a line is opened in the newest game that came to it', () async {
    book().watch();
    await settle();
    final scotch = book().as(Side.white).lines.last;
    final analysis = w.parts.players.analysis;
    final game = analysis.corpus!.games[scotch.game!];
    expect(game.source.text, contains('3. d4'));
  });

  test('picks the lines of the book to train, none where nothing of theirs '
      'goes into it', () async {
    expect(book().pick, isNull);
    book().watch();
    await settle();
    final lines = trainedLines({'Main': '[Event "1"]\n\n${_black['Main']}\n'});
    expect(book().pick!(lines), hasLength(1));
    expect(book().pick!(const <TrainingLine>[]), isEmpty);
    w.parts.players.analysis.setSide(Side.black);
    expect(book().pick, isNull);
  });

  test('a book whose one line their games follow to its end can be '
      'trained', () async {
    writeBook('1. e4 e5 2. Nf3 Nc6 3. Bb5 *');
    book().watch();
    await settle();
    final found = book().as(Side.white);
    expect(found.lines.map((line) => line.answered), everyElement(isFalse));
    final lines = trainedLines({
      'Main': '[Event "1"]\n\n1. e4 e5 2. Nf3 Nc6 3. Bb5 *\n',
    });
    expect(book().pick!(lines), lines);
  });

  test('only the lines of the colour they are met with are picked', () async {
    book().watch();
    await settle();
    final black = trainedLines({'Main': '[Event "1"]\n\n${_black['Main']}\n'});
    final white = trainedLines({
      'Spanish': '[Event "1"]\n\n1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 *\n',
    }, side: Side.white);
    expect(book().pick!([...white, ...black]), black);
  });

  test('a model game is not the book: it answers nothing, and its length is '
      'not how far the book goes', () async {
    writeBook(
      '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 *\n\n'
      '[Event "Model"]\n[Result "1-0"]\n\n'
      '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 1-0\n\n'
      '[Event "Model"]\n[ModelGameWhite "Ann"]\n\n'
      '1. e4 e5 2. Nf3 Nc6 3. d4 exd4 *',
    );
    // A chapter of nothing else has no colour written in it.
    const games = '[Event "Model"]\n[Result "0-1"]\n\n1. e4 c5 2. Nf3 0-1\n';
    w.store.documents[benkoMain] = Opened(games, scriptedRevision(games));
    book().watch();
    await settle();
    expect(book().has(Side.white), isFalse);
    final found = book().as(Side.white);
    expect(found.lines.first.sans.last, 'Bb5');
    expect(found.lines.first.bookPly, 6);
    expect(found.lines.last.sans.last, 'd4');
    expect(found.lines.last.answered, isFalse);
  });

  test('with the books unreadable, says why', () async {
    final books = Books(store: _Unreadable(), root: '/repertoires');
    addTearDown(books.dispose);
    final moves = BookMoves(session: w.session, shelf: w.shelf, books: books);
    addTearDown(moves.dispose);
    await books.load();
    final book = PlayerBook(w.parts.players.analysis, moves, w.shelf, books);
    addTearDown(book.dispose);
    expect(
      book.problem,
      'Your books could not be read, so the previous view is retained.',
    );
    expect(book.reading, isFalse);
  });
}
