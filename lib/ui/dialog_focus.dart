import 'dart:async';

import 'package:flutter/widgets.dart';

/// Keeps the keyboard in the dialog that is open, for as long as it is the
/// top one: Escape closes it, and no key reaches the window under it.
///
/// A dialog takes the focus as it opens and can lose it again: a menu that is
/// still closing hands the focus back to what had it before, and a field that
/// lets go of it can leave it with no one. Given to the app's navigator, this
/// puts it back where the dialog last had it.
class DialogFocus extends NavigatorObserver {
  final _over = <ModalRoute<Object?>>[];
  bool _asked = false;

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) {
    if (previousRoute == null || route is! ModalRoute<Object?>) return;
    if (_over.isEmpty) FocusManager.instance.addListener(_moved);
    _over.add(route);
    _moved();
  }

  @override
  void didPop(Route<Object?> route, Route<Object?>? previousRoute) =>
      _gone(route);

  @override
  void didRemove(Route<Object?> route, Route<Object?>? previousRoute) =>
      _gone(route);

  void _gone(Route<Object?> route) {
    if (!_over.remove(route) || _over.isNotEmpty) return;
    FocusManager.instance.removeListener(_moved);
  }

  /// Looks once the frame is built: a dialog has no focus to keep before it
  /// is on the screen, and the focus may only be passing through.
  void _moved() {
    if (_asked) return;
    _asked = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => scheduleMicrotask(_bringBack))
      ..scheduleFrame();
  }

  void _bringBack() {
    _asked = false;
    if (_over.isEmpty) return;
    final top = _over.last;
    final inside = top.isCurrent ? top.subtreeContext : null;
    if (inside == null || !inside.mounted) return;
    final scope = FocusScope.of(inside);
    if (!scope.hasFocus) scope.requestFocus();
  }
}
