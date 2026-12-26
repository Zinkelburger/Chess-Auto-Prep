import 'dart:async';
import 'dart:math' show max;

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../chess/game_filter.dart';
import '../../chess/pgn/game_listing.dart' show GameDetail;
import '../../chess/pgn/game_order.dart';
import '../../chess/pgn/game_summary.dart';
import '../../chess/pgn/shown_names.dart';
import '../../storage/chapter_files.dart';
import '../../ui/app_action.dart';
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/column_top.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/listening_state.dart';
import '../../ui/menu_entry.dart';
import '../../ui/pane_header.dart';
import '../../ui/row_actions.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/explorer/file_filter.dart';
import 'games_summary.dart';
import 'pgn_viewer.dart';

/// Opens a PGN file in the workspace with its first game on the board.
typedef OpenPgnFile = void Function(ChapterRef file);

/// The PGN Viewer's column: the file that is open and its games, or the
/// files opened before when none is or the back arrow asked for them.
///
/// Opening a file is the host's, because it takes the workspace off the
/// document it has, and so is what the `⋯` does to the file. The filter's
/// rules are the Filter tab's; here is the button that opens it and, while
/// it narrows the list, how far. The panel itself keeps only what the user
/// typed into the search field, the folds and where the list is.
class PgnViewerPanel extends StatefulWidget {
  const PgnViewerPanel({
    super.key,
    required this.viewer,
    required this.filter,
    required this.onOpen,
    required this.onBrowse,
    this.onFilter,
    this.fileActions = _none,
    this.trailing,
  });

  static List<AppAction> _none(BuildContext context) => const [];

  final PgnViewer viewer;

  /// What the `⋯` beside the open file's name offers.
  final List<AppAction> Function(BuildContext context) fileActions;

  /// Shows the Filter tab.
  final VoidCallback? onFilter;

  /// Which of the file's games the list shows.
  final FileFilter filter;

  /// A file from the recent list.
  final OpenPgnFile onOpen;

  /// The desktop's file dialog, which the host runs so its key and its menu
  /// entry go through the same door.
  final VoidCallback onBrowse;

  /// What sits in the top right corner: the host's toggle for the pane.
  final Widget? trailing;

  @override
  State<PgnViewerPanel> createState() => _PgnViewerPanelState();
}

