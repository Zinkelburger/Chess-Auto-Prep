import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'app_icons.dart';
import 'app_keys.dart';
import 'app_menu.dart';
import 'cut_name.dart';
import 'listening_state.dart';
import 'menu_entry.dart';
import 'tab_fit.dart';
import 'text_scale.dart';
import 'theme.dart';
import 'tool_button.dart';

/// One thing a pane can show, by an identity that never changes — an enum
/// value, so the pane's body can switch over every tab — what the tab is
/// called and whether it can be put away.
///
/// A pinned tab is the pane's first thing, always open and first in the
/// row. The others open, close and change places like a browser's tabs.
@immutable
final class PaneTab<K extends Object> {
  const PaneTab(
    this.id,
    this.title, {
    this.pinned = false,
    this.closes = true,
    this.hint,
    this.start = 0,
    this.unsaved = false,
  });

  final K id;
  final String title;

  /// How much of the start of [title] other tabs may have too: where it is
  /// cut short, what comes after stays in sight.
  final int start;

  /// What the tab says on hover, when that is more than its [title].
  final String? hint;
  final bool pinned;

  /// Whether the user can close it; a [pinned] one never.
  final bool closes;

  /// Whether it holds changes its file does not have: a dot says so where
  /// its close button is.
  final bool unsaved;

  bool _reads(PaneTab<K> other) =>
      other.title == title &&
      other.hint == hint &&
      other.start == start &&
      other.pinned == pinned &&
      other.closes == closes &&
      other.unsaved == unsaved;

  @override
  bool operator ==(Object other) => other is PaneTab<K> && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Which of a pane's tabs are open, in what order, and which one is up:
/// a browser's tab bar over a fixed set of identities, the way the old
/// viewer's side panel worked. Pure state, so any pane with more than one
/// thing to show can own one, and the keys and a pane's `+` can drive
/// it without touching the strip that draws it.
///
/// Closing the tab that is up brings its left neighbour forward, as the
/// old viewer did; a pinned tab cannot be closed or moved, and nothing can
/// be moved in front of it.
class PaneTabs<K extends Object> extends ChangeNotifier {
  PaneTabs(List<PaneTab<K>> tabs, {Iterable<K> open = const [], K? selected})
    : this._(List.of(tabs), _opening(tabs, open), selected);

  PaneTabs._(this.tabs, this._open, K? selected)
    : _selected = selected != null && _open.contains(selected)
          ? selected
          : _open.first;

  /// The tabs open at the start: the pinned ones, then those asked for
  /// that the pane knows, and the first tab when that leaves none.
  static List<K> _opening<K extends Object>(
    List<PaneTab<K>> tabs,
    Iterable<K> asked,
  ) {
    assert(tabs.isNotEmpty, 'a pane with no tabs has nothing to show');
    final known = {for (final tab in tabs) tab.id};
    final open = [
      for (final tab in tabs)
        if (tab.pinned) tab.id,
    ];
    for (final id in asked) {
      if (known.contains(id) && !open.contains(id)) open.add(id);
    }
    if (open.isEmpty) open.add(tabs.first.id);
    return open;
  }

  /// Every tab the pane can show, in the order they are offered.
  final List<PaneTab<K>> tabs;

  final List<K> _open;
  K _selected;

  /// The open tabs, left to right.
  List<K> get open => List.unmodifiable(_open);

  /// The one that is up.
  K get selected => _selected;

  /// The one picked whose content is still being read, if any.
  K? _coming;
  set coming(K? id) {
    if (id == _coming) return;
    _coming = id;
    notifyListeners();
  }

  /// The one drawn as chosen: the one on its way as soon as it is picked, so
  /// a click is answered before a long file is read, else the one that is up.
  K get lit => switch (_coming) {
    final coming? when _open.contains(coming) => coming,
    _ => _selected,
  };

  PaneTab<K> tabOf(K id) => tabs.firstWhere((tab) => tab.id == id);

