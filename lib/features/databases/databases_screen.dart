import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../storage/master_corpus.dart';
import '../../ui/app_icons.dart';
import '../../ui/list_row.dart' show rowExtent;
import '../../ui/problem_line.dart';
import '../../ui/progress_line.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../../workspace/book/book_moves.dart';
import '../../workspace/explorer/opening_names.dart';
import 'database_library.dart';
import 'found_games.dart';
import 'found_moves.dart';
import 'position_board.dart';
import 'position_pane.dart';
import 'search_line.dart';
import 'shown_game.dart';
import 'twic_download_dialog.dart';

/// The Databases page: a board with the position searched for on the left;
/// on the right the player's box, what the master games played from the
/// position, and the games themselves, any of which can be stepped through
/// on the board. With no games to search it is the way to get some instead.
class DatabasesScreen extends StatelessWidget {
  const DatabasesScreen({
    super.key,
    required this.library,
    required this.board,
    required this.book,
    required this.openings,
    required this.onOpen,
  });
  final DatabaseLibrary library;
  final PositionBoard board;

  /// The player's own book, which marks its moves in the table.
  final BookMoves book;
  final OpeningNames openings;

  /// Asked to open a game in the PGN Viewer, where the board is in it.
  final ValueChanged<CorpusGame> onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([library, board]),
    builder: (context, _) => Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
      child: library.vacant
          ? _NoGames(library: library)
          : LayoutBuilder(builder: _columns),
    ),
  );

  /// The board as large as the page's height lets it be, up to the part of
  /// the width that leaves the games room.
  Widget _columns(BuildContext context, BoxConstraints room) {
    final side = math.min(
      room.maxHeight - navRowHeight,
      room.maxWidth * databaseBoardShare,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: math.max(side, 0),
          child: PositionPane(board: board, openings: openings),
        ),
        const SizedBox(width: Space.l),
        Expanded(
          child: _Search(
            library: library,
            board: board,
            book: book,
            onOpen: onOpen,
          ),
        ),
      ],
    );
  }
}

/// The search and what it found: who and what is searched for on one line
/// with what is being done to the database, the rules under it while they are
/// open, then the moves beside the games. Where the two do not fit side by
/// side the moves are over the games.
///
/// A game put on the board has its moves under the table, or in its place
/// where the table is over the games.
class _Search extends StatefulWidget {
  const _Search({
    required this.library,
    required this.board,
    required this.book,
    required this.onOpen,
  });

  final DatabaseLibrary library;
  final PositionBoard board;
  final BookMoves book;
  final ValueChanged<CorpusGame> onOpen;

  @override
  State<_Search> createState() => _SearchState();
}

class _SearchState extends State<_Search> {
  bool _rules = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final library = widget.library;
      final beside = room.maxWidth >= databasePanesWidth * textScaleOf(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _line(
            beside:
                room.maxWidth >=
                databasePlayerWidth +
                    databaseStatusWidth * textScaleOf(context),
          ),
          ProgressLine(active: _working(library)),
          if (_rules)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: room.maxHeight * databaseRulesShare,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: SearchRules(library: library),
              ),
            ),
          IndexPrompt(library: library),
          const SizedBox(height: Space.xs),
          Expanded(child: beside ? _beside() : _stacked()),
        ],
      );
    },
  );

  /// What is being done is beside the search where a few words fit there.
  Widget _line({required bool beside}) {
    final search = PlayerSearch(
      library: widget.library,
      open: _rules,
      onOpen: () => setState(() => _rules = !_rules),
    );
    final status = _Status(library: widget.library);
    // The names on the boxes stand half over them.
    return Padding(
      padding: const EdgeInsets.only(top: Space.xs),
      child: beside
          ? Row(
              children: [
                Expanded(flex: 3, child: search),
                const SizedBox(width: Space.m),
                Expanded(flex: 2, child: status),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [search, status],
            ),
    );
  }

  Widget _beside() => LayoutBuilder(
    builder: (context, room) => Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          // Never too narrow for each move's share of the games.
          width: math.max(
            room.maxWidth * databaseMovesShare,
            explorerShareBreak * textScaleOf(context),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _moves()),
              if (widget.board.game != null) ...[
                const Divider(height: Space.l),
                SizedBox(
                  height: room.maxHeight * databaseGameShare,
                  child: _game(),
                ),
              ],
            ],
          ),
        ),
        const VerticalDivider(width: Space.l),
        Expanded(child: _games()),
      ],
    ),
  );

  Widget _stacked() => LayoutBuilder(
    builder: (context, room) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: room.maxHeight * databaseStackedShare,
          child: widget.board.game == null ? _moves() : _game(),
        ),
        const Divider(height: 1),
        Expanded(child: _games()),
      ],
    ),
  );

  Widget _moves() => FoundMoves(
    library: widget.library,
    board: widget.board,
    book: widget.book,
  );

  Widget _game() => ShownGame(
    library: widget.library,
    board: widget.board,
    onOpen: widget.onOpen,
  );

  Widget _games() => FoundGames(library: widget.library, board: widget.board);
}

