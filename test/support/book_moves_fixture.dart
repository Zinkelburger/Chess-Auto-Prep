import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/book/book_moves.dart';
import 'package:chess_auto_prep/workspace/book/books.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_shelf.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';

import 'books_fixture.dart';
import 'scripted_files.dart';
import 'scripted_store.dart';
import 'session_fixture.dart';

/// The book moves over [session] as the app wires them: the chapters [files]
/// lists, read from [store], every one of them in use unless [books] says
/// otherwise.
final class BookOver {
  BookOver(
    DocumentSession session, {
    ScriptedFiles? files,
    ScriptedDocumentStore? store,
    Books? books,
  }) : _books = books ?? booksWith() {
    shelf = RepertoireShelf(
      files: files ?? ScriptedFiles(),
      documents: store ?? ScriptedDocumentStore(),
    );
    moves = BookMoves(session: session, shelf: shelf, books: _books);
  }

  final Books _books;
  late final RepertoireShelf shelf;
  late final BookMoves moves;

  void dispose() {
    moves.dispose();
    shelf.dispose();
    _books.dispose();
  }
}

/// What a book of [chapters], by name, plays, with nothing on the workspace's
/// board. They are all in the book in use, which is the `Mine` repertoire.
final class BookMovesFixture {
  BookMovesFixture([Map<String, String> chapters = const {}])
    : _store = ScriptedDocumentStore() {
    for (final MapEntry(key: name, value: text) in chapters.entries) {
      _store.documents[chapterRef('Mine', name)] = Opened(
        text,
        scriptedRevision(text),
      );
    }
    _shelf = RepertoireShelf(
      files: ScriptedFiles(
        listing: Repertoires([folder('Mine', chapters.keys.toList())]),
      ),
      documents: _store,
    );
    moves = BookMoves(session: _session, shelf: _shelf, books: _books);
  }

  final ScriptedDocumentStore _store;
  late final _saver = DocumentSaver(_store, delay: Duration.zero);
  late final _session = DocumentSession(_store, _saver);
  final Books _books = booksWith({'Mine'});
  late final RepertoireShelf _shelf;
  late final BookMoves moves;

  void dispose() {
    moves.dispose();
    _shelf.dispose();
    _books.dispose();
    _session.dispose();
    _saver.dispose();
  }
}