  bool isOpen(K id) => _open.contains(id);

  bool _known(K id) => tabs.any((tab) => tab.id == id);

  /// Restores one final state, retaining pinned tabs and ignoring stale IDs.
  void restore(Iterable<K> open, K? selected) {
    final next = _opening(tabs, open);
    _open
      ..clear()
      ..addAll(next);
    _selected = next.contains(selected) ? selected! : next.first;
    notifyListeners();
  }

  /// Brings [id] up, opening it at the right end first if it was closed.
  void show(K id) {
    if (!_known(id)) return;
    final wasOpen = _open.contains(id);
    if (!wasOpen) _open.add(id);
    if (wasOpen && _selected == id) return;
    _selected = id;
    notifyListeners();
  }

  /// Puts [id] away. When it was up, its left neighbour comes forward.
  void close(K id) {
    final position = _open.indexOf(id);
    if (position < 0 || tabOf(id).pinned || _open.length == 1) return;
    _open.removeAt(position);
    if (_selected == id) {
      _selected = _open[(position - 1).clamp(0, _open.length - 1)];
    }
    notifyListeners();
  }

  /// Adds a tab, or updates its title, and brings it forward.
  void add(PaneTab<K> tab) {
    put(tab);
    show(tab.id);
  }

  /// Adds [tab] at the right end, or gives the one there already its words.
  /// The one that is up stays up.
  void put(PaneTab<K> tab) {
    final at = tabs.indexWhere((known) => known.id == tab.id);
    final open = _open.contains(tab.id);
    if (at >= 0 && open && tabs[at]._reads(tab)) return;
    at < 0 ? tabs.add(tab) : tabs[at] = tab;
    if (!open) _open.add(tab.id);
    notifyListeners();
  }

  void remove(K id) {
    close(id);
    if (!isOpen(id)) tabs.removeWhere((tab) => tab.id == id);
  }

  /// The tab [id] is now [tab], where it stood and up if it was: the same
  /// thing under another identity. One that identity had already gives way.
  void replace(K id, PaneTab<K> tab) {
    if (!_known(id)) return;
    if (tab.id != id) {
      tabs.removeWhere((known) => known.id == tab.id);
      _open.remove(tab.id);
    }
    tabs[tabs.indexWhere((known) => known.id == id)] = tab;
    if (_open.indexOf(id) case final at when at >= 0) _open[at] = tab.id;
    if (_selected == id || !_open.contains(_selected)) _selected = tab.id;
    notifyListeners();
  }

  void closeCurrent() => close(_selected);

  /// The tab to the right of the current one, wrapping round.
  void next() => _step(1);

  /// The tab to the left of the current one, wrapping round.
  void previous() => _step(-1);

  void _step(int by) {
    if (_open.length < 2) return;
    final at = _open.indexOf(_selected);
    _selected = _open[(at + by) % _open.length];
    notifyListeners();
  }

  /// Puts [id] at the place [at] from the left, or as near it as there is.
  void place(K id, int at) {
    if (!_open.remove(id)) return;
    _open.insert(at.clamp(0, _open.length), id);
    notifyListeners();
  }

  /// Puts [id] in front of [before]. A pinned tab stays where it is, and
  /// nothing goes in front of it.
  void move(K id, {required K before}) {
    if (id == before || !_open.contains(id) || !_open.contains(before)) return;
    if (tabOf(id).pinned || tabOf(before).pinned) return;
    _open.remove(id);
    _open.insert(_open.indexOf(before), id);
    notifyListeners();
  }

