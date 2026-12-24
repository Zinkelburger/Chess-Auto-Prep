import 'package:chess_auto_prep/features/databases/database_library.dart';
import 'package:chess_auto_prep/features/databases/databases_screen.dart';
import 'package:chess_auto_prep/features/databases/position_board.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/book/book_moves.dart';
import 'package:chess_auto_prep/workspace/explorer/opening_names.dart';
import 'package:flutter/material.dart';

import 'book_moves_fixture.dart';

/// The Databases page on [library] with a board of its own, in the app's
/// theme, for a test that asks nothing of the mode around it.
class DatabasesPage extends StatefulWidget {
  const DatabasesPage(
    this.library, {
    super.key,
    this.board,
    this.book,
    this.onOpen,
  });

  final DatabaseLibrary library;

  /// The board, when the test keeps one; the test disposes it.
  final PositionBoard? board;

  /// The player's book; an empty one by default. The test disposes it.
  final BookMoves? book;
  final ValueChanged<CorpusGame>? onOpen;

  @override
  State<DatabasesPage> createState() => _DatabasesPageState();
}

class _DatabasesPageState extends State<DatabasesPage> {
  late final _board = widget.board ?? PositionBoard(widget.library);
  late final _book = widget.book == null ? BookMovesFixture() : null;
  final _openings = OpeningNames(() async => const []);

  @override
  void dispose() {
    if (widget.board == null) _board.dispose();
    _book?.dispose();
    _openings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: darkTheme(),
    home: Scaffold(
      body: DatabasesScreen(
        library: widget.library,
        board: _board,
        book: widget.book ?? _book!.moves,
        openings: _openings,
        onOpen: widget.onOpen ?? (_) {},
        onEditPosition: () {},
      ),
    ),
  );
}