class _PgnViewerPanelState extends State<PgnViewerPanel>
    with ListeningState<PgnViewerPanel> {
  final _search = TextEditingController();

  /// The chapters folded or unfolded, and which way, for the file in
  /// [_foldsFor]: by hand, or open because the board went into one. A
  /// chapter neither touched is open only while the search is narrowing.
  final _folds = <String, bool>{};
  ChapterRef? _foldsFor;

  final _scroll = ScrollController();

  /// The game the list last showed, and in what order: another one is
  /// brought into view, its chapter unfolded.
  (ChapterRef?, int?, GameOrder)? _shownGame;
  bool _reveal = false;

  /// What the list was last asked for: the words searched and the filter's
  /// rules. Asked for something new it starts at the top of what was found;
  /// with either taken away the game on the board is brought back into view.
  (String, GameFilter?) _asked = ('', null);
  bool _toTop = false;

  /// The filter was still reading, with no rows to show meanwhile.
  bool _filtering = false;

  @override
  void initState() {
    super.initState();
    _viewer.choosing = false;
    changed();
    unawaited(widget.viewer.loadRecent());
  }

  @override
  void dispose() {
    stopListening();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  PgnViewer get _viewer => widget.viewer;

  @override
  Listenable listenableOf(PgnViewerPanel widget) => widget.viewer;

  @override
  void changed() {
    if (_search.text != _viewer.query) _search.text = _viewer.query;
    _followTheAsking();
    final file = _viewer.file;
    if (file != _foldsFor) {
      _folds.clear();
      _foldsFor = file;
    }
    final shown = (file, _viewer.current, _viewer.sort);
    if (shown == _shownGame) return;
    _shownGame = shown;
    _reveal = true;
    _toTop = false;
    for (final chapter in _viewer.chapters) {
      if (_holds(chapter, _viewer.current)) _folds[chapter.title] = true;
    }
  }

  void _followTheAsking() {
    final filter = widget.filter;
    final asked = (
      _viewer.query.trim(),
      filter.narrowing ? filter.applied : null,
    );
    final (words, rules) = asked;
    if (asked != _asked) {
      _toTop =
          words.isNotEmpty && words != _asked.$1 ||
          rules != null && rules != _asked.$2;
      _reveal = !_toTop;
      _asked = asked;
    } else if (_filtering && !filter.busy && !_toTop) {
      // The rows were away while it read, and come back at their start.
      _reveal = true;
    }
    _filtering = filter.busy;
  }

  static bool _holds(ViewerChapter chapter, int? game) =>
      chapter.games.any((row) => row.$1 == game);

  void _choose({required bool another}) => setState(() {
    _viewer.choosing = another;
    // The list comes back at the game on the board.
    _reveal = true;
  });

  void _open(String path) {
    if (path == _viewer.file?.path) return _choose(another: false);
    widget.onOpen(ChapterRef.at(path));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_viewer, widget.filter]),
    builder: (context, _) {
      final file = _viewer.file;
      final reading = file != null && !_viewer.choosing;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          reading ? _fileHeader(context, file) : _recentHeader(),
          if (_viewer.recentProblem case final problem?)
            ListMessage(problem, inset: Space.m),
          Expanded(child: reading ? _games(context) : _recent(file)),
        ],
      );
    },
  );

  /// The open file's name and, small under it, how many games are listed:
  /// one row, with the way to the other files before it and what is done to
  /// the whole file after it.
  Widget _fileHeader(BuildContext context, ChapterRef file) {
    final names = _shownNames();
    return SizedBox(
      height: rowExtent(context, _headerHeight),
      child: Padding(
        padding: const EdgeInsets.only(right: Space.xs),
        child: Row(
          children: [
            ToolButton(
              icon: AppIcons.back,
              tooltip: 'Back to recent files',
              onPressed: () => _choose(another: true),
            ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Tooltip(
                    message: p.basename(file.path),
                    child: DefaultTextStyle.merge(
                      style: Theme.of(context).textTheme.titleSmall,
                      child: _FileName(names[file.path]!, alone: true),
                    ),
                  ),
                  if (_viewer.games.length > 1)
                    GamesSummary(viewer: _viewer, filter: widget.filter),
                ],
              ),
            ),
            RowActions(
              tooltip: 'File actions',
              children: menuEntries(widget.fileActions(context)),
            ),
            ?widget.trailing,
          ],
        ),
      ),
    );
  }

  static const _headerHeight = twoLineRowHeight + Space.xs;

  /// What each file of the recent list and the open one are called here, and
  /// how much of it another of them starts with.
  Map<String, _ShownFile> _shownNames() {
    final names = _viewer.fileNames;
    final starts = sharedStarts([for (final name in names.values) name.whole]);
    return {
      for (final (at, MapEntry(key: path, value: name))
          in names.entries.indexed)
        path: (name: name, start: starts[at]),
    };
  }

  Widget _recentHeader() =>
      PaneHeader('Recent files', trailing: widget.trailing);

  Widget _recent(ChapterRef? open) {
    final recent = _viewer.recent;
    if (recent.isEmpty) {
      return ListMessage(
        'No PGN open.\nOpen a file to read its games.',
        inset: Space.m,
        action: FilledButton.icon(
          onPressed: widget.onBrowse,
          icon: const Icon(AppIcons.open, size: IconSize.action),
          label: Text(AppKey.openFile.action),
        ),
      );
    }
    final names = _shownNames();
    final whole = [for (final path in recent) names[path]!.name.whole];
    return ListView(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.m,
              Space.xs,
              Space.m,
              Space.s,
            ),
            child: Tooltip(
              message: AppKey.openFile.tip(AppKey.openFile.action),
              child: OutlinedButton.icon(
                onPressed: widget.onBrowse,
                icon: const Icon(AppIcons.open, size: IconSize.action),
                label: Text(AppKey.openFile.action),
              ),
            ),
          ),
        ),
        for (final (at, path) in recent.indexed)
          _RecentRow(
            file: names[path]!,
            path: path,
            folder: whole.where((name) => name == whole[at]).length > 1
                ? _viewer.folderShown(path)
                : null,
            open: path == open?.path,
            onOpen: () => _open(path),
          ),
      ],
    );
  }

  Widget _games(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      // One game has nothing to be found among.
      if (_viewer.games.length > 1)
        SearchLine(
          controller: _search,
          hint: 'Search games',
          onChanged: _viewer.search,
          actions: [
            if (widget.onFilter case final filter?)
              ColumnButton(
                key: const ValueKey('filter-games'),
                icon: AppIcons.filter,
                tooltip: 'Filter games',
                selected: widget.filter.narrowing,
                onPressed: filter,
              ),
          ],
        ),
      Expanded(child: _rows(context)),
    ],
  );

  /// The games that match the search, only the rows on screen built; under
  /// their chapters when the file has them.
  Widget _rows(BuildContext context) {
    final rows = _viewer.visible;
    final current = _viewer.current;
    if (rows.isEmpty) return _nothingShown();
    final chapters = _viewer.chapters;
    final items = _chapterItems(chapters, current);
    final extent = rowExtent(
      context,
      _viewer.detailed ? twoLineRowHeight : listRowHeight,
    );
    final count = chapters.isEmpty ? rows.length : items.length;
    _bringIntoView(
      chapters.isEmpty
          ? rows.indexWhere((row) => row.$1 == current)
          : max(
              items.indexWhere((item) => item.index == current),
              items.indexWhere((item) => item.holds),
            ),
      count: count,
      extent: extent,
    );
    return ListView.builder(
      controller: _scroll,
      itemCount: count,
      itemExtent: extent,
      itemBuilder: (context, at) {
        if (chapters.isNotEmpty) return _chapterRow(items[at], current);
        final (index, game) = rows[at];
        return _gameRow(index, game, current, indented: false);
      },
    );
  }

  /// The row of the game that has come up, or the first of what was just
  /// asked for, once the list with it is laid out.
  void _bringIntoView(int row, {required int count, required double extent}) {
    if (_toTop) {
      _toTop = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
    if (!_reveal || row < 0) return;
    _reveal = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) revealRow(_scroll, row, count: count, extent: extent);
    });
  }

  /// Why the list is empty, and the way back to every game when a filter
  /// emptied it.
  Widget _nothingShown() {
    if (widget.filter.busy) {
      return const ListMessage.loading('Filtering games…', inset: Space.m);
    }
    if (widget.filter.problem case final problem?) {
      return ListMessage(problem, inset: Space.m);
    }
    if (_viewer.games.isEmpty) {
      return const ListMessage('No games in this file.', inset: Space.m);
    }
    if (_viewer.query.trim().isNotEmpty) {
      return ListMessage('Nothing matches "${_viewer.query}".', inset: Space.m);
    }
    return const ListMessage('No games match the filter.', inset: Space.m);
  }

  Widget _gameRow(
    int index,
    GameSummary game,
    int? current, {
    required bool indented,
  }) => _GameRow(
    index: index,
    game: game,
    followed: _viewer.followedIn(index),
    open: index == current,
    indented: indented,
    detail: _viewer.detailOf(index),
    withEco: _viewer.withEco,
    concealed: index == current && _viewer.concealed,
    onOpen: () => _viewer.showGame(index),
  );

  /// A heading per chapter and, under an unfolded one, its games. A chapter
  /// of one game is that game's row, called by the chapter: a Lichess study
  /// is usually one game a chapter, and a heading over one row says it twice.
  List<_ChapterItem> _chapterItems(List<ViewerChapter> chapters, int? current) {
    final searching = _viewer.query.trim().isNotEmpty;
    final items = <_ChapterItem>[];
    for (final chapter in chapters) {
      final holds = _holds(chapter, current);
      // Search temporarily reveals matches without changing manual folds.
      final unfolded = searching || (_folds[chapter.title] ?? false);
      items.add((
        chapter: chapter,
        index: null,
        unfolded: unfolded,
        holds: holds,
      ));
      if (chapter.size == 1 || !unfolded) continue;
      for (final (index, _) in chapter.games) {
        items.add((
          chapter: chapter,
          index: index,
          unfolded: true,
          holds: false,
        ));
      }
    }
    return items;
  }

  Widget _chapterRow(_ChapterItem item, int? current) {
    final (:chapter, :index, :unfolded, :holds) = item;
    if (index != null) {
      return _gameRow(index, _viewer.games[index], current, indented: true);
    }
    final single = chapter.size == 1;
    return _ChapterRow(
      title: chapter.title,
      start: _viewer.startOf(chapter.title),
      count: single ? null : chapter.size,
      unfolded: single ? null : unfolded,
      holdsCurrent: holds,
      onTap: () => single
          ? _viewer.showGame(chapter.games.single.$1)
          : _fold(chapter.title, unfolded: !unfolded),
    );
  }

  /// A chapter folded or unfolded by hand, which it stays while the file is
  /// open.
  void _fold(String title, {required bool unfolded}) {
    if (!mounted) return;
    setState(() => _folds[title] = unfolded);
  }
}

