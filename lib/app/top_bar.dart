import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../ui/app_action.dart';
import '../ui/app_icons.dart';
import '../ui/app_keys.dart';
import '../ui/app_menu.dart';
import '../ui/listening_state.dart';
import '../ui/menu_entry.dart';
import '../ui/theme.dart';
import '../ui/tool_button.dart';
import 'mode.dart';

/// The row over the window: the mode menu and, beside it, the menus of what
/// can be done now ([TopMenu]), short enough to be read at a glance. They sit
/// at the left, where the pointer already is; the settings gear sits
/// alone at the right end (owner, 2026-09-22), and the rest of the row is
/// empty. The window's [status] sentence takes the empty middle, so it never
/// pushes the page down.
class TopBar extends StatelessWidget {
  const TopBar({
    super.key,
    required this.mode,
    required this.onMode,
    this.backTo,
    this.forwardTo,
    this.onBack,
    this.onForward,
    required this.onSettings,
    required this.menus,
    required this.actions,
    required this.actionsChange,
    this.activity,
    this.onActivity,
    this.status,
  });

  /// The window's sentence about the last action, or null for none.
  final Widget? status;

  final Mode mode;
  final String? activity;
  final VoidCallback? onActivity;
  final ValueChanged<Mode> onMode;

  /// Where Back and Forward go. Empty history disables the controls while
  /// keeping their places in the toolbar.
  final String? backTo;
  final String? forwardTo;
  final VoidCallback? onBack;
  final VoidCallback? onForward;

  final VoidCallback onSettings;

  /// The menus there are now, asked each time [actionsChange] speaks.
  final List<TopMenu> Function() menus;

  /// Everything the menus offer, asked each time one opens rather than each
  /// time something they read changes: the engine alone would ask five times
  /// a second.
  final List<AppAction> Function() actions;

