import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../ui/app_action.dart';
import '../ui/app_icons.dart';
import '../ui/app_keys.dart';
import '../ui/app_menu.dart';
import '../ui/choice_dialog.dart';
import '../ui/listening_state.dart';
import '../ui/menu_entry.dart';
import '../ui/theme.dart';
import '../ui/tool_button.dart';
import 'mode.dart';

/// The row over the window: the mode menu and, beside it, the menus of what
/// can be done now ([TopMenu]), short enough to be read at a glance. They sit
/// at the left, where the pointer already is; the settings gear sits
/// alone at the right end (owner, 2026-09-22), and the rest of the row is
/// empty. The button that hides the list pane and brings it back is the first
/// in the row, over the pane: one place whether the pane is there or not, off
/// in a mode without one, so nothing after it moves. The window's [status]
/// sentence takes the empty middle, so it never pushes the page down.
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
    required this.listShown,
    required this.onToggleList,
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
  final bool listShown;

  /// Null in a mode with no list pane.
  final VoidCallback? onToggleList;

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
          ListToggle(shown: listShown, onPressed: onToggleList),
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
          _ModeMenu(mode: mode, onMode: onMode),
          const SizedBox(width: Space.s),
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
/// of the row.
class _ModeMenu extends StatelessWidget {
  const _ModeMenu({required this.mode, required this.onMode});

  final Mode mode;
  final ValueChanged<Mode> onMode;

  Future<void> _find(BuildContext context) async {
    final chosen = await showChoiceDialog<Mode>(
      context,
      title: 'Find a mode',
      options: Mode.values,
      label: (mode) => mode.label,
      hint: 'Type a mode name',
      empty: 'No modes available',
    );
    if (context.mounted && chosen != null) onMode(chosen);
  }

  @override
  Widget build(BuildContext context) {
    return AppMenu(
      children: [
        MenuEntry('Find a mode…', () => _find(context), icon: AppIcons.search),
        for (final group in modeGroups.entries) ...[
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(Space.s),
            child: Text(
              group.key,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
          for (final named in group.value)
            MenuEntry(
              named.label,
              () => onMode(named),
              icon: named == mode ? AppIcons.tick : null,
              slot: true,
            ),
        ],
      ],
      builder: (context, controller, _) => TextButton.icon(
        onPressed: controller.isOpen ? controller.close : controller.open,
        icon: const Icon(AppIcons.modeMenu, size: IconSize.action),
        label: Text(mode.label),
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
  Widget build(BuildContext context) =>
      Row(children: [for (final menu in _shown) _button(context, menu)]);

  Widget _button(BuildContext context, TopMenu menu) {
    final open = _open == menu;
    final scheme = Theme.of(context).colorScheme;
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
        child: TextButton(
          onPressed: () => _press(menu),
          style: TextButton.styleFrom(
            foregroundColor: scheme.onSurface,
            backgroundColor: open ? scheme.surfaceContainerHighest : null,
            textStyle: Theme.of(context).textTheme.bodyMedium,
            padding: const EdgeInsets.all(Space.s),
            minimumSize: Size.zero,
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(paneTabRadius),
            ),
          ),
          child: Text(menu.label, maxLines: 1, softWrap: false),
        ),
      ),
    );
  }
}

/// The button that hides the list pane (`«`) or shows it (`»`).
class ListToggle extends StatelessWidget {
  const ListToggle({super.key, required this.shown, required this.onPressed});

  final bool shown;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => ToolButton(
    icon: shown ? AppIcons.hideList : AppIcons.showList,
    tooltip: shown ? 'Hide the list' : 'Show the list',
    onPressed: onPressed,
  );
}