/// Flattened row data; widgets and tap closures are made only in the viewport.
typedef _ChapterItem = ({
  ViewerChapter chapter,
  int? index,
  bool unfolded,
  bool holds,
});

/// [name] on one line, cut before what parts it from the names that start as
/// it does, when that is far enough along to be cut off.
Widget _alike(String name, int start) {
  if (start < _longStart) {
    return Text(name, maxLines: 1, overflow: TextOverflow.ellipsis);
  }
  var end = name.lastIndexOf(' ', start);
  // `2` alone says little: `Part 2`.
  if (end > 0 && name.length - end <= _shortEnd) {
    end = name.lastIndexOf(' ', end - 1);
  }
  return end <= 0
      ? Text(name, maxLines: 1, overflow: TextOverflow.ellipsis)
      : CutName(name.substring(0, end), name.substring(end));
}

const _shortEnd = 5;

/// A start shorter than this is told from the next by what fits.
const _longStart = 16;

/// A chapter of the open file, as Repertoires' outline shows one: its name,
/// bold while the game on the board is in it, and how many games it holds. A
/// chapter of several games folds; one of a single game opens it.
class _ChapterRow extends StatelessWidget {
  const _ChapterRow({
    required this.title,
    required this.start,
    required this.count,
    required this.unfolded,
    required this.holdsCurrent,
    required this.onTap,
  });