  /// Notifies when what [menus] or [actions] reads changes, so the row and an
  /// open menu keep up.
  final Listenable actionsChange;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.s,
        vertical: Space.xs,
      ),
      child: Row(
        children: [
          // Its height whatever comes and goes on it, so that nothing under
          // it moves.
          const SizedBox(height: topBarHeight),
          ToolButton(
            icon: AppIcons.back,
            tooltip: AppKey.historyBack.tip(
              backTo == null ? 'Back' : 'Back to $backTo',
            ),
            onPressed: backTo == null ? null : onBack,
          ),
          ToolButton(
            icon: AppIcons.forward,
            tooltip: AppKey.historyForward.tip(
              forwardTo == null ? 'Forward' : 'Forward to $forwardTo',
            ),
            onPressed: forwardTo == null ? null : onForward,
          ),
          const SizedBox(width: Space.xs),
          _ModeMenu(mode: mode, onMode: onMode),
          const SizedBox(width: Space.m),
          _Menus(menus: menus, actions: actions, changes: actionsChange),
          const SizedBox(width: Space.l),
          // The running job's name takes at most half the middle and the
          // sentence the rest, so the gear after them never moves.
          Expanded(
            child: LayoutBuilder(
              builder: (context, middle) => Row(
                children: [
                  Expanded(child: status ?? const SizedBox.shrink()),
                  const SizedBox(width: Space.s),
                  if (activity != null)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: middle.maxWidth / 2,
                      ),
                      child: TextButton(
                        onPressed: onActivity,
                        child: Text(
                          '$activity · running',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          ToolButton(
            icon: AppIcons.settings,
            tooltip: AppKey.settings.tip('Settings'),
            onPressed: onSettings,
          ),
        ],
      ),
    );
  }
}

/// The modes, and nothing else: the settings are the gear at the other end
/// of the row. A search box heads the menu and has the keys as it opens:
/// typing leaves the modes it names, ↑ and ↓ walk them, Enter goes to the one
/// lit.
class _ModeMenu extends StatefulWidget {
  const _ModeMenu({required this.mode, required this.onMode});

  final Mode mode;
  final ValueChanged<Mode> onMode;

  @override
  State<_ModeMenu> createState() => _ModeMenuState();
}

class _ModeMenuState extends State<_ModeMenu> {
  final _menu = MenuController();
  final _search = TextEditingController();

  /// Which of the modes listed Enter goes to; none until something is typed
  /// or an arrow pressed.
  int? _lit;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String get _words => _search.text.trim().toLowerCase();

  /// The modes listed, in their order in the menu; of those searched for, the
  /// ones that start with the words first.
  List<Mode> get _listed {
    final words = _words;
    final all = modeGroups.values.expand((group) => group);
    bool starts(Mode mode) => mode.label.toLowerCase().startsWith(words);
    return [
      ...all.where(starts),
      ...all.where(
        (mode) => !starts(mode) && mode.label.toLowerCase().contains(words),
      ),
    ];
  }

  void _opened() => setState(() {
    _search.clear();
    _lit = null;
  });

  void _typed(String _) => setState(() => _lit = _words.isEmpty ? null : 0);

  void _go(Mode mode) {
    _menu.close();
    widget.onMode(mode);
  }

  void _walk(int by) {
    final count = _listed.length;
    if (count == 0) return;
    final from = _lit ?? (by > 0 ? -1 : count);
    setState(() => _lit = (from + by) % count);
  }

  /// The keys of the box that are the menu's; the rest are its own.
  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _walk(1);
      case LogicalKeyboardKey.arrowUp:
        _walk(-1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        final lit = _lit;
        if (lit != null && lit < _listed.length) _go(_listed[lit]);
      case LogicalKeyboardKey.escape:
        _menu.close();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _box() => Padding(
    padding: const EdgeInsets.fromLTRB(Space.s, Space.xs, Space.s, Space.s),
    child: SizedBox(
      width: actionMenuWidth - 2 * Space.s,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _key,
        child: TextField(
          key: const ValueKey('mode search'),
          controller: _search,
          autofocus: true,
          onChanged: _typed,
          style: Theme.of(context).textTheme.bodyMedium,
          decoration: const InputDecoration(
            hintText: 'Search modes',
            prefixIcon: Icon(AppIcons.search, size: IconSize.action),
          ),
        ),
      ),
    ),
  );

  Widget _row(Mode mode, List<Mode> listed) => MenuEntry(
    mode.label,
    () => widget.onMode(mode),
    icon: mode == widget.mode ? AppIcons.tick : null,
    slot: true,
    lit: _lit != null && _lit == listed.indexOf(mode),
  );

  List<Widget> _rows() {
    final listed = _listed;
    final small = Theme.of(context).textTheme.labelSmall;
    if (listed.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(Space.s),
          child: Text('No mode by that name', style: small),
        ),
      ];
    }
    if (_words.isNotEmpty) {
      return [for (final mode in listed) _row(mode, listed)];
    }
    return [
      for (final group in modeGroups.entries) ...[
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(Space.s),
          child: Text(group.key, style: small),
        ),
        for (final mode in group.value) _row(mode, listed),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => AppMenu(
    controller: _menu,
    onOpen: _opened,
    children: [_box(), ..._rows()],
    builder: (context, controller, _) => _MenuButton(
      label: widget.mode.label,
      icon: AppIcons.modeMenu,
      open: controller.isOpen,
      onPressed: controller.isOpen ? controller.close : controller.open,
    ),
  );
}

/// What opens a menu of the top bar: its name in an outlined box with a ▾
/// after it, so it is seen to open before the pointer is on it. Under the
/// pointer, and while its menu is open, the box fills.
class _MenuButton extends StatelessWidget {
  const _MenuButton({
    required this.label,
    required this.open,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final IconData? icon;
  final bool open;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TextButton(
      onPressed: onPressed,
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              open ||
                  states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.focused)
              ? scheme.secondaryContainer
              : Colors.transparent,
        ),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        textStyle: WidgetStatePropertyAll(
          Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontWeight: icon == null ? null : FontWeight.w600,
          ),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.fromLTRB(Space.s, Space.xs, Space.xs, Space.xs),
        ),
        minimumSize: const WidgetStatePropertyAll(Size(0, menuButtonHeight)),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outline)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(paneTabRadius),
          ),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon case final icon?) ...[
            Icon(icon, size: IconSize.action, color: scheme.onSurfaceVariant),
            const SizedBox(width: Space.s),
          ],
          Text(label, maxLines: 1, softWrap: false),
          Icon(
            open ? AppIcons.showLess : AppIcons.showMore,
            size: IconSize.menu,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

/// The menus side by side, as a menu bar has them: one is open at a time, and
/// while one is, resting on the next or pressing ← and → goes to it.
class _Menus extends StatefulWidget {
  const _Menus({
    required this.menus,
    required this.actions,
    required this.changes,
  });

  final List<TopMenu> Function() menus;
  final List<AppAction> Function() actions;
  final Listenable changes;

  @override
  State<_Menus> createState() => _MenusState();
}

class _MenusState extends State<_Menus> with ListeningState<_Menus> {
  final _controllers = {
    for (final menu in TopMenu.values) menu: MenuController(),
  };

  /// The menus on the row, and the one that is open.
  List<TopMenu> _shown = const [];
  TopMenu? _open;

  /// Opened by the pointer coming over it, whose click then leaves it open.
  TopMenu? _hovered;

  @override
  Listenable listenableOf(_Menus widget) => widget.changes;

  @override
  void initState() {
    super.initState();
    _shown = widget.menus();
  }

  @override
  void didUpdateWidget(_Menus old) {
    super.didUpdateWidget(old);
    _show(widget.menus());
  }

  /// The row is redrawn when a menu comes or goes, or while one is open for
  /// what is in it: after the frame when a pane tells of itself as it is
  /// built, as a tool opened under a menu does.
  @override
  void changed() {
    final binding = WidgetsBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      return binding.addPostFrameCallback((_) {
        if (mounted) changed();
      });
    }
    final menus = widget.menus();
    if (_open == null && listEquals(menus, _shown)) return;
    setState(() => _show(menus));
  }

  /// A menu that goes while it is open is open no longer.
  void _show(List<TopMenu> menus) {
    _shown = menus;
    if (!menus.contains(_open)) _open = _hovered = null;
  }

  void _opened(TopMenu menu) => setState(() => _open = menu);

  void _closed(TopMenu menu) {
    if (_open != menu || !mounted) return;
    setState(() => _open = _hovered = null);
  }

  void _turnTo(TopMenu menu) {
    final open = _open;
    if (open == menu) return;
    if (open != null) _controllers[open]!.close();
    _controllers[menu]!.open();
  }

  void _over(TopMenu menu) {
    if (_open == null || _open == menu) return;
    _turnTo(menu);
    _hovered = menu;
  }

  void _step(int by) {
    final at = _shown.indexOf(_open ?? _shown.first);
    _turnTo(_shown[(at + by) % _shown.length]);
  }

  void _press(TopMenu menu) {
    if (_open != menu) return _turnTo(menu);
    if (_hovered == menu) {
      _hovered = null;
    } else {
      _controllers[menu]!.close();
    }
  }

  @override
  Widget build(BuildContext context) => Row(
    spacing: Space.xs,
    children: [for (final menu in _shown) _button(menu)],
  );

  Widget _button(TopMenu menu) {
    final open = _open == menu;
    return AppMenu(
      key: ValueKey(menu),
      controller: _controllers[menu],
      onOpen: () => _opened(menu),
      onClose: () => _closed(menu),
      onSide: _step,
      children: [
        if (open)
          for (final action in widget.actions())
            if (action.menu == menu)
              MenuEntry(action.label, action.run, shortcut: action.shortcut),
      ],
      builder: (context, _, _) => MouseRegion(
        onEnter: (_) => _over(menu),
        child: _MenuButton(
          label: menu.label,
          open: open,
          onPressed: () => _press(menu),
        ),
      ),
    );
  }
}
