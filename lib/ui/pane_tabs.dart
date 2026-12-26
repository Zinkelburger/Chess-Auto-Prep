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
import 'workspace_sizes.dart';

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

  bool _reads(PaneTab<K> other) =>
      other.title == title &&
      other.hint == hint &&
      other.start == start &&
      other.pinned == pinned &&
      other.closes == closes;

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

/// The row of tabs at the top of a pane: what the pane is showing, and the
/// other things it could show instead. Labels keep their natural width,
/// with a visible close button and a quiet fill for the selected tab.
/// A middle click closes a tab that can be closed, and a tab can be dragged
/// to the place of another. When the tabs are too many for the row, [fitTabs]
/// says which give way; the ones it leaves out are behind a button that says
/// how many there are and lists them.
///
/// The strip stays visible with one tab so navigation has a stable place.
class PaneTabStrip<K extends Object> extends StatefulWidget {
  const PaneTabStrip({
    super.key,
    required this.tabs,
    this.onSelect,
    this.onClose,
    this.onAdd,
    this.connected = false,
    this.showAdd = true,
    this.onContextMenu,
    this.onDragStarted,
    this.onDragEnd,
    this.onDrop,
    this.closeButtons = true,
    this.leastWidth,
    this.mostWidth = paneTabMaxWidth,
  });

  /// How narrow a tab may get before the row shows fewer of them; null never
  /// cuts one short. This and [mostWidth] grow with the text.
  final double? leastWidth;

  /// How wide a tab may get; a longer title ends in an ellipsis.
  final double mostWidth;

  /// Whether each tab shows a close button. Without them a tab closes with
  /// the middle button or from the menu the owner puts on the right button,
  /// so a stray click on a tab never loses it.
  final bool closeButtons;

  final ValueChanged<K>? onSelect;
  final ValueChanged<K>? onClose;
  final VoidCallback? onAdd;
  final bool showAdd;
  final void Function(K, Offset)? onContextMenu;
  final ValueChanged<PaneTabDrag<K>>? onDragStarted;
  final VoidCallback? onDragEnd;
  final void Function(PaneTabDrag<K>, K)? onDrop;

  /// Inner tools join the reading surface; document tabs retain their style.
  final bool connected;

  final PaneTabs<K> tabs;

  @override
  State<PaneTabStrip<K>> createState() => _PaneTabStripState<K>();
}

class _PaneTabStripState<K extends Object> extends State<PaneTabStrip<K>>
    with ListeningState<PaneTabStrip<K>> {
  /// The first tab in the row when they do not all fit.
  int _first = 0;

  @override
  Listenable listenableOf(PaneTabStrip<K> widget) => widget.tabs;

  @override
  void changed() => setState(() {});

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
      widget.mostWidth * textScaleOf(context),
      words + _Tab.around(connected: widget.connected, closes: _closes(tab)),
    );
  }

  bool _closes(PaneTab<K> tab) =>
      widget.closeButtons &&
      tab.closes &&
      !tab.pinned &&
      (widget.tabs.open.length > 1 || widget.onClose != null);

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs;
    final scale = textScaleOf(context);
    final shown = tabs.open;
    return SizedBox(
      height: paneTabExtent(context),
      child: Row(
        children: [
          Flexible(
            child: LayoutBuilder(
              builder: (context, room) {
                final fit = fitTabs(
                  [for (final id in shown) _natural(tabs.tabOf(id))],
                  selected: shown.indexOf(tabs.selected),
                  room: room.maxWidth,
                  more: moreTabsWidth * scale,
                  least: switch (widget.leastWidth) {
                    final least? => least * scale,
                    null => null,
                  },
                  from: _first,
                );
                _first = fit.first;
                final end = fit.first + fit.widths.length;
                final hidden = [
                  ...shown.sublist(0, fit.first),
                  ...shown.sublist(end),
                ];
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (i, id) in shown.sublist(fit.first, end).indexed)
                      SizedBox(
                        key: ValueKey(id),
                        width: fit.widths[i],
                        height: paneTabExtent(context),
                        child: _slot(id),
                      ),
                    if (hidden.isNotEmpty) _more(hidden, scale),
                  ],
                );
              },
            ),
          ),
          if (widget.showAdd &&
              (widget.onAdd != null ||
                  tabs.tabs.any((tab) => !tabs.isOpen(tab.id))))
            AppMenu(
              children: [
                for (final tab in tabs.tabs)
                  if (!tabs.isOpen(tab.id))
                    MenuEntry(tab.title, () => tabs.show(tab.id)),
              ],
              builder: (context, menu, _) => IconButton(
                tooltip: widget.onAdd == null
                    ? 'Open tab'
                    : 'New analysis board',
                onPressed:
                    widget.onAdd ?? (menu.isOpen ? menu.close : menu.open),
                icon: const Icon(AppIcons.add, size: IconSize.menu),
                visualDensity: VisualDensity.compact,
              ),
            ),
        ],
      ),
    );
  }

  Widget _slot(K id) => _TabSlot<K>(
    tabs: widget.tabs,
    tab: widget.tabs.tabOf(id),
    onSelect: widget.onSelect,
    onClose: widget.onClose,
    connected: widget.connected,
    closeButton: widget.closeButtons,
    onContextMenu: widget.onContextMenu,
    onDragStarted: widget.onDragStarted,
    onDragEnd: widget.onDragEnd,
    onDrop: widget.onDrop,
  );

  /// How many tabs the row has no room for, and the way to them.
  Widget _more(List<K> hidden, double scale) => AppMenu(
    children: [
      for (final id in hidden)
        MenuEntry(
          widget.tabs.tabOf(id).title,
          () => (widget.onSelect ?? widget.tabs.show)(id),
        ),
    ],
    builder: (context, menu, _) => Tooltip(
      message: hidden.length == 1 ? '1 more tab' : '${hidden.length} more tabs',
      child: InkWell(
        onTap: menu.isOpen ? menu.close : menu.open,
        borderRadius: BorderRadius.circular(paneTabRadius),
        child: SizedBox(
          width: moreTabsWidth * scale,
          height: paneTabExtent(context),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ExcludeSemantics(
                child: Text(
                  '${hidden.length}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              const Icon(AppIcons.showMore, size: IconSize.menu),
            ],
          ),
        ),
      ),
    ),
  );
}