  final String title;

  /// How much of [title] another chapter's starts with.
  final int start;

  /// How many games it holds; null for a chapter of one game.
  final int? count;

  /// Whether its games are listed under it; null when it has none to fold.
  final bool? unfolded;

  final bool holdsCurrent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListRow(
      selected: count == null && holdsCurrent,
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(Space.xs, 0, Space.m, 0),
      child: Row(
        children: [
          SizedBox(
            width: IconSize.action + Space.xs,
            child: switch (unfolded) {
              null => null,
              final open => Icon(
                open ? AppIcons.expanded : AppIcons.collapsed,
                size: IconSize.action,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            },
          ),
          Expanded(
            child: Tooltip(
              message: title,
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  fontWeight: holdsCurrent ? FontWeight.w600 : null,
                ),
                child: _alike(title, start),
              ),
            ),
          ),
          if (count case final games?)
            Tooltip(
              message: games == 1 ? '1 game' : '$games games',
              child: RowFact('$games'),
            ),
        ],
      ),
    );
  }
}

/// One game of the open file: who played it and how it ended, or a course's
/// line by its title, and where it helps to tell the games apart a quiet
/// second line. In a followed player's collection the row is the colour they
/// had and who they played: their own name on every row says nothing. The
/// whole of the names, and what every row would repeat, are on hover.
class _GameRow extends StatelessWidget {
  const _GameRow({
    required this.index,
    required this.game,
    required this.open,
    required this.onOpen,
    this.followed,
    this.indented = false,
    this.detail,
    this.withEco = false,
    this.concealed = false,
  });

  final int index;
  final GameSummary game;

  /// The followed player's colour in this game and their opponent, when
  /// someone is followed and played it.
  final ({Side side, String opponent})? followed;

  /// This is the game on the board.
  final bool open;

  /// It is listed under its chapter's heading.
  final bool indented;

  /// The second line, or null in a list whose rows have one line.
  final GameDetail? detail;

  /// The second line ends in the opening's code.
  final bool withEco;

  /// The game is being guessed: how it ended and its opening are not said.
  final bool concealed;

  final VoidCallback onOpen;

