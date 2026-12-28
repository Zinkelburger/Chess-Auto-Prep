import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../ui/app_action.dart';
import '../ui/pane_tabs.dart';
import '../ui/workspace_sizes.dart' show lessonOverToolShare, paneOverToolShare;
import 'explorer/explorer.dart';
import 'workspace_tabs.dart';

/// The share layouts were saved with while the divider had not been dragged.
const _undraggedBoardShare = 0.4;

enum PaneSplitDirection { right, below }

sealed class ActionPaneNode {
  const ActionPaneNode();
  Iterable<int> get indices;
}

final class ActionPaneLeaf extends ActionPaneNode {
  const ActionPaneLeaf(this.index);
  final int index;
  @override
  Iterable<int> get indices => [index];
}

final class ActionPaneSplit extends ActionPaneNode {
  const ActionPaneSplit(
    this.direction,
    this.first,
    this.second, {
    this.share = 0.5,
  });
  final PaneSplitDirection direction;
  final ActionPaneNode first;
  final ActionPaneNode second;

  /// How much of the split [first] has, from 0 to 1: half until the mode
  /// starts otherwise or the user drags the divider.
  final double share;
  @override
  Iterable<int> get indices => [...first.indices, ...second.indices];
}

/// Splits grow from the pane being used. Stable slots retain Explorer filters
/// when another pane is closed; the primary slot owns collection analysis.
///
/// One pane is what a mode starts as. Where [opensBeside] is set, a tab
/// picked from `+` while there is one with a single tab, or with a lesson,
/// goes under it in a pane of its own, so what was being read stays in view;
/// a pane that already has tabs, and one of several panes, takes it as
/// another tab. A pane can also be added empty, to be filled from its
/// `+` or by a tab dragged onto it. A pane whose last tab leaves is closed
/// and the others take its room.
final class ActionLayout extends ChangeNotifier {
  ActionLayout(
    PaneTabs<WorkspaceTab> first,
    this._explorer, {
    this.opensBeside = false,
    this.analysisInPanes = false,
  }) {
    _panes.add(first);
    first.addListener(notifyListeners);
  }

  final Explorer _explorer;

  /// Whether a tab picked while there is one pane opens under it in a pane
  /// of its own ([open]). A mode whose first pane cannot be read at half
  /// its height leaves this off, and a picked tab then joins that pane.
  final bool opensBeside;

  /// Trainer analysis uses the shared board and can be split and remembered.
  final bool analysisInPanes;
  final _panes = <PaneTabs<WorkspaceTab>>[];
  final _explorers = <int, Explorer>{};

  /// The panes added empty and not filled yet. Each still has the one tab
  /// its [PaneTabs] must have, which is not shown until something is opened
  /// there.
  final _empty = <int>{};
  ActionPaneNode _root = const ActionPaneLeaf(0);
  int _active = 0;

  bool _restoring = false;
  double? _boardFraction;

  /// The board's share of the room it has with the card, as the divider was
  /// dragged to; null until it is.
  double? get boardFraction => _boardFraction;

  void resizeBoard(double? share) {
    if (share != null && !share.isFinite) return;
    final next = share?.clamp(0.2, 0.8);
    if (next == _boardFraction) return;
    _boardFraction = next;
    notifyListeners();
  }

  /// Every change of the layout ends here: a pane that has gone takes its
  /// explorer with it, so it stops asking about the board, and a pane added
  /// later in its place starts with an explorer of its own.
  @override
  void notifyListeners() {
    if (_restoring) return;
    final shown = visible.toSet();
    for (final index in _explorers.keys.toList()) {
      if (!shown.contains(index)) _explorers.remove(index)!.dispose();
    }
    super.notifyListeners();
  }

  String snapshot() => jsonEncode({
    'tree': _writeNode(_root),
    if (_book != null) _tabbedKey: true,
    if (_hasAbout) _aboutKey: true,
    'active': _active,
    'board': _boardFraction,
    'book': _book?.value,
    'panes': {
      for (final i in visible)
        '$i': {
          'open': [
            for (final tab in openIn(i))
              if (analysisInPanes || tab != WorkspaceTab.analysis) tab.name,
          ],
          'selected': pane(i).selected.name,
          'empty': isEmpty(i),
        },
    },
  });