  /// Puts [id] in the place of [onto], which moves over for it: to its right
  /// when [id] comes from there, else to its left. A pinned tab stays where
  /// it is, and nothing goes in front of it.
  void moveTo(K id, {required K onto}) {
    final from = _open.indexOf(id);
    final to = _open.indexOf(onto);
    if (from == to || from < 0 || to < 0) return;
    if (tabOf(id).pinned || tabOf(onto).pinned) return;
    _open
      ..removeAt(from)
      ..insert(to, id);
    notifyListeners();
  }
}

/// Source identity prevents equal tool IDs in different panes from being
/// mistaken for a reorder within the same strip.
class PaneTabDrag<K extends Object> {
  const PaneTabDrag(this.source, this.id);
  final PaneTabs<K> source;
  final K id;
}

/// The band a row of tabs stands on: its height, and the line under it that
/// runs its whole width and that only the chosen tab interrupts.
class TabBand extends StatelessWidget {
  const TabBand({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(color: Theme.of(context).colorScheme.outline),
      ),
    ),
    child: SizedBox(height: paneTabExtent(context), child: child),
  );
}

/// The row of tabs at the top of a pane or the window: what is shown under
/// it, and the other things that could be instead. One connected strip, as a
/// browser has it: a hairline between neighbours, a line under them all, and
/// the chosen tab outlined and open to the [page] below it. A middle click
/// closes a tab that can be closed, and a tab can be dragged to the place of
/// another.
///
/// Tabs too many for the row give way down to [leastWidth]; past that the
/// row scrolls, by the wheel or by the arrows that then stand at its ends,
/// and the tab that is picked is brought into sight.
///
/// The strip stays visible with one tab so navigation has a stable place.
class PaneTabStrip<K extends Object> extends StatefulWidget {
  const PaneTabStrip({
    super.key,
    required this.tabs,
    this.page,
    this.active = true,
    this.onSelect,
    this.onClose,
    this.onAdd,
    this.add,
    this.onContextMenu,
    this.onDragStarted,
    this.onDragEnd,
    this.onDrop,
    this.closeButtons = true,
    this.leastWidth,
    this.mostWidth = paneTabMaxWidth,
  });

  /// How narrow a tab may get before the row scrolls; null never cuts one
  /// short. This and [mostWidth] grow with the text.
  final double? leastWidth;

  /// How wide a tab may get; a longer title ends in an ellipsis.
  final double mostWidth;

  /// Whether each tab shows a close button. Without them a tab closes with
  /// the middle button or from the menu the owner puts on the right button,
  /// so a stray click on a tab never loses it.
  final bool closeButtons;

  final ValueChanged<K>? onSelect;
  final ValueChanged<K>? onClose;

  /// What stands right after the last tab: a `+` that does [onAdd], or the
  /// owner's own [add], or one that offers the tabs that are closed.
  final VoidCallback? onAdd;
  final Widget? add;
  final void Function(K, Offset)? onContextMenu;
  final ValueChanged<PaneTabDrag<K>>? onDragStarted;
  final VoidCallback? onDragEnd;
  final void Function(PaneTabDrag<K>, K)? onDrop;

  /// The colour of what is under the strip, which the chosen tab is part of;
  /// the window's when null.
  final Color? page;

  /// Whether the keys go to what is under this strip rather than to another
  /// pane: the chosen tab's words are quieter where they do not.
  final bool active;

  final PaneTabs<K> tabs;

  @override
  State<PaneTabStrip<K>> createState() => _PaneTabStripState<K>();
}

