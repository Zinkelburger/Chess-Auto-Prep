// Keys and clicks in the order they were made. While a slow frame holds the
// window's thread, the engine queues the clicks but hands the keys over at
// once, so a letter typed after a click arrives before it.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:chess_auto_prep/app/app_binding.dart';
import 'package:chess_auto_prep/workspace/reading/notes_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';
import '../support/session_fixture.dart';

void main() {
  late SessionFixture fixture;
  setUp(() async => fixture = await openSession(blackChapter));
  tearDown(() => fixture.dispose());

  testWidgets('letters typed straight after the click on a note are in it', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NotesPane(session: fixture.session)),
      ),
    );
    final box = find.byType(TextField);
    final typed = _Typed(tester);

    // The click waits in the queue; the letters do not.
    final at = tester.getCenter(box);
    final mouse = TestPointer(1, ui.PointerDeviceKind.mouse);
    for (final event in [mouse.down(at), mouse.up()]) {
      Timer.run(() => tester.binding.handlePointerEvent(event));
    }
    const words = 'plan';
    for (final letter in words.split('')) {
      typed.press(letter);
    }
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(box).controller!.text, words);
    expect(typed.answered, words.length);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('a key the app takes is answered as taken', (tester) async {
    final heard = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            heard.add(event.character);
            return KeyEventResult.handled;
          },
          child: const SizedBox(),
        ),
      ),
    );
    await tester.pump();
    final typed = _Typed(tester)
      ..press('a')
      ..press('b');
    await tester.pumpAndSettle();
    expect(heard, ['a', 'b']);
    expect(typed.taken, 2);
  });
}

/// The keyboard as the engine passes it on: the key, then its message, and
/// a letter nobody took goes to the text field that has the input.
final class _Typed {
  _Typed(this.tester);

  final WidgetTester tester;
  int answered = 0;
  int taken = 0;
  String _words = '';

  late final _data = keyDataInTurn(
    // The framework's own handler, which the test binding does not install.
    // ignore: deprecated_member_use
    tester.binding.keyEventManager.handleKeyData,
  );
  late final _message = keyMessageInTurn((message) {
    final answer = Completer<ByteData?>();
    unawaited(
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.keyEvent.name,
        message,
        answer.complete,
      ),
    );
    return answer.future;
  });

  void press(String letter) {
    final key = LogicalKeyboardKey(letter.codeUnitAt(0));
    final physical =
        PhysicalKeyboardKey.keyA.usbHidUsage +
        letter.codeUnitAt(0) -
        'a'.codeUnitAt(0);
    _data(
      ui.KeyData(
        timeStamp: Duration.zero,
        type: ui.KeyEventType.down,
        physical: physical,
        logical: key.keyId,
        character: letter,
        synthesized: false,
      ),
    );
    final message = SystemChannels.keyEvent.codec.encodeMessage({
      'type': 'keydown',
      'keymap': 'linux',
      'toolkit': 'gtk',
      'keyCode': letter.codeUnitAt(0),
      'scanCode': letter.codeUnitAt(0) - 'a'.codeUnitAt(0) + 0x26,
      'modifiers': 0,
      'unicodeScalarValues': letter.codeUnitAt(0),
    });
    unawaited(_message(message)!.then((answer) => _answer(letter, answer)));
  }

  void _answer(String letter, ByteData? answer) {
    answered++;
    final reply = SystemChannels.keyEvent.codec.decodeMessage(answer);
    if ((reply! as Map)['handled'] == true) {
      taken++;
      return;
    }
    if (!tester.testTextInput.hasAnyClients) return;
    _words += letter;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: _words,
        selection: TextSelection.collapsed(offset: _words.length),
      ),
    );
  }
}