  bool get _hasAbout => pane(0).tabs.any((tab) => tab.id == WorkspaceTab.about);
  bool _gainsAbout(Map data) => _hasAbout && data[_aboutKey] != true;

  /// Invalid saved layouts leave the current arrangement intact.
  bool restore(String saved) {
    Map<String, Object?> data;
    ActionPaneNode tree;
    try {
      final raw = jsonDecode(saved);
      if (raw is! Map<String, Object?> || raw['panes'] is! Map) return false;
      data = raw;
      tree = _readNode(data['tree']);
      final leaves = tree.indices.toList();
      if (!leaves.contains(0) ||
          leaves.length > 4 ||
          leaves.toSet().length != leaves.length) {
        return false;
      }
      final panes = data['panes'] as Map;
      if (leaves.any((i) => panes['$i'] is! Map)) return false;
      if (_book != null && data[_tabbedKey] != true && _oldStart(tree, panes)) {
        tree = const ActionPaneLeaf(0);
        data['active'] = 0;
        data['panes'] = _tabbedStart;
      }
    } on Object {
      return false;
    }
    final panes = data['panes'] as Map;
    final fallback = pane(
      0,
    ).tabs.firstWhere((t) => t.id != WorkspaceTab.analysis).id;
    _restoring = true;
    try {
      _root = tree;
      _empty.clear();
      final bare = <int>{};
      for (final i in visible) {
        _ensure(i, fallback);
        final entry = panes['$i'] as Map;
        final names = entry['open'];
        final open = names is List ? names.whereType<String>() : <String>[];
        final known = {
          for (final t in pane(i).tabs) t.id.name: t.id,
          // The puzzle's game had a tab of its own while puzzles were a mode.
          if (pane(i).tabs.any((t) => t.id == WorkspaceTab.moves))
            'source': WorkspaceTab.moves,
        };
        final kept = [
          ...{
            for (final name in open)
              if (analysisInPanes || name != 'analysis') ?known[name],
            if (i == 0 && _gainsAbout(data)) WorkspaceTab.about,
          },
        ];
        pane(i).restore(
          kept,
          !analysisInPanes && entry['selected'] == 'analysis'
              ? null
              : known[entry['selected']],
        );
        if (pane(i).tabs.any((t) => t.pinned)) continue;
        if (entry['empty'] == true) {
          _empty.add(i);
        } else if (kept.isEmpty) {
          bare.add(i);
        }
      }
      _dropBare(bare);
      _active = data['active'] is int && visible.contains(data['active'])
          ? data['active'] as int
          : visible.first;
      final share = data['board'];
      _boardFraction =
          share is num && share.isFinite && share != _undraggedBoardShare
          ? share.toDouble().clamp(0.2, 0.8)
          : null;
      if (_book != null) _book!.value = data['book'] == true;
    } finally {
      _restoring = false;
    }
    notifyListeners();
    return true;
  }

  /// Closes the panes of a layout read back whose every tab is one the card
  /// no longer has; the main pane takes another's tabs instead.
  void _dropBare(Set<int> bare) {
    for (final i in bare) {
      if (i != 0) _root = _without(_root, i)!;
    }
    final heir = _heir;
    if (!bare.contains(0) || heir == null) return;
    pane(0).restore(openIn(heir), pane(heir).selected);
    _root = _without(_swapped(_root, 0, heir), heir)!;
  }

  void resizeActive(double change) {
    ActionPaneSplit? parent(ActionPaneNode node) {
      if (node is! ActionPaneSplit) return null;
      return parent(node.first) ??
          parent(node.second) ??
          (node.indices.contains(active) ? node : null);
    }

    final split = parent(_root);
    if (split != null) {
      resize(
        split,
        (split.share +
                (split.first.indices.contains(active) ? change : -change))
            .clamp(0.1, 0.9),
      );
    }
  }

  ActionPaneNode get root => _root;
  List<int> get visible => _root.indices.toList();
  int get count => visible.length;
  int get active => _active;
  PaneTabs<WorkspaceTab> get tabs => _panes[_active];
  PaneTabs<WorkspaceTab> pane(int index) => _panes[index];
  bool isOpen(WorkspaceTab tab) => visible.any((i) => openIn(i).contains(tab));

  /// Whether pane [index] was added empty and nothing was opened in it yet.
  bool isEmpty(int index) => _empty.contains(index);

