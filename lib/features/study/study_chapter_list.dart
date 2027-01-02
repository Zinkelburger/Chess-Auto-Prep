import 'package:flutter/material.dart';

import '../../chess/pgn/study.dart';
import '../../ui/app_action.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/menu_entry.dart';
import '../../ui/side_mark.dart';
import '../../ui/theme.dart';

/// One chapter of the open study: its place in the file, its name, and the
/// operations that change it.
class ChapterRow extends StatelessWidget {
  const ChapterRow({
    super.key,
    required this.chapter,
    required this.open,
    required this.onOpen,
    required this.menu,
    this.dragHandle,
    this.ordinalWidth = Space.xl,
    this.withDetail = false,
    this.withYear = true,
  });

  final StudyChapter chapter;

  /// This is the chapter on the board.
  final bool open;

  final VoidCallback onOpen;
  final List<AppAction> menu;
  final Widget? dragHandle;

  /// The room of the number, the same on every row of the list.
  final double ordinalWidth;

  /// Whether the rows have a second line, for when and where a game was
  /// played: every row of a list with a game in it is as tall.
  final bool withDetail;

  /// Whether the day says its year: not for the year most games are of.
  final bool withYear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.labelSmall;
    final game = chapter.game;
    final place = chapterPlace(chapter);
    final whole = chapterDay(chapter.date);
    final day = withYear ? whole : whole.split(', ').first;
    return ListRow(
      selected: open,
      onTap: onOpen,
      menu: menuEntries(menu),
      menuTooltip: 'Chapter actions',
      height: withDetail ? twoLineRowHeight : listRowHeight,
      child: Row(
        children: [
          SizedBox(
            width: ordinalWidth,
            child: dragHandle ?? Text('${chapter.ordinal}', style: small),
          ),
          if (chapter.followed case (:final side, opponent: _)) ...[
            SideMark(side),
            const SizedBox(width: Space.s),
          ],
          Expanded(
            child: Tooltip(
              message: [
                chapter.shownName,
                [place, whole].where((part) => part.isNotEmpty).join(' · '),
              ].where((line) => line.isNotEmpty).join('\n'),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    chapter.followed?.opponent ??
                        (chapter.shownName == game?.fullTitle
                            ? game!.shortTitle
                            : chapter.shownName),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (game != null && place.isNotEmpty)
                    _Place(event: eventOf(chapter), round: game.round),
                ],
              ),
            ),
          ),
          if (game != null && (game.result.isNotEmpty || day.isNotEmpty))
            Padding(
              padding: const EdgeInsets.only(left: Space.s),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (game.result.isNotEmpty) Text(game.result, style: small),
                  if (day.isNotEmpty) Text(day, style: small),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Where a game was played; empty for a chapter that is no game, and where
/// the event is the chapter's name.
String eventOf(StudyChapter chapter) => switch (chapter.game) {
  final game? when game.event != chapter.name => game.event,
  _ => '',
};

/// The event with the round: `World Open (3)`.
String chapterPlace(StudyChapter chapter) {
  final event = eventOf(chapter);
  final round = chapter.game?.round ?? '';
  if (round.isEmpty) return event;
  return event.isEmpty ? 'Round $round' : '$event ($round)';
}

/// [chapterPlace] on a row: the event is cut before the round after it.
class _Place extends StatelessWidget {
  const _Place({required this.event, required this.round});

  final String event;
  final String round;

  /// The longest round (`12.5`) that keeps its room.
  static const _longest = 5;

  @override
  Widget build(BuildContext context) {
    Text line(String words) => Text(
      words,
      style: Theme.of(context).textTheme.labelSmall,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (round.isEmpty) return line(event);
    if (event.isEmpty) return line('Round $round');
    if (round.length > _longest) return line('$event ($round)');
    return Row(
      children: [
        Flexible(child: line(event)),
        line(' ($round)'),
      ],
    );
  }
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// A PGN date as a row has it: `Jul 3, 2026`, or as much as the file knows;
/// empty when it does not know the year.
String chapterDay(String date) {
  final parts = date.split('.');
  final year = int.tryParse(parts.first);
  if (year == null) return '';
  final month = int.tryParse(parts.elementAtOrNull(1) ?? '') ?? 0;
  final day = int.tryParse(parts.elementAtOrNull(2) ?? '') ?? 0;
  if (month < 1 || month > 12) return '$year';
  final name = _months[month - 1];
  return day < 1 ? '$name $year' : '$name $day, $year';
}

/// The year most games of [chapters] were played in; empty when none says.
String _usualYear(List<StudyChapter> chapters) {
  final games = <String, int>{};
  var usual = '';
  for (final chapter in chapters) {
    if (chapter.game == null || chapterDay(chapter.date).isEmpty) continue;
    final year = chapter.date.split('.').first;
    final count = games[year] = (games[year] ?? 0) + 1;
    if (count > (games[usual] ?? 0)) usual = year;
  }
  return usual;
}

/// Chapter search never hides the current study or changes its chapter numbers.
class StudyChapterList extends StatefulWidget {
  const StudyChapterList({
    super.key,
    required this.chapters,
    required this.active,
    required this.busy,
    required this.onOpen,
    required this.menuFor,
    required this.onReorder,
    this.onNew,
    this.openingOf,
  });
  final List<StudyChapter> chapters;
  final int? active;
  final bool busy;
  final ValueChanged<int> onOpen;

  /// What can be done to a chapter, on a right click.
  final List<AppAction> Function(StudyChapter) menuFor;
  final void Function(int from, int to) onReorder;

  /// Adds a chapter at the end.
  final VoidCallback? onNew;

  /// The name of a chapter's opening, which the search looks through too;
  /// asked only while something is searched for.
  final String Function(StudyChapter)? openingOf;
  @override
  State<StudyChapterList> createState() => _StudyChapterListState();
}

class _StudyChapterListState extends State<StudyChapterList> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  String _query = '';
  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(StudyChapterList old) {
    super.didUpdateWidget(old);
    if (widget.active != old.active) _reveal();
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// What was found shows from its start.
  void _toTop() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
  });

  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _query.isNotEmpty) return;
    // The rows grow with the system's text size, as the list lays them out.
    revealRow(
      _scroll,
      widget.active ?? 0,
      count: widget.chapters.length,
      extent: rowExtent(context, _rowHeight),
    );
  });