  String get _whole => [
    game.fullTitle,
    [
      if (!indented && game.detail.isNotEmpty) game.detail,
      if (game.eco.isNotEmpty && !concealed) game.eco,
      'game ${index + 1}',
    ].join(' · '),
  ].join('\n');

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.labelSmall;
    final detail = this.detail;
    final eco = detail != null && withEco && game.eco.isNotEmpty;
    return ListRow(
      selected: open,
      onTap: onOpen,
      height: detail == null ? listRowHeight : twoLineRowHeight,
      padding: EdgeInsets.fromLTRB(
        indented ? Space.xs + IconSize.action + Space.xs : Space.m,
        0,
        Space.m,
        0,
      ),
      child: Row(
        children: [
          if (followed case (:final side, opponent: _)) ...[
            _SideMark(side),
            const SizedBox(width: Space.s),
          ],
          Expanded(
            child: Tooltip(
              message: _whole,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    followed?.opponent ?? game.shortTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (detail != null) _Detail(detail),
                ],
              ),
            ),
          ),
          if (!concealed && (game.result.isNotEmpty || eco))
            Padding(
              padding: const EdgeInsets.only(left: Space.s),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(game.result, style: small),
                  if (detail != null) Text(eco ? game.eco : '', style: small),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The second line of a game's row: `1985 · World Champi… (7)`, the round
/// after the event, which is cut before it.
class _Detail extends StatelessWidget {
  const _Detail(this.detail);

  final GameDetail detail;

  /// The longest round (`12.5`) that keeps its room; a file that writes more
  /// there has it cut with the rest.
  static const _longest = 5;

  @override
  Widget build(BuildContext context) {
    final (:place, :round) = detail;
    Text line(String words) => Text(
      words,
      style: Theme.of(context).textTheme.labelSmall,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (round.isEmpty) return line(place);
    if (place.isEmpty) return line('Round $round');
    if (round.length > _longest) return line('$place ($round)');
    return Row(
      children: [
        Flexible(child: line(place)),
        line(' ($round)'),
      ],
    );
  }
}

/// The colour the followed player had: a light disc for White, a dark one
/// ringed so it shows on the dark list for Black.
class _SideMark extends StatelessWidget {
  const _SideMark(this.side);

  final Side side;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: side == Side.white ? 'Had White' : 'Had Black',
      child: Container(
        width: sideMarkSize,
        height: sideMarkSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: side == Side.white ? scheme.onSurface : scheme.surface,
          border: Border.all(color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

/// A file's name as shown here, and how much of the whole of it another file
/// starts with.
typedef _ShownFile = ({FileTitle name, int start});

extension on FileTitle {
  String get whole => rest.isEmpty ? title : '$title - $rest';
}

/// What a file is called, and after it, muted, what its name says besides (an
/// author, the boards): in a row as far as there is room, and [alone] in the
/// heading only whole. Of files whose names start alike it is the end that
/// stays in sight.
class _FileName extends StatelessWidget {
  const _FileName(this.file, {this.alone = false});

  final _ShownFile file;
  final bool alone;

  @override
  Widget build(BuildContext context) {
    final (:name, :start) = file;
    // Two parts of one thing: what parts them is after its title.
    if (start > name.title.length) return _alike(name.whole, start);
    if (name.rest.isEmpty || start >= _longStart) {
      return _alike(name.title, start);
    }
    if (!alone) return _both(context);
    return LayoutBuilder(
      builder: (context, room) {
        final title = DefaultTextStyle.of(context).style;
        final rest = Theme.of(context).textTheme.labelSmall;
        final wide =
            wordsWidth(context, name.title, title) +
            wordsWidth(context, '  ${name.rest}', rest);
        return wide <= room.maxWidth
            ? _both(context)
            : _alike(name.title, start);
      },
    );
  }

  Widget _both(BuildContext context) {
    final name = file.name;
    return Text.rich(
      TextSpan(
        text: name.title,
        children: [
          TextSpan(
            text: '  ${name.rest}',
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// A file opened before, with the folder it is in after it where another of
/// the list has the same name; the whole path is on hover.
class _RecentRow extends StatelessWidget {
  const _RecentRow({
    required this.file,
    required this.path,
    required this.folder,
    required this.open,
    required this.onOpen,
  });

  final _ShownFile file;
  final String path;

  /// The folder as the viewer names it, from the user's home down; null when
  /// the name tells the file by itself.
  final String? folder;

  /// The file that is up.
  final bool open;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListRow(
    selected: open,
    onTap: onOpen,
    child: Tooltip(
      message: path,
      child: Row(
        children: [
          Flexible(child: _FileName(file)),
          if (folder case final folder?)
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(left: Space.s),
                child: Text(
                  folder,
                  style: Theme.of(context).textTheme.labelSmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