  /// The tabs pane [index] shows, left to right: none while it is empty.
  List<WorkspaceTab> openIn(int index) =>
      isEmpty(index) ? const [] : pane(index).open;
  int? sourceOf(PaneTabs<WorkspaceTab> tabs) {
    final index = _panes.indexOf(tabs);
    return visible.contains(index) ? index : null;
  }

  Explorer explorer(int index) => index == 0
      ? _explorer
      : _explorers.putIfAbsent(index, _explorer.independent);

  void select(int index) {
    if (!visible.contains(index) || index == _active) return;
    _active = index;
    notifyListeners();
  }

  bool canPlace(WorkspaceTab tab, int index) =>
      visible.contains(index) && pane(index).tabs.any((t) => t.id == tab);

  bool canSplit(WorkspaceTab tab) =>
      count < 4 &&
      (analysisInPanes || tab != WorkspaceTab.analysis) &&
      !pane(0).tabOf(tab).pinned;

  void show(int index, WorkspaceTab tab) {
    if (!canPlace(tab, index)) return;
    select(index);
    pane(index).show(tab);
    if (_empty.remove(index)) {
      for (final other in pane(index).open.where((id) => id != tab).toList()) {
        pane(index).close(other);
      }
      notifyListeners();
    }
  }

  /// Brings [tab] up in the pane that has it open; else opens it as a tab
  /// picked in the pane in use is opened ([open]). A tab is never opened
  /// twice by a request.
  void reveal(WorkspaceTab tab) {
    for (final index in visible) {
      if (openIn(index).contains(tab)) return show(index, tab);
    }
    open(active, tab);
  }

  /// A tab picked from the `+` of pane [index]. Where [opensBeside] is set
  /// and there is one pane, with a single tab or a lesson, it goes under it
  /// in a pane of its own; a tab that cannot have one, and any tab where the
  /// panes or their tabs are several, joins the pane it was picked in.
  void open(int index, WorkspaceTab tab) {
    if (!canPlace(tab, index)) return;
    if (opensBeside &&
        count == 1 &&
        !pane(index).isOpen(tab) &&
        (pane(index).open.length == 1 ||
            pane(index).tabs.any((tab) => tab.pinned)) &&
        canSplit(tab)) {
      return split(
        index,
        tab,
        PaneSplitDirection.below,
        // The moves scroll; what else was alone, a lesson, has a button.
        share:
            tab != WorkspaceTab.moves &&
                pane(index).selected == WorkspaceTab.moves
            ? paneOverToolShare
            : lessonOverToolShare,
      );
    }
    show(index, tab);
  }

  /// An empty pane under pane [index], the one in use until it is filled.
  void addPane(int index) {
    if (!visible.contains(index) || count >= 4) return;
    final fresh = [0, 1, 2, 3].firstWhere((i) => !visible.contains(i));
    _ensure(
      fresh,
      pane(0).tabs
          .firstWhere(
            (tab) =>
                (analysisInPanes || tab.id != WorkspaceTab.analysis) &&
                !tab.pinned,
          )
          .id,
    );
    _empty.add(fresh);
    _root = _replace(
      _root,
      index,
      ActionPaneSplit(
        PaneSplitDirection.below,
        ActionPaneLeaf(index),
        ActionPaneLeaf(fresh),
      ),
    );
    _active = fresh;
    notifyListeners();
  }

  /// Whether another pane can be added: four is what the card has room for,
  /// and a mode whose tabs are all pinned has nothing to put in one.
  bool get canAddPane =>
      count < 4 &&
      pane(0).tabs.any(
        (tab) =>
            (analysisInPanes || tab.id != WorkspaceTab.analysis) && !tab.pinned,
      );

  void _ensure(int index, WorkspaceTab initial) {
    while (_panes.length <= index) {
      final catalog = pane(0).tabs
          .where(
            (tab) =>
                (analysisInPanes || tab.id != WorkspaceTab.analysis) &&
                !tab.pinned,
          )
          .toList();
      final tabs = PaneTabs(catalog, open: [initial], selected: initial);
      tabs.addListener(notifyListeners);
      _panes.add(tabs);
    }
  }

  ActionPaneNode _replace(
    ActionPaneNode node,
    int index,
    ActionPaneNode replacement,
  ) => switch (node) {
    ActionPaneLeaf() => node.index == index ? replacement : node,
    ActionPaneSplit() => ActionPaneSplit(
      node.direction,
      _replace(node.first, index, replacement),
      _replace(node.second, index, replacement),
      share: node.share,
    ),
  };