  /// Whether every word searched for is in what is known of [chapter], in
  /// any order: `carter world open`.
  bool _found(StudyChapter chapter, List<String> words) {
    if (words.isEmpty) return true;
    final day = chapterDay(chapter.date).toLowerCase();
    final known = '${chapter.searchText} $day';
    if (words.every(known.contains)) return true;
    final opening = widget.openingOf?.call(chapter).toLowerCase() ?? '';
    return opening.isNotEmpty && words.every('$known $opening'.contains);
  }

  double get _rowHeight => widget.chapters.any((c) => c.game != null)
      ? twoLineRowHeight
      : listRowHeight;

  @override
  Widget build(BuildContext context) {
    final words = _query.split(' ').where((word) => word.isNotEmpty).toList();
    final chapters = [
      for (final chapter in widget.chapters)
        if (_found(chapter, words)) chapter,
    ];
    final rowHeight = _rowHeight;
    final year = _usualYear(widget.chapters);
    final canDrag = _query.isEmpty && !widget.busy;
    final ordinals = ordinalWidth(context, widget.chapters.length);
    Widget row(int index) {
      final chapter = chapters[index];
      return ChapterRow(
        key: ValueKey(chapter.index),
        chapter: chapter,
        open: widget.active == chapter.index,
        onOpen: () => widget.onOpen(chapter.index),
        menu: widget.menuFor(chapter),
        ordinalWidth: ordinals,
        withDetail: rowHeight == twoLineRowHeight,
        withYear: !chapter.date.startsWith('$year.'),
        dragHandle: canDrag
            ? ReorderableDragStartListener(
                index: index,
                child: Tooltip(
                  message: 'Drag to reorder',
                  child: Text(
                    '${chapter.ordinal}',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              )
            : null,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SearchLine(
          controller: _search,
          hint: 'Search chapters',
          onChanged: (value) {
            setState(() => _query = value.trim().toLowerCase());
            _query.isEmpty ? _reveal() : _toTop();
          },
          actions: [
            if (widget.onNew case final create?)
              ColumnButton(
                icon: AppIcons.add,
                tooltip: 'New chapter',
                onPressed: widget.busy ? null : create,
              ),
          ],
        ),
        Expanded(
          child: chapters.isEmpty
              ? ListMessage(
                  _query.isEmpty
                      ? 'No chapters yet.'
                      : 'Nothing matches "${_search.text.trim()}".',
                  inset: Space.m,
                )
              // Dragged by its number's handle, which is there only while
              // every chapter is listed.
              : ReorderableListView.builder(
                  scrollController: _scroll,
                  buildDefaultDragHandles: false,
                  itemCount: chapters.length,
                  itemExtent: rowExtent(context, rowHeight),
                  itemBuilder: (_, index) => row(index),
                  onReorderItem: (from, to) => widget.onReorder(from, to),
                ),
        ),
      ],
    );
  }
}
