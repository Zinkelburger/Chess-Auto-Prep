import 'dart:async';
import 'dart:ui' show KeyDataCallback, PlatformMessageResponseCallback;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Flutter's binding, with keys and clicks in the order they were made.
///
/// On the desktop the engine puts a click in the queue of the window's thread
/// but hands over a key at once. While that thread is busy with a slow frame
/// both wait outside, and a key pressed after a click then reaches the app
/// before it: the first letters of a note went to whatever had the focus
/// before its box was clicked, and were lost.
final class AppBinding extends WidgetsFlutterBinding {
  @override
  BinaryMessenger createBinaryMessenger() =>
      _KeyMessages(super.createBinaryMessenger(), () {
        final data = platformDispatcher.onKeyData;
        if (data != null) platformDispatcher.onKeyData = keyDataInTurn(data);
      });
}

/// [handle], called for each key after the clicks already in the queue.
KeyDataCallback keyDataInTurn(KeyDataCallback handle) => (data) {
  Timer.run(() => handle(data));
  // The answer to the message that follows says whether the app took the key.
  return false;
};

/// [handle], called for each key's message after the clicks already in the
/// queue, and after the key itself.
MessageHandler keyMessageInTurn(MessageHandler handle) => (message) {
  final answer = Completer<ByteData?>();
  Timer.run(() => answer.complete(handle(message)));
  return answer.future;
};

/// The engine's messages, with those about keys taken in turn.
final class _KeyMessages implements BinaryMessenger {
  _KeyMessages(this._engine, this._keysTaken);

  final BinaryMessenger _engine;

  /// The framework has just set up what it hears keys with.
  final VoidCallback _keysTaken;

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {
    if (channel != 'flutter/keyevent' || handler == null) {
      return _engine.setMessageHandler(channel, handler);
    }
    _keysTaken();
    _engine.setMessageHandler(channel, keyMessageInTurn(handler));
  }

  @override
  Future<ByteData?>? send(String channel, ByteData? message) =>
      _engine.send(channel, message);

  @override
  // Part of the interface; nothing calls it.
  // ignore: deprecated_member_use
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    PlatformMessageResponseCallback? callback,
    // ignore: deprecated_member_use
  ) => _engine.handlePlatformMessage(channel, data, callback);
}