  /// A split moves this tab if there are others; splitting a lone tab shows
  /// another view of it, as in an editor's Split command.
  void split(
    int index,
    WorkspaceTab tab,
    PaneSplitDirection direction, {
    int? from,
    double share = 0.5,
  }) {
    if (!visible.contains(index) || !canSplit(tab)) return;
    final fresh = [0, 1, 2, 3].firstWhere((i) => !visible.contains(i));
    _ensure(fresh, tab);
    _empty.remove(fresh);
    pane(fresh).show(tab);
    for (final other in pane(fresh).open.where((id) => id != tab).toList()) {
      pane(fresh).close(other);
    }
    _root = _replace(
      _root,
      index,
      ActionPaneSplit(
        direction,
        ActionPaneLeaf(index),
        ActionPaneLeaf(fresh),
        share: share,
      ),
    );
    if (from == 0 && index != 0 && pane(0).open.length == 1) {
      // The main pane cannot lose its last tab: it goes where the tab was
      // dropped instead, and its old place closes, leaving no copy behind.
      _root = _swapped(_root, 0, fresh);
      _root = _without(_root, fresh)!;
      _active = 0;
      notifyListeners();
      return;
    }
    if (from != null && visible.contains(from)) {
      if (from == index) {
        pane(from).close(tab);
      } else {
        _removeMovedTab(from, tab);
      }
    }
    _active = fresh;
    notifyListeners();
  }

  void move(int from, int to, WorkspaceTab tab, {WorkspaceTab? before}) {
    if (from == to ||
        !visible.contains(from) ||
        !canPlace(tab, to) ||
        !openIn(from).contains(tab) ||
        pane(from).tabOf(tab).pinned) {
      return;
    }
    // The main pane cannot be closed, so when its last tab leaves for
    // another pane that pane's tabs come to it instead: one pane fewer
    // either way, holding the tabs of both.
    if (from == 0 && pane(0).open.length == 1) {
      final joining = openIn(to);
      _absorb(to, inItsPlace: true);
      if (before != null) {
        pane(0).move(tab, before: before);
      } else {
        for (final other in joining) {
          pane(0).move(other, before: tab);
        }
      }
      pane(0).show(tab);
      _active = 0;
      notifyListeners();
      return;
    }
    show(to, tab);
    if (before != null) pane(to).move(tab, before: before);
    _removeMovedTab(from, tab);
    _active = to;
    notifyListeners();
  }

  void _removeMovedTab(int from, WorkspaceTab tab) {
    if (pane(from).open.length == 1 && from != 0) {
      _root = _without(_root, from)!;
    } else {
      pane(from).close(tab);
    }
  }

  /// The main pane takes the tabs of pane [other], after its own, and
  /// [other] is closed. With [inItsPlace] the main pane also moves to where
  /// [other] was, so it is the main pane's old place that closes: what a
  /// pane whose last tab left looks like from outside.
  void _absorb(int other, {bool inItsPlace = false}) {
    for (final tab in openIn(other)) {
      pane(0).show(tab);
    }
    _empty.remove(other);
    if (inItsPlace) _root = _swapped(_root, 0, other);
    _root = _without(_root, other)!;
    if (_active == other) _active = 0;
  }

  /// [node] with panes [a] and [b] in each other's places.
  ActionPaneNode _swapped(ActionPaneNode node, int a, int b) => switch (node) {
    ActionPaneLeaf(:final index) =>
      index == a
          ? ActionPaneLeaf(b)
          : index == b
          ? ActionPaneLeaf(a)
          : node,
    ActionPaneSplit() => ActionPaneSplit(
      node.direction,
      _swapped(node.first, a, b),
      _swapped(node.second, a, b),
      share: node.share,
    ),
  };

  /// The pane the main one takes the tabs of when its own last tab is
  /// closed: the first other pane with any.
  int? get _heir => visible.where((i) => i != 0 && !isEmpty(i)).firstOrNull;

  /// The pane [tab] is open in, the one in use first; null when none has it.
  int? paneOf(WorkspaceTab tab) => [
    active,
    ...visible,
  ].where((index) => openIn(index).contains(tab)).firstOrNull;