class _PaneTabStripState<K extends Object> extends State<PaneTabStrip<K>>
    with ListeningState<PaneTabStrip<K>> {
  final _scroll = ScrollController();

  /// The tab last brought into sight, and in how much room.
  (K, double)? _seen;

  @override
  Listenable listenableOf(PaneTabStrip<K> widget) => widget.tabs;

  @override
  void changed() => setState(() {});

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// How wide [tab] is with its whole title, at the weight it has when it is
  /// up, so that picking it moves nothing.
  double _natural(PaneTab<K> tab) {
    final text = TextPainter(
      text: TextSpan(
        text: tab.title,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    // A whole pixel over the words, or rounding would cut the last one.
    final words = text.width.ceilToDouble() + 1;
    text.dispose();
    return min(
      (widget.mostWidth * textScaleOf(context)).floorToDouble(),
      words + _Tab.around(ends: _closes(tab) || tab.unsaved),
    );
  }

  bool _closes(PaneTab<K> tab) =>
      widget.closeButtons &&
      tab.closes &&
      !tab.pinned &&
      (widget.tabs.open.length > 1 || widget.onClose != null);

  @override
  Widget build(BuildContext context) => TabBand(
    child: Row(
      children: [
        Flexible(
          child: LayoutBuilder(
            builder: (context, room) => _row(context, room.maxWidth),
          ),
        ),
        ?_add(),
      ],
    ),
  );

  Widget _row(BuildContext context, double room) {
    final tabs = widget.tabs;
    final open = tabs.open;
    final widths = fitTabs(
      [for (final id in open) _natural(tabs.tabOf(id))],
      room: room,
      least: switch (widget.leastWidth) {
        final least? => (least * textScaleOf(context)).floorToDouble(),
        null => null,
      },
    );
    final total = widths.fold(0.0, (sum, width) => sum + width);
    final scrolls = total > room;
    final view = scrolls ? max(0.0, room - 2 * tabArrowWidth) : total;
    final up = open.indexOf(tabs.lit);
    _keepInSight(
      view,
      widths.take(up).fold(0, (sum, width) => sum + width),
      widths[up],
    );
    final row = SingleChildScrollView(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      // The wheel and the trackpad come through the listener below: up and
      // down turn the row as well as sideways.
      physics: const NeverScrollableScrollPhysics(),
      child: Row(
        children: [
          for (final (at, id) in open.indexed)
            SizedBox(
              key: ValueKey(id),
              width: widths[at],
              height: paneTabExtent(context),
              child: _slot(id, line: at != up && at + 1 != up),
            ),
        ],
      ),
    );
    return Listener(
      onPointerSignal: (event) {
        if (event is! PointerScrollEvent || !scrolls) return;
        GestureBinding.instance.pointerSignalResolver.register(
          event,
          (_) => _scrollBy(_along(event.scrollDelta)),
        );
      },
      onPointerPanZoomUpdate: (event) => _scrollBy(-_along(event.panDelta)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (scrolls) _arrow(-1, view, total),
          SizedBox(
            key: const ValueKey('tabs in sight'),
            width: view,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(scrollbars: false),
              child: row,
            ),
          ),
          if (scrolls) _arrow(1, view, total),
        ],
      ),
    );
  }

  static double _along(Offset by) => by.dx.abs() > by.dy.abs() ? by.dx : by.dy;

  void _scrollBy(double by, {bool slide = false}) {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    final to = (position.pixels + by).clamp(0.0, position.maxScrollExtent);
    if (to == position.pixels) return;
    slide && !MediaQuery.disableAnimationsOf(context)
        ? unawaited(
            _scroll.animateTo(to, duration: tabSlide, curve: Curves.easeOut),
          )
        : _scroll.jumpTo(to);
  }

  /// Brings the tab that is up, [width] wide from [start] on, into the
  /// [view] once the row is laid out: when it has just been picked or the row
  /// has another width, and not again over a row the user has scrolled.
  void _keepInSight(double view, double start, double width) {
    final seen = (widget.tabs.lit, view);
    if (seen == _seen) return;
    _seen = seen;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final from = _scroll.offset;
      final end = start + width;
      if (start < from) {
        _scrollBy(start - from);
      } else if (end > from + view) {
        _scrollBy(end - view - from);
      }
    });
  }

  /// The way to the tabs out of sight at the left (-1) or right (1) end: off
  /// where there are none that way, and nearly a view further on a click, or
  /// as a dragged tab comes over it.
  Widget _arrow(int way, double view, double total) => ListenableBuilder(
    listenable: _scroll,
    builder: (context, _) {
      final at = _scroll.hasClients ? _scroll.offset : 0.0;
      final more = way < 0 ? at > 0 : at < total - view;
      void go() => _scrollBy(way * view * 0.8, slide: true);
      return DragTarget<PaneTabDrag<K>>(
        onWillAcceptWithDetails: (_) {
          go();
          return false;
        },
        builder: (context, _, _) => ToolButton(
          icon: way < 0 ? AppIcons.previous : AppIcons.next,
          tooltip: way < 0 ? 'Tabs to the left' : 'Tabs to the right',
          onPressed: more ? go : null,
          extent: Size(tabArrowWidth, paneTabExtent(context)),
        ),
      );
    },
  );

  Widget? _add() {
    if (widget.add case final add?) return add;
    final tabs = widget.tabs;
    final onAdd = widget.onAdd;
    if (onAdd != null) {
      return ToolButton(
        icon: AppIcons.add,
        tooltip: AppKey.newTab.tip('New analysis board'),
        size: IconSize.menu,
        onPressed: onAdd,
      );
    }
    final closed = [
      for (final tab in tabs.tabs)
        if (!tabs.isOpen(tab.id)) tab,
    ];
    if (closed.isEmpty) return null;
    return AppMenu(
      children: [
        for (final tab in closed) MenuEntry(tab.title, () => tabs.show(tab.id)),
      ],
      builder: (context, menu, _) => ToolButton(
        icon: AppIcons.add,
        tooltip: 'Open tab',
        size: IconSize.menu,
        onPressed: menu.isOpen ? menu.close : menu.open,
      ),
    );
  }

  Widget _slot(K id, {required bool line}) => _TabSlot<K>(
    tabs: widget.tabs,
    tab: widget.tabs.tabOf(id),
    line: line,
    page: widget.page,
    active: widget.active,
    onSelect: widget.onSelect,
    onClose: widget.onClose,
    closeButton: widget.closeButtons,
    onContextMenu: widget.onContextMenu,
    onDragStarted: widget.onDragStarted,
    onDragEnd: widget.onDragEnd,
    onDrop: widget.onDrop,
  );
}

