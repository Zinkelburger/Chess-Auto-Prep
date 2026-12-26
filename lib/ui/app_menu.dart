import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A button and the menu it opens: the top bar's, a row's `⋯`, a pane's `+`.
///
/// Flutter's [MenuAnchor] leaves the focus where it was when it is opened
/// with the mouse, so the keys went on to the board beneath: Escape left the
/// variation and the menu stayed. This one takes the focus while it is open.
/// Its keys are its own — the arrows walk the rows, Enter picks one, Escape
/// closes the menu — and any other key does nothing. Closed, it gives the
/// focus back to what had it.
class AppMenu extends StatefulWidget {
  const AppMenu({
    super.key,
    required this.children,
    required this.builder,
    this.controller,
    this.onOpen,
    this.onClose,
  });

  /// The rows, usually from `menu_entry`.
  final List<Widget> children;

  /// The button, which opens and closes the menu.
  final MenuAnchorChildBuilder builder;

  /// Opens the menu from elsewhere.
  final MenuController? controller;
  final VoidCallback? onOpen;
  final VoidCallback? onClose;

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
    // is not told to what is around the menu, and the list row it ends would
    // stay lit as the one the keyboard is on.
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
    onKeyEvent: (_, _) =>
        _open ? KeyEventResult.handled : KeyEventResult.ignored,
    child: Shortcuts(
      shortcuts: _open ? _keys : const {},
      child: MenuAnchor(
        controller: widget.controller,
        onOpen: _opened,
        onClose: _closed,
        menuChildren: [
          for (final (index, child) in widget.children.indexed)
            if (index == 0) KeyedSubtree(key: _first, child: child) else child,
        ],
        builder: widget.builder,
      ),
    ),
  );
}