  /// Whether [tab] can be closed in pane [index]: closing a pane's last tab
  /// closes the pane, and the main pane's last tab closes only while
  /// another pane has tabs to take its place.
  bool canClose(int index, WorkspaceTab tab) =>
      visible.contains(index) &&
      openIn(index).contains(tab) &&
      !pane(index).tabOf(tab).pinned &&
      (index != 0 || pane(index).open.length > 1 || _heir != null);

  void closeTab(int index, WorkspaceTab tab) {
    if (!canClose(index, tab)) return;
    if (pane(index).open.length > 1) return pane(index).close(tab);
    if (index == 0) {
      final selected = pane(_heir!).selected;
      _absorb(_heir!, inItsPlace: true);
      pane(0)
        ..close(tab)
        ..show(selected);
    } else {
      _root = _without(_root, index)!;
      if (_active == index) _active = 0;
    }
    notifyListeners();
  }

  ActionPaneNode? _without(ActionPaneNode node, int index) {
    if (node is ActionPaneLeaf) return node.index == index ? null : node;
    final split = node as ActionPaneSplit;
    final first = _without(split.first, index);
    final second = _without(split.second, index);
    if (first == null) return second;
    if (second == null) return first;
    return ActionPaneSplit(split.direction, first, second, share: split.share);
  }

  /// [split] with [share] of its room for its first side, as the divider
  /// was dragged to. The layout keeps it while the panes stay.
  void resize(ActionPaneSplit split, double share) {
    final clamped = share.clamp(0.1, 0.9);
    if (clamped == split.share) return;
    ActionPaneNode reshared(ActionPaneNode node) => switch (node) {
      ActionPaneLeaf() => node,
      ActionPaneSplit() when identical(node, split) => ActionPaneSplit(
        node.direction,
        node.first,
        node.second,
        share: clamped,
      ),
      ActionPaneSplit() => ActionPaneSplit(
        node.direction,
        reshared(node.first),
        reshared(node.second),
        share: node.share,
      ),
    };
    _root = reshared(_root);
    notifyListeners();
  }

  void closePane(int index) {
    if (index == 0 || !visible.contains(index)) return;
    final selected = pane(0).selected;
    _absorb(index);
    pane(0).show(selected);
    notifyListeners();
  }

  void joinAll() {
    for (final index in visible.where((i) => i != 0).toList()) {
      closePane(index);
    }
  }

  /// Spatial labels follow the actual split, without visible slot numbers.
  String name(int index) {
    String? locate(ActionPaneNode node, List<String> path) {
      if (node is ActionPaneLeaf) {
        return node.index == index
            ? (path.isEmpty ? 'Main' : path.join(' · '))
            : null;
      }
      final split = node as ActionPaneSplit;
      final horizontal = split.direction == PaneSplitDirection.right;
      return locate(split.first, [...path, horizontal ? 'Left' : 'Top']) ??
          locate(split.second, [...path, horizontal ? 'Right' : 'Bottom']);
    }

    final shown = isEmpty(index) ? 'empty' : pane(index).selected.title;
    return '${locate(root, [])} — $shown';
  }

  List<AppAction> destinations(WorkspaceTab tab, {int? from}) => [
    for (final index in visible)
      if (index != from && canPlace(tab, index))
        AppAction(
          '${from == null ? 'Open in' : 'Move to'} ${name(index)}',
          () => from == null ? show(index, tab) : move(from, index, tab),
        ),
    AppAction(
      'Split right',
      canSplit(tab)
          ? () =>
                split(from ?? active, tab, PaneSplitDirection.right, from: from)
          : null,
    ),
    AppAction(
      'Split below',
      canSplit(tab)
          ? () =>
                split(from ?? active, tab, PaneSplitDirection.below, from: from)
          : null,
    ),
  ];

  /// Whether the opening book shows under the moves, as Lichess's book
  /// button has it; null where the layout does not offer it.
  ValueNotifier<bool>? get book => _book;
  ValueNotifier<bool>? _book;

  /// Whether the book is in sight: open, with the moves it is under up in a
  /// pane.
  bool get bookInSight =>
      (_book?.value ?? false) &&
      visible.any((i) => !isEmpty(i) && pane(i).selected == WorkspaceTab.moves);

  /// The book button. A book behind another tab, open or not, comes up with
  /// the moves it is under; one in sight shuts.
  void turnBook() {
    final book = _book;
    if (book == null) return;
    if (bookInSight) {
      book.value = false;
      return;
    }
    book.value = true;
    if (!bookInSight) reveal(WorkspaceTab.moves);
  }