/// One tab in the row, a drop target for another tab and the source of its
/// own drag. Dropping on it gives the dragged tab its place.
class _TabSlot<K extends Object> extends StatelessWidget {
  const _TabSlot({
    required this.tabs,
    required this.tab,
    required this.line,
    required this.page,
    required this.active,
    required this.closeButton,
    this.onSelect,
    this.onClose,
    this.onContextMenu,
    this.onDragStarted,
    this.onDragEnd,
    this.onDrop,
  });

  final void Function(K, Offset)? onContextMenu;
  final ValueChanged<PaneTabDrag<K>>? onDragStarted;
  final VoidCallback? onDragEnd;
  final void Function(PaneTabDrag<K>, K)? onDrop;
  final ValueChanged<K>? onSelect;
  final ValueChanged<K>? onClose;

  final PaneTabs<K> tabs;
  final PaneTab<K> tab;

  /// Whether a hairline ends it: the chosen tab has its own outline.
  final bool line;
  final Color? page;
  final bool active;
  final bool closeButton;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DragTarget<PaneTabDrag<K>>(
      onWillAcceptWithDetails: (details) =>
          !tab.pinned &&
          (identical(details.data.source, tabs)
              ? details.data.id != tab.id
              : onDrop != null),
      onAcceptWithDetails: (details) {
        if (identical(details.data.source, tabs)) {
          tabs.moveTo(details.data.id, onto: tab.id);
        } else {
          onDrop?.call(details.data, tab.id);
        }
      },
      builder: (context, candidates, _) => Draggable<PaneTabDrag<K>>(
        data: PaneTabDrag(tabs, tab.id),
        onDragStarted: () => onDragStarted?.call(PaneTabDrag(tabs, tab.id)),
        onDragEnd: (_) => onDragEnd?.call(),
        maxSimultaneousDrags: tab.pinned ? 0 : 1,
        feedback: Material(
          color: scheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(paneTabRadius),
            side: BorderSide(color: scheme.outline),
          ),
          child: Padding(
            padding: const EdgeInsets.all(Space.s),
            child: Text(tab.title),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.4, child: _tab()),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(border: _landing(candidates, scheme)),
          child: _tab(),
        ),
      ),
    );
  }

  /// The line on the side where the tab held over this one would land.
  Border? _landing(List<PaneTabDrag<K>?> held, ColorScheme scheme) {
    final drag = held.firstOrNull;
    if (drag == null) return null;
    final line = BorderSide(
      color: scheme.onSurfaceVariant,
      width: paneTabUnderline,
    );
    final after =
        identical(drag.source, tabs) &&
        tabs.open.indexOf(drag.id) < tabs.open.indexOf(tab.id);
    return after ? Border(right: line) : Border(left: line);
  }

  Widget _tab() => Builder(
    builder: (context) => Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (onContextMenu == null || !AppKey.focusMenu.accepts(event)) {
          return KeyEventResult.ignored;
        }
        final box = context.findRenderObject() as RenderBox;
        onContextMenu!(tab.id, box.localToGlobal(Offset(0, box.size.height)));
        return KeyEventResult.handled;
      },
      child: GestureDetector(
        // Else a screen reader finds a second, nameless button here.
        excludeFromSemantics: true,
        onSecondaryTapUp: onContextMenu == null
            ? null
            : (details) => onContextMenu!(tab.id, details.globalPosition),
        child: _Tab(
          tab: tab,
          line: line,
          page: page,
          active: active,
          closeButton: closeButton,
          selected: tabs.lit == tab.id,
          onPick: () => (onSelect ?? tabs.show)(tab.id),
          onClose:
              !tab.closes ||
                  tab.pinned ||
                  (tabs.open.length == 1 && onClose == null)
              ? null
              : () => (onClose ?? tabs.close)(tab.id),
        ),
      ),
    ),
  );
}