/// Whether anything is being read, added or indexed.
bool _working(DatabaseLibrary library) =>
    library.activity != DatabaseActivity.idle || library.indexing;

/// An empty database: what it is for and the way to fill it, with nothing
/// around it that would have nothing to show.
class _NoGames extends StatelessWidget {
  const _NoGames({required this.library});
  final DatabaseLibrary library;

  @override
  Widget build(BuildContext context) {
    const importLabel = Text('Import PGN…');
    const importIcon = Icon(AppIcons.open, size: IconSize.action);
    final import = library.canImport
        ? () => unawaited(library.importFile())
        : null;
    final offered = library.offersDownload;
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: emptyPageWidth * textScaleOf(context),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: Space.s),
            Text(
              offered
                  ? 'Download tournament games from The Week in Chess (TWIC), '
                        'or import a PGN file, to search them by player and '
                        'position.'
                  : 'Import a PGN file to search its games by player and '
                        'position.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: Space.m),
            Wrap(
              spacing: Space.s,
              runSpacing: Space.s,
              children: offered
                  ? [
                      FilledButton.icon(
                        icon: const Icon(
                          AppIcons.download,
                          size: IconSize.action,
                        ),
                        onPressed: library.canDownload
                            ? () =>
                                  unawaited(showTwicDownload(context, library))
                            : null,
                        label: const Text('Download TWIC…'),
                      ),
                      OutlinedButton.icon(
                        icon: importIcon,
                        onPressed: import,
                        label: importLabel,
                      ),
                    ]
                  : [
                      FilledButton.icon(
                        icon: importIcon,
                        onPressed: import,
                        label: importLabel,
                      ),
                    ],
            ),
            const SizedBox(height: Space.s),
            ProgressLine(active: _working(library)),
            _Status(library: library),
          ],
        ),
      ),
    );
  }
}

/// What went wrong with the database or is being done to it, else what the
/// last thing done came to; its room stays when there is nothing to say.
class _Status extends StatelessWidget {
  const _Status({required this.library});
  final DatabaseLibrary library;

  @override
  Widget build(BuildContext context) {
    if (library.problem case final problem?) return ProblemLine(problem);
    final said = switch (library) {
      DatabaseLibrary(activity: DatabaseActivity.importing) =>
        'Importing games…',
      DatabaseLibrary(indexing: true) =>
        'Indexing games · ${formatGames(library.size.unplaced)} left',
      DatabaseLibrary(slow: true) =>
        'This search is taking long. Change or clear the rules to stop it.',
      DatabaseLibrary(:final message) => message,
    };
    return SizedBox(
      height: rowExtent(context, problemLineHeight),
      child: said == null
          ? null
          : Align(
              alignment: Alignment.centerLeft,
              child: Tooltip(
                message: said,
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    said,
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
    );
  }
}