  /// Repertoires' start: one pane with Moves up and Expectimax a tab beside
  /// it. The book starts shut and opens under the moves from its button; it
  /// is the main pane's Explorer, whose database and filters are the remembered
  /// ones. The other tabs are opened by name.
  void startBuilding() {
    if (_book != null) return;
    _book = ValueNotifier(false)..addListener(notifyListeners);
    pane(0).restore(const [
      WorkspaceTab.moves,
      WorkspaceTab.search,
    ], WorkspaceTab.moves);
    notifyListeners();
  }

  /// Initial arrangements retained for fixtures and callers restoring a layout.
  void arrange(int count) {
    if (count < 1 || count > 4) return;
    for (var i = 1; i < count; i++) {
      _ensure(i, WorkspaceTab.explorer);
    }
    const a = ActionPaneLeaf(0),
        b = ActionPaneLeaf(1),
        c = ActionPaneLeaf(2),
        d = ActionPaneLeaf(3);
    _root = switch (count) {
      1 => a,
      2 => const ActionPaneSplit(PaneSplitDirection.right, a, b),
      3 => const ActionPaneSplit(
        PaneSplitDirection.right,
        a,
        ActionPaneSplit(PaneSplitDirection.below, b, c),
      ),
      _ => const ActionPaneSplit(
        PaneSplitDirection.right,
        ActionPaneSplit(PaneSplitDirection.below, a, c),
        ActionPaneSplit(PaneSplitDirection.below, b, d),
      ),
    };
    if (!visible.contains(active)) _active = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    for (final pane in _panes) {
      pane.removeListener(notifyListeners);
      pane.dispose();
    }
    for (final explorer in _explorers.values) {
      explorer.dispose();
    }
    _book?.dispose();
    super.dispose();
  }
}

/// Says that a layout was saved since Repertoires start as one pane with
/// tabs: from then on Moves beside Expectimax is an arrangement of the
/// user's own.
const _tabbedKey = 'tabbed';

/// In a layout of Players kept since About was a tab: one from before has it
/// as its last, as a new one does.
const _aboutKey = 'about';

final _tabbedStart = {
  '0': {
    'open': [WorkspaceTab.moves.name, WorkspaceTab.search.name],
    'selected': WorkspaceTab.moves.name,
  },
};

/// The share Moves had where Repertoires started beside Expectimax: 0.45 up
/// to 2.1.2, half after it.
const _oldStartShares = [0.45, 0.5];

/// Whether [tree] and [panes] are Moves beside Expectimax, the divider where
/// it stood: what Repertoires started as before, saved along with a dragged
/// board or an open book rather than arranged.
bool _oldStart(ActionPaneNode tree, Map<Object?, Object?> panes) {
  bool holds(int index, WorkspaceTab tab) {
    final open = (panes['$index']! as Map)['open'];
    return open is List && open.length == 1 && open.single == tab.name;
  }

  return tree is ActionPaneSplit &&
      tree.direction == PaneSplitDirection.right &&
      _oldStartShares.contains(tree.share) &&
      tree.first is ActionPaneLeaf &&
      tree.second is ActionPaneLeaf &&
      holds(tree.first.indices.single, WorkspaceTab.moves) &&
      holds(tree.second.indices.single, WorkspaceTab.search);
}

Object _writeNode(ActionPaneNode node) => switch (node) {
  ActionPaneLeaf(:final index) => index,
  ActionPaneSplit() => {
    'direction': node.direction.name,
    'share': node.share,
    'first': _writeNode(node.first),
    'second': _writeNode(node.second),
  },
};

ActionPaneNode _readNode(Object? raw, [int depth = 0]) {
  if (raw is int && raw >= 0 && raw < 4) return ActionPaneLeaf(raw);
  if (depth >= 3 || raw is! Map) throw const FormatException('Invalid pane');
  final direction = PaneSplitDirection.values.asNameMap()[raw['direction']];
  final share = raw['share'];
  if (direction == null || share is! num || !share.isFinite) {
    throw const FormatException('Invalid split');
  }
  return ActionPaneSplit(
    direction,
    _readNode(raw['first'], depth + 1),
    _readNode(raw['second'], depth + 1),
    share: share.toDouble().clamp(0.1, 0.9),
  );
}