/// The face of one tab, for every row of them: the chosen one outlined at its
/// left, top and right, filled as the [page] under it and open to it, any
/// other ended by a hairline when it has a [line].
class TabFace extends StatelessWidget {
  const TabFace({
    super.key,
    required this.selected,
    required this.onTap,
    required this.child,
    this.line = false,
    this.page,
  });

  final bool selected;
  final bool line;

  /// The window's colour when null.
  final Color? page;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final side = BorderSide(color: scheme.outline);
    const corners = BorderRadius.vertical(top: Radius.circular(paneTabRadius));
    return Padding(
      // Down to the row's foot: the line there shows under any tab but the
      // chosen one, which is filled.
      padding: const EdgeInsets.only(top: paneTabInset),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: selected
              ? Border(left: side, top: side, right: side)
              : line
              ? Border(right: side)
              : null,
          borderRadius: selected ? corners : null,
        ),
        child: Material(
          color: selected ? page ?? scheme.surface : Colors.transparent,
          borderRadius: selected ? corners : null,
          child: InkWell(
            onTap: onTap,
            borderRadius: selected ? corners : null,
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            hoverColor: hoverTint,
            focusColor: hoverTint,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// A left-aligned title and close button, without a click splash. Unsaved
/// changes are a dot in the button's place, until the pointer or the
/// keyboard is on the tab.
class _Tab extends StatefulWidget {
  const _Tab({
    required this.tab,
    required this.line,
    required this.page,
    required this.active,
    required this.closeButton,
    required this.selected,
    required this.onPick,
    required this.onClose,
  });

  /// What of the tab's width is not its words; [ends] in a button or a dot.
  static double around({required bool ends}) =>
      Space.m + (ends ? paneTabCloseSize + Space.xs : Space.m);

  final PaneTab<Object> tab;
  final bool line;
  final Color? page;
  final bool active;
  final bool closeButton;
  final bool selected;
  final VoidCallback onPick;
  final VoidCallback? onClose;

  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> {
  static const _unsaved = 'Unsaved changes';

  bool _pointed = false;
  bool _focused = false;

  /// The press under way began on the close button.
  bool _onClose = false;

  /// The press under way has picked the tab, so its click does not again.
  bool _pressed = false;

  /// A tab comes up as the button goes down, as a browser's does; the click
  /// that follows is left for the keyboard and the screen reader.
  void _pointerDown(PointerDownEvent event) {
    final onClose = _onClose;
    _onClose = false;
    if (event.buttons == kMiddleMouseButton) return widget.onClose?.call();
    if (event.buttons != kPrimaryButton || onClose) return;
    _pressed = true;
    widget.onPick();
  }

  /// Once the click this ends has been heard.
  void _pointerGone(PointerEvent _) => scheduleMicrotask(() {
    _pressed = false;
  });

  void _click() {
    if (!_pressed) widget.onPick();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tab = widget.tab;
    final close = widget.closeButton ? widget.onClose : null;
    final dot = tab.unsaved && !(close != null && (_pointed || _focused));
    return Semantics(
      selected: widget.selected,
      child: MouseRegion(
        onEnter: (_) => setState(() => _pointed = true),
        onExit: (_) => setState(() => _pointed = false),
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          includeSemantics: false,
          onFocusChange: (within) => setState(() => _focused = within),
          child: Listener(
            onPointerDown: _pointerDown,
            onPointerUp: _pointerGone,
            onPointerCancel: _pointerGone,
            child: TabFace(
              selected: widget.selected,
              line: widget.line,
              page: widget.page,
              onTap: _click,
              child: Row(
                children: [
                  const SizedBox(width: Space.m),
                  Expanded(
                    child: _Title(
                      title: tab.title,
                      start: tab.start,
                      hint: tab.hint,
                      also: tab.unsaved ? _unsaved : null,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: widget.selected ? FontWeight.w600 : null,
                        color: widget.selected && widget.active
                            ? scheme.onSurface
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (close != null) ...[
                    Listener(
                      onPointerDown: (_) => _onClose = true,
                      child: _closeButton(close, dot: dot),
                    ),
                    const SizedBox(width: Space.xs),
                  ] else if (dot)
                    const SizedBox(
                      width: paneTabCloseSize + Space.xs,
                      child: _UnsavedDot(),
                    )
                  else
                    const SizedBox(width: Space.m),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _closeButton(VoidCallback close, {required bool dot}) => IconButton(
    tooltip: 'Close ${widget.tab.title}',
    onPressed: close,
    style: ButtonStyle(
      overlayColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? selectedTint
            : Colors.transparent,
      ),
      minimumSize: const WidgetStatePropertyAll(
        Size(paneTabCloseSize, paneTabCloseSize),
      ),
      padding: const WidgetStatePropertyAll(EdgeInsets.zero),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: dot
        ? const _UnsavedDot()
        : const Icon(AppIcons.close, size: IconSize.menu),
  );
}

class _UnsavedDot extends StatelessWidget {
  const _UnsavedDot();

  @override
  Widget build(BuildContext context) => Center(
    widthFactor: 1,
    heightFactor: 1,
    child: Container(
      width: unsavedDotSize,
      height: unsavedDotSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    ),
  );
}

/// The title as far as it goes, cut before what tells it from the others when
/// that would be cut off, with the [hint] on hover, or the whole title where
/// it is cut short, and under that what there is [also] to say.
class _Title extends StatelessWidget {
  const _Title({
    required this.title,
    required this.start,
    required this.hint,
    required this.also,
    required this.style,
  });

  final String title;
  final int start;
  final String? hint;
  final String? also;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final whole = TextPainter(
        text: TextSpan(text: title, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final fits = whole.width <= room.maxWidth;
      // About how many letters there is room for, and the ellipsis.
      final letters = title.length * room.maxWidth ~/ whole.width - 3;
      whole.dispose();
      final words = alikeName(
        title,
        fits ? 0 : start,
        fits: letters,
        style: style,
      );
      final more = [?hint ?? (fits ? null : title), ?also].join('\n');
      return more.isEmpty ? words : Tooltip(message: more, child: words);
    },
  );
}
