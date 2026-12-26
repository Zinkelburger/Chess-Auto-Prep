import 'dart:async';

import 'package:flutter/foundation.dart';

/// A timer of the app's, counted [_among] the others until it is over.
final class AppTimer implements Timer {
  AppTimer(this._timer, this._made, this._among) {
    _among.add(this);
  }

  final Timer _timer;
  final StackTrace _made;
  final Set<AppTimer> _among;

  @override
  void cancel() {
    _among.remove(this);
    _timer.cancel();
  }

  @override
  bool get isActive => _timer.isActive;

  @override
  int get tick => _timer.tick;

  @override
  String toString() => framesOf('$_made');
}

/// Whether an error is Flutter's own and nothing the player can meet.
///
/// Up or Down in a field whose words are centred trips an assertion of the
/// caret's: it compares line metrics by identity, and centred ones are made
/// anew each time. A release build has no assertions and moves the caret.
bool isFlutters(FlutterErrorDetails details) =>
    details.exception is AssertionError &&
    '${details.exception}'.contains('editable.dart') &&
    '${details.exception}'.contains("'isValid'") &&
    '${details.stack}'.contains('VerticalCaretMovementRun');

String reportOf(FlutterErrorDetails details) {
  final text = details.toString().split('\n');
  final said = details.exceptionAsString().split('\n').take(4).join('\n');
  // An overflow has no frame of the app in its stack; the line naming where
  // the widget was made is what tells.
  final where = [
    for (final line in text)
      if (line.contains('.dart:') && line.contains('/lib/')) line.trim(),
  ].take(4);
  return [said, ...where, framesOf('${details.stack}')].join('\n');
}

/// The app's own frames of [stack], or its top when it has none.
String framesOf(String stack) {
  final lines = stack.split('\n');
  final ours = [
    for (final line in lines)
      if (line.contains('package:chess_auto_prep')) line.trim(),
  ];
  return (ours.isEmpty ? lines : ours).take(8).join('\n');
}
