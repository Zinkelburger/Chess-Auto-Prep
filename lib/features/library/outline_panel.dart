import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../storage/chapter_files.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart';
import '../../ui/list_message.dart';
import '../../ui/menu_entry.dart';
import '../../ui/progress_line.dart';
import '../../ui/searched_scroll.dart';
import '../../ui/theme.dart';
import '../../workspace/document/document_session.dart';
import 'chapter_actions.dart';
import 'chapter_order_drag.dart';
import 'chapter_outline.dart';
import 'library.dart';
import 'library_actions.dart';
import 'library_messages.dart';
import 'line_actions.dart';
import 'outline_rows.dart';

/// The chapters of the open repertoire and, under the open one, its lines.
///
/// Clicking a chapter opens it; clicking a line puts the cursor on its last
/// move. Ctrl-click and Shift-click pick several lines, and picked lines go
/// together: dragged onto a chapter they become lines of it, dragged onto a
/// line they fold into it as variations, and a right click moves them to a
/// chapter by name. That is also how proposed lines are accepted. The line
/// a row's menu acts on is that line, never the cursor's.
class OutlinePanel extends StatefulWidget {
  const OutlinePanel({
    super.key,
    required this.outline,
    required this.library,
    required this.session,
    required this.onOpen,
    ValueChanged<ChapterRef>? onMade,
    this.fixed = false,
    this.asking = false,
    this.dueIn,
  }) : onMade = onMade ?? onOpen;

  final ChapterOutline outline;
  final Library library;
  final DocumentSession session;

  /// Opening a chapter is the host's, because it has to ask about a draft
  /// the file never took first.
  final ValueChanged<ChapterRef> onOpen;

  /// Opens a chapter just made, to be written in.
  final ValueChanged<ChapterRef> onMade;

  /// Whether the lines are only gone to, as while training: none is moved,
  /// renamed or deleted from here.
  final bool fixed;

  /// Whether a lesson is asking for the moves: the chapters are shown by
  /// name alone, for the lines would answer it.
  final bool asking;

  /// How many of a chapter's lines are due; null while that is not known.
  final int? Function(ChapterRef chapter)? dueIn;

  @override
  State<OutlinePanel> createState() => _OutlinePanelState();
}

class _OutlinePanelState extends State<OutlinePanel> {
  final _search = TextEditingController();
  final _scroll = SearchedScroll();

  /// The lines picked with Ctrl or Shift, by game. Empty means whatever row
  /// the pointer is on is the one that moves.
  var _selected = <int>{};

  /// Where a Shift-click extends from: the last line clicked plainly or
  /// with Ctrl.
  int? _anchor;

  /// The session's [DocumentSession.arrangement] when [_selected] and
  /// [_anchor] were picked. A game is a place in the file, so once another
  /// chapter is open, or a line is deleted, put back or moved, the picks
  /// would name other lines: they go. A move, a comment or the side changed
  /// leaves every game where it was, and they stay.
  int? _pickedIn;

  void _forgetStalePicks() {
    final arrangement = widget.session.arrangement;
    if (arrangement == _pickedIn) return;
    _pickedIn = arrangement;
    _selected = {};
    _anchor = null;
  }

  /// The chapter a click just opened, and where: its opening moves the rows,
  /// so the second click of a double one can land on another. That click
  /// types over the name of the chapter the first was on, and does nothing to
  /// the row it lands on ([_second]).
  ChapterRef? _clicked;
  Offset? _clickedAt;
  Timer? _clickedFor;
  Offset? _pointerAt;
  bool _second = false;

  /// The chapter whose name is typed over because of it.
  ChapterRef? _naming;

  void _pressed(PointerDownEvent event) {
    _pointerAt = event.position;
    _second = false;
    final chapter = _clicked;
    final at = _clickedAt;
    if (chapter == null || at == null) return;
    _clicked = null;
    if (event.buttons != kPrimaryButton ||
        (event.position - at).distance > kTouchSlop) {
      return;
    }
    _second = true;
    setState(() => _naming = chapter);
  }

