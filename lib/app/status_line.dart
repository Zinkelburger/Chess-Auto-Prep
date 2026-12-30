import 'package:flutter/foundation.dart';

import '../ui/status_bar.dart' show StatusAction;

/// The one sentence the window's status bar shows about the last action.
/// An owner of its own: a sentence coming or going changes nothing about
/// which mode or document is up, so nobody listening for those hears of it.
final class StatusLine extends ChangeNotifier {
  String? _text;
  StatusAction? _action;
  bool _isProblem = true;
  bool _disposed = false;

  /// What the bar says; null when it says nothing.
  String? get text => _text;

  /// The button beside [text], when it names a way out.
  StatusAction? get action => _action;

  /// Whether [text] says what could not be done, rather than where an
  /// outcome the user asked for went.
  bool get isProblem => _isProblem;

  /// Puts [sentence] in the bar, with [action] beside it, or clears it:
  /// what a command came to when it did not do what was asked, or, with
  /// [problem] false, where the result of one that worked went.
  void say(String? sentence, {StatusAction? action, bool problem = true}) {
    if (_disposed ||
        (sentence == _text && action == _action && problem == _isProblem)) {
      return;
    }
    _text = sentence;
    _action = sentence == null ? null : action;
    _isProblem = problem;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