/// One tab in the row, a drop target for another tab and the source of its
/// own drag. Dropping on it gives the dragged tab its place.
class _TabSlot<K extends Object> extends StatelessWidget {
  const _TabSlot({
    required this.tabs,
    required this.tab,
    required this.connected,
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
  final bool connected;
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
          borderRadius: BorderRadius.circular(paneTabRadius),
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
    final line = BorderSide(color: scheme.outline, width: paneTabUnderline);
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
          title: tab.title,
          start: tab.start,
          hint: tab.hint,
          connected: connected,
          closeButton: closeButton,
          selected: tabs.selected == tab.id,
          onTap: () => (onSelect ?? tabs.show)(tab.id),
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

/// A left-aligned label and close button, without a click splash.
class _Tab extends StatelessWidget {
  const _Tab({
    required this.title,
    required this.start,
    required this.hint,
    required this.connected,
    required this.closeButton,
    required this.selected,
    required this.onTap,
    required this.onClose,
  });

  /// What of the tab's width is not its words.
  static double around({required bool connected, required bool closes}) =>
      (connected ? Space.xs : 2 * paneTabInset) +
      Space.m +
      Space.xs +
      (closes ? paneTabCloseSize : Space.m);

  final String title;
  final int start;
  final String? hint;
  final bool connected;
  final bool closeButton;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onClose;

  void _pointerDown(PointerDownEvent event) {
    if (event.buttons == kMiddleMouseButton) onClose?.call();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = connected
        ? const BorderRadius.vertical(top: Radius.circular(paneTabRadius))
        : BorderRadius.circular(paneTabRadius);
    return Semantics(
      selected: selected,
      child: Listener(
        onPointerDown: onClose == null ? null : _pointerDown,
        child: Padding(
          padding: connected
              ? const EdgeInsets.only(top: paneTabInset, right: Space.xs)
              : const EdgeInsets.all(paneTabInset),
          child: Material(
            color: selected
                ? scheme.surfaceContainerHigh
                : scheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: shape,
              side: BorderSide(
                color: selected ? scheme.outline : Colors.transparent,
              ),
            ),
            child: InkWell(
              onTap: onTap,
              borderRadius: shape,
              splashFactory: NoSplash.splashFactory,
              highlightColor: Colors.transparent,
              hoverColor: hoverTint,
              focusColor: hoverTint,
              child: Padding(
                padding: const EdgeInsets.only(left: Space.m, right: Space.xs),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Expanded(
                      child: _Title(
                        title: title,
                        start: start,
                        hint: hint,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontWeight: selected ? FontWeight.w600 : null,
                          color: selected
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (onClose != null && closeButton)
                      IconButton(
                        tooltip: 'Close $title',
                        onPressed: onClose,
                        style: ButtonStyle(
                          overlayColor: WidgetStateProperty.resolveWith(
                            (states) => states.contains(WidgetState.focused)
                                ? selectedTint
                                : Colors.transparent,
                          ),
                          minimumSize: const WidgetStatePropertyAll(
                            Size(paneTabCloseSize, paneTabCloseSize),
                          ),
                          padding: const WidgetStatePropertyAll(
                            EdgeInsets.zero,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(AppIcons.close, size: IconSize.menu),
                      )
                    else
                      const SizedBox(width: Space.m),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The title as far as it goes, cut before what tells it from the others when
/// that would be cut off, with the [hint] on hover, or the whole title where
/// it is cut short.
class _Title extends StatelessWidget {
  const _Title({
    required this.title,
    required this.start,
    required this.hint,
    required this.style,
  });

  final String title;
  final int start;
  final String? hint;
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
      final more = hint ?? (fits ? null : title);
      return more == null ? words : Tooltip(message: more, child: words);
    },
  );
}
