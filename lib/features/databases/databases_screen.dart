import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../storage/master_corpus.dart';
import '../../ui/app_icons.dart';
import '../../ui/problem_line.dart';
import '../../ui/progress_line.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/book/book_moves.dart';
import '../../workspace/explorer/opening_names.dart';
import 'database_library.dart';
import 'found_games.dart';
import 'position_board.dart';
import 'position_pane.dart';
import 'search_panes.dart';
import 'storage_list.dart';
import 'twic_download_dialog.dart';

/// The Databases page: a board with the position searched for on the left;
/// on the right what the master games played from it, the rules that narrow
/// them, and the games themselves, any of which can be stepped through on
/// the board.
class DatabasesScreen extends StatelessWidget {
  const DatabasesScreen({
    super.key,
    required this.library,
    required this.board,
    required this.book,
    required this.openings,
    required this.onOpen,
    required this.onEditPosition,
    this.onTakeBoard,
  });
  final DatabaseLibrary library;
  final PositionBoard board;

  /// The player's own book, which marks its moves in the table.
  final BookMoves book;
  final OpeningNames openings;

  /// Asked to open a game in the PGN Viewer, where the board is in it.
  final ValueChanged<CorpusGame> onOpen;

  /// Asked for the board editor.
  final VoidCallback onEditPosition;

  /// Asked for the position on the workspace's board; null when it has none.
  final VoidCallback? onTakeBoard;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([library, board]),
    builder: (context, _) => Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Heading(library: library),
          ProgressLine(
            active:
                library.activity != DatabaseActivity.idle || library.indexing,
          ),
          const SizedBox(height: Space.s),
          Expanded(child: LayoutBuilder(builder: _columns)),
        ],
      ),
    ),
  );

  /// The board as large as the page's height lets it be, up to the part of
  /// the width that leaves the games room.
  Widget _columns(BuildContext context, BoxConstraints room) {
    final side = math.min(
      room.maxHeight - PositionPane.chrome(context),
      room.maxWidth * databaseBoardShare,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: math.max(side, 0),
          child: PositionPane(
            board: board,
            openings: openings,
            onEdit: onEditPosition,
            onTakeBoard: onTakeBoard,
          ),
        ),
        const SizedBox(width: Space.l),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: room.maxHeight * databaseSearchShare,
                child: SearchPanes(
                  library: library,
                  board: board,
                  book: book,
                  onOpen: onOpen,
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: FoundGames(library: library, board: board),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What the database holds, or what is being done to it or went wrong, and
/// the page's actions. The top bar already names the mode, so the page
/// carries no title of its own. In a narrow window the actions have a line
/// of their own.
class _Heading extends StatelessWidget {
  const _Heading({required this.library});
  final DatabaseLibrary library;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final actions = Wrap(
        spacing: Space.s,
        runSpacing: Space.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: _actions(context),
      );
      return room.maxWidth < databaseHeadingBreak
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [actions, _status(context)],
            )
          : Row(
              children: [
                Expanded(child: _status(context)),
                const SizedBox(width: Space.m),
                actions,
              ],
            );
    },
  );

  List<Widget> _actions(BuildContext context) {
    final download = library.activity == DatabaseActivity.importing
        ? null
        : () => unawaited(showTwicDownload(context, library));
    const icon = Icon(AppIcons.download, size: IconSize.action);
    const label = Text('Download TWIC…');
    return [
      if (library.offersDownload)
        Tooltip(
          message:
              'Download weekly issues of The Week in Chess into the '
              'master games',
          // The page's task while there is nothing to look at; after that
          // the games are.
          child: library.size.games == 0
              ? FilledButton.icon(icon: icon, onPressed: download, label: label)
              : OutlinedButton.icon(
                  icon: icon,
                  onPressed: download,
                  label: label,
                ),
        ),
      Tooltip(
        message: 'Add a PGN file’s games to the master games',
        child: OutlinedButton.icon(
          icon: const Icon(AppIcons.open, size: IconSize.action),
          onPressed:
              library.activity == DatabaseActivity.idle &&
                  !library.busy &&
                  library.path != null
              ? () => unawaited(library.importFile())
              : null,
          label: const Text('Import PGN…'),
        ),
      ),
      if (library.places != null) StorageButton(library: library),
      ToolButton(
        icon: AppIcons.refresh,
        tooltip: 'Refresh',
        onPressed: () {
          unawaited(library.refresh());
          unawaited(library.measure());
        },
      ),
    ];
  }

  Widget _status(BuildContext context) {
    if (library.problem case final problem?) return ProblemLine(problem);
    final said = switch (library) {
      DatabaseLibrary(activity: DatabaseActivity.importing) =>
        'Importing games…',
      DatabaseLibrary(indexing: true) =>
        'Indexing games · ${formatGames(library.size.unplaced)} left',
      DatabaseLibrary(slow: true) =>
        'This search is taking long. Change or clear the rules to stop it.',
      DatabaseLibrary(:final message?) => message,
      _ => _summary(library.size),
    };
    return SizedBox(
      height: problemLineHeight,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message: databaseAbout,
          child: Text(
            said,
            style: Theme.of(context).textTheme.bodySmall,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}

/// `Master games · 2.0 GB · Sep 2020 – Sep 2026 · TWIC issues 1340–1612 ·
/// 2 PGN files imported`, or what is missing. The list says how many games.
String _summary(CorpusSize size) {
  if (size.games == 0) return 'Master games · empty';
  return [
    'Master games',
    _bytes(size.bytes),
    ?_span(size),
    if (size.firstIssue > 0)
      size.firstIssue == size.lastIssue
          ? 'TWIC issue ${size.firstIssue}'
          : 'TWIC issues ${size.firstIssue}–${size.lastIssue}',
    if (size.imports > 0)
      size.imports == 1
          ? '1 PGN file imported'
          : '${size.imports} PGN files imported',
  ].join(' · ');
}

String _bytes(int bytes) => bytes >= 1 << 30
    ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB'
    : '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';

/// `Sep 2020 – Sep 2026` from PGN dates; null when neither is readable.
String? _span(CorpusSize size) {
  final first = _month(size.firstDate);
  final last = _month(size.lastDate);
  if (first == null && last == null) return null;
  if (first == null || last == null || first == last) return first ?? last;
  return '$first – $last';
}

String? _month(String pgnDate) {
  final parts = pgnDate.split('.');
  final year = int.tryParse(parts.first);
  if (year == null) return null;
  final month = parts.length > 1 ? int.tryParse(parts[1]) : null;
  if (month == null || month < 1 || month > 12) return '$year';
  return DateFormat.yMMM().format(DateTime(year, month));
}