  void _openChapter(ChapterRef chapter) {
    if (_second) return;
    if (!widget.fixed && !widget.asking) {
      _clicked = chapter;
      _clickedAt = _pointerAt;
      _clickedFor?.cancel();
      // As long as a row waits for a second click, from when what the first
      // did is on screen.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (!mounted) return;
          _clickedFor = Timer(kDoubleTapTimeout, () => _clicked = null);
        })
        ..ensureVisualUpdate();
    }
    widget.onOpen(chapter);
  }

  @override
  void dispose() {
    _clickedFor?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// A chapter made with the board on a position can start there: that is
  /// how a chapter for one opening is set up, and its root is what the
  /// outline then prints under its name.
  Future<void> _newChapter() async {
    final into = widget.outline.repertoire;
    if (into == null) return;
    await newChapter(context, widget.library, into, widget.onMade);
  }

  LineActions get _actions => LineActions(
    library: widget.library,
    outline: widget.outline,
    session: widget.session,
    onTaken: () {
      if (mounted) setState(() => _selected = {});
    },
  );

  /// A plain click goes to the line and drops the selection; Ctrl adds or
  /// removes the line; Shift takes every line between the anchor and it.
  void _pick(OutlineLine line) {
    if (!mounted || _second) return;
    if (widget.fixed) return widget.session.cursor.goTo(line.at);
    final keys = HardwareKeyboard.instance;
    final toggle = keys.isControlPressed || keys.isMetaPressed;
    setState(() {
      _forgetStalePicks();
      if (keys.isShiftPressed && _anchor != null) {
        _selected = _between(_anchor!, line.game);
      } else if (toggle) {
        if (!_selected.remove(line.game)) _selected.add(line.game);
        _anchor = line.game;
      } else {
        _selected = {};
        _anchor = line.game;
        widget.session.cursor.goTo(line.at);
      }
    });
  }

  /// The games of the rows from [a] to [b], in the order the list shows.
  Set<int> _between(int a, int b) {
    final games = [for (final line in widget.outline.lines) line.game];
    final from = games.indexOf(a);
    final to = games.indexOf(b);
    if (from < 0 || to < 0) return {b};
    final (low, high) = from < to ? (from, to) : (to, from);
    return games.sublist(low, high + 1).toSet();
  }

  /// What moves when [line] is dragged or its menu is used: the selection
  /// when the line is in it, else the line alone.
  LineDrag _dragOf(OutlineLine line) {
    _forgetStalePicks();
    final games = _selected.contains(line.game) ? {..._selected} : {line.game};
    return LineDrag(
      games,
      session: widget.session,
      label: games.length == 1 ? line.moves : '${games.length} lines',
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.outline, widget.library]),
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _searchLine(),
          if (widget.library.hasPendingLineMove)
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: widget.library.busy
                        ? null
                        : () async {
                            final result = await widget.library.retryLineMove();
                            if (!context.mounted) return;
                            await announce(
                              context,
                              Future.value(result),
                              thing: 'line',
                              name: 'Move',
                              failed: 'The line move still needs retrying.',
                            );
                          },
                    child: const Text('Retry save'),
                  ),
                ),
                TextButton(
                  onPressed: widget.library.busy
                      ? null
                      : () => unawaited(widget.library.discardLineMove()),
                  child: const Text('Discard'),
                ),
              ],
            ),
          Expanded(child: _body(context)),
        ],
      ),
    );
  }

  Widget _searchLine() {
    final outline = widget.outline;
    // The empty outline has its own button; one is enough.
    final empty =
        outline.repertoire == null ||
        outline.chapters.isEmpty && outline.query.trim().isEmpty;
    return SearchLine(
      controller: _search,
      hint: 'Find a chapter or line',
      onChanged: (words) {
        outline.search(words);
        _scroll.searched(words);
      },
      actions: [
        ColumnButton(
          key: const ValueKey('outline-at-position'),
          icon: AppIcons.filter,
          tooltip: outline.atPosition
              ? 'Show every line'
              : 'Show only lines through the board position',
          selected: outline.atPosition,
          onPressed: () => outline.showAtPosition(!outline.atPosition),
        ),
        if (!empty)
          ColumnButton(
            icon: AppIcons.add,
            tooltip: 'New chapter',
            onPressed: _newChapter,
          ),
      ],
    );
  }

  Widget _body(BuildContext context) {
    final outline = widget.outline;
    final chapters = outline.chapters;
    if (chapters.isEmpty) {
      if (outline.query.trim().isNotEmpty) {
        return ListMessage(
          'Nothing matches "${outline.query}".',
          inset: Space.m,
        );
      }
      return ListMessage(
        'No chapters yet.',
        inset: Space.m,
        action: outline.repertoire == null
            ? null
            : OutlinedButton.icon(
                onPressed: _newChapter,
                icon: const Icon(AppIcons.add, size: IconSize.action),
                label: const Text('New chapter'),
              ),
      );
    }
    // A book-sized chapter has thousands of lines, so each row is built when
    // it scrolls into view rather than all of them up front.
    final places = <Key, int>{};
    final rows = <WidgetBuilder>[
      if (outline.searching) (_) => const ProgressLine(),
      if (outline.searchProblem case final problem?)
        (_) => ListMessage(problem, inset: Space.m),
    ];
    for (final chapter in chapters) {
      places[ValueKey(chapter.ref)] = rows.length;
      rows.addAll(_chapterRows(outline, chapter));
    }
    return Listener(
      onPointerDown: _pressed,
      child: ListView.builder(
        controller: _scroll.controller,
        itemCount: rows.length,
        // A chapter's row goes along when the ones over it come or go, with
        // the name being typed in it.
        findChildIndexCallback: (key) => places[key],
        itemBuilder: (context, index) => rows[index](context),
      ),
    );
  }

  /// While training the file stays as it is, and while a lesson asks, what is
  /// in it stays unseen.
  List<Widget>? _chapterMenu(ChapterRef chapter) {
    if (widget.asking) return null;
    if (!widget.fixed) {
      return chapterActions(
        context,
        widget.library,
        chapter,
        folder: widget.outline.repertoire,
        onRestored: widget.onOpen,
        onMade: widget.onMade,
      );
    }
    final history = chapterHistory(
      context,
      widget.library,
      chapter,
      onRestored: widget.onOpen,
    );
    return history == null ? null : [history];
  }

  List<WidgetBuilder> _chapterRows(
    ChapterOutline outline,
    OutlineChapter chapter,
  ) {
    final stays = widget.fixed || widget.asking;
    Widget row(BuildContext _) => OrderedChapter(
      key: ValueKey(chapter.ref),
      library: widget.library,
      folder: stays ? null : outline.repertoire,
      chapter: chapter.ref,
      child: ChapterRow(
        chapter: chapter,
        asking: widget.asking,
        folded: widget.library.folded(chapter.ref),
        onFold: () => widget.library.fold(
          chapter.ref,
          folded: !widget.library.folded(chapter.ref),
        ),
        due: widget.dueIn?.call(chapter.ref) ?? 0,
        onOpen: _openChapter,
        naming: _naming == chapter.ref,
        onNamed: () {
          if (mounted) setState(() => _naming = null);
        },
        onRename: stays || widget.library.busy
            ? null
            : (name) => unawaited(
                nameChapter(context, widget.library, chapter.ref, name),
              ),
        menu: _chapterMenu(chapter.ref),
        // Lines are dragged out of the open chapter, so every other chapter
        // can take them and the open one cannot.
        onDrop: chapter.open || widget.fixed
            ? null
            : (drag) => _actions.move(context, drag, chapter.ref),
      ),
    );
    if (widget.asking) return [row];
    if (!chapter.open) {
      return [
        row,
        if (outline.query.trim().isNotEmpty)
          for (final line in outline.matchesIn(chapter.ref))
            (_) => LineRow(
              line: line,
              indent: _lineIndent(chapter),
              onTap: () => widget.onOpen(chapter.ref),
            ),
      ];
    }
    final lines = outline.lines;
    return [
      row,
      // A chapter that only holds others has no lines to miss.
      if (lines.isEmpty &&
          (chapter.holds == 0 ||
              outline.atPosition ||
              outline.query.trim().isNotEmpty))
        (_) => Padding(
          // As far in as the lines would be.
          padding: EdgeInsets.only(
            left: chapter.nested ? _lineIndent(chapter) - Space.m : 0,
          ),
          child: ListMessage(
            outline.query.trim().isNotEmpty
                ? 'Nothing matches "${outline.query}".'
                : outline.atPosition
                ? 'No line reaches this position.'
                : 'No lines yet.',
            inset: Space.m,
          ),
        ),
      for (final line in lines) (_) => _lineRow(line, chapter),
    ];
  }

  double _lineIndent(OutlineChapter chapter) => chapter.nested
      ? Space.xs + ChapterIndent.of(chapter.depth) + Space.m
      : Space.m + outlineIndent;

  /// The row follows whether it is [ChapterOutline.isCurrent] by itself,
  /// so the cursor going from one line to another redraws those two rows
  /// and not the list.
  Widget _lineRow(OutlineLine line, OutlineChapter open) =>
      ValueListenableBuilder(
        valueListenable: widget.outline.isCurrent(line.game),
        builder: (context, current, _) =>
            _lineRowAt(line, open, current: current),
      );

  Widget _lineRowAt(
    OutlineLine line,
    OutlineChapter open, {
    required bool current,
  }) {
    _forgetStalePicks();
    return LineRow(
      line: line,
      indent: _lineIndent(open),
      current: current,
      selected: _selected.contains(line.game),
      drag: widget.fixed ? null : _dragOf(line),
      onTap: () => _pick(line),
      onRename: widget.fixed
          ? null
          : (name) => _actions.name(context, line, name),
      onDrop: (drag) =>
          _actions.move(context, drag, open.ref, asSidelineOf: line.game),
      actions: widget.fixed
          ? null
          : [
              rowAction(
                'Move to chapter',
                // The lines picked, when this is one of them.
                () => _actions.moveTo(context, _dragOf(line)),
              ),
              rowAction(
                'Rename line',
                () => _actions.rename(context, line),
                icon: AppIcons.edit,
              ),
              rowAction(
                'Delete line',
                () => _actions.delete(line),
                icon: AppIcons.delete,
              ),
              rowAction('New chapter', _newChapter),
            ],
    );
  }
}
