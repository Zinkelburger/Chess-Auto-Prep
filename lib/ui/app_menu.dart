import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screen_keys.dart';

/// A menu and what opens it: a button of the top bar, a pane's `+`, a row of a
/// list under a right click.
///
/// Flutter's [MenuAnchor] leaves the focus where it was when it is opened
/// with the mouse, so the keys went on to the board beneath: Escape left the
/// variation and the menu stayed. This one takes the focus while it is open.
/// Its keys are its own — the arrows walk the rows, Enter picks one, Escape
/// closes the menu — and any other key does nothing, but in a search box at the
/// menu's head, whose keys are its own. Closed, it gives the
/// focus back to what had it. In a row of menus [onSide] goes to the next.
class AppMenu extends StatefulWidget {
  const AppMenu({
    super.key,
    required this.children,
    required this.builder,
    this.controller,
    this.onOpen,
    this.onClose,
    this.onSide,
  });

  /// The rows, usually from `menu_entry`.
  final List<Widget> children;

  /// The button, which opens and closes the menu.
  final MenuAnchorChildBuilder builder;

  /// Opens the menu from elsewhere.
  final MenuController? controller;
  final VoidCallback? onOpen;
  final VoidCallback? onClose;

  /// ← (−1) and → (1) while the menu is open.
  final ValueChanged<int>? onSide;

  @override
  State<AppMenu> createState() => _AppMenuState();
}

class _AppMenuState extends State<AppMenu> {
  /// The keys of a menu, which are otherwise the app's to give and would
  /// not come back from there. Not Page Up and Down, which would scroll
  /// what is beneath.
  static const _keys = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
    SingleActivator(LogicalKeyboardKey.tab): NextFocusIntent(),
    SingleActivator(LogicalKeyboardKey.tab, shift: true): PreviousFocusIntent(),
    SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(
      TraversalDirection.down,
    ),
    SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(
      TraversalDirection.up,
    ),
  };
  static const _sideKeys = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.arrowLeft): DirectionalFocusIntent(
      TraversalDirection.left,
    ),
    SingleActivator(LogicalKeyboardKey.arrowRight): DirectionalFocusIntent(
      TraversalDirection.right,
    ),
  };

  /// On the first row, whose focus scope is the menu's.
  final _first = GlobalKey();
  bool _open = false;
  bool _asked = false;

  @override
  void dispose() {
    FocusManager.instance.removeListener(_moved);
    super.dispose();
  }

  void _opened() {
    widget.onOpen?.call();
    if (!mounted || _open) return;
    setState(() => _open = true);
    FocusManager.instance.addListener(_moved);
    _moved();
  }

  void _closed() {
    FocusManager.instance.removeListener(_moved);
    // Given back while the rows are still there: a focus that goes with them
    // is not told to what is around the menu.
    final row = _first.currentContext;
    if (mounted && row != null && row.mounted) {
      final menu = FocusScope.of(row, createDependency: false);
      if (menu.hasFocus) {
        menu.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
      }
    }
    widget.onClose?.call();
    if (mounted) setState(() => _open = false);
  }

  /// Looks once the frame is built: the rows are not on the screen before,
  /// and the focus may only be passing through.
  void _moved() {
    if (_asked) return;
    _asked = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => scheduleMicrotask(_takeFocus))
      ..scheduleFrame();
  }

  void _takeFocus() {
    _asked = false;
    final row = _first.currentContext;
    if (!mounted || !_open || row == null || !row.mounted) return;
    // A dialog, or a row's right-click menu, is over the menu now.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final menu = FocusScope.of(row);
    if (!menu.hasFocus) menu.requestFocus();
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: (_, _) => _open && !typingInText()
        ? KeyEventResult.handled
        : KeyEventResult.ignored,
    child: Shortcuts(
      shortcuts: {
        if (_open) ..._keys,
        if (_open && widget.onSide != null) ..._sideKeys,
      },
      child: Actions(
        actions: {
          // Shut, the arrows on its button walk the focus as elsewhere.
          if (widget.onSide case final onSide? when _open)
            DirectionalFocusIntent: _Sideways(onSide),
        },
        child: MenuAnchor(
          controller: widget.controller,
          onOpen: _opened,
          onClose: _closed,
          menuChildren: [
            for (final (index, child) in widget.children.indexed)
              if (index == 0)
                KeyedSubtree(key: _first, child: child)
              else
                child,
          ],
          builder: widget.builder,
        ),
      ),
    ),
  );
}

/// ↑ and ↓ among the rows as ever, ← and → out to the menus beside.
class _Sideways extends DirectionalFocusAction {
  _Sideways(this.onSide);

  final ValueChanged<int> onSide;

  @override
  void invoke(DirectionalFocusIntent intent) => switch (intent.direction) {
    TraversalDirection.left => onSide(-1),
    TraversalDirection.right => onSide(1),
    _ => super.invoke(intent),
  };
}
