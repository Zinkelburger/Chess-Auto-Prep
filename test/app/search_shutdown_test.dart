import 'dart:async';

import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/workspace/search/search_states.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/window_fixture.dart';

/// A search and the window closing: it runs on through a close the user may
/// still back out of, and is stopped, and what it has kept, only once the
/// close goes ahead.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a search runs on through the close question and is stopped before '
      'the engines are', () async {
    final engine = Completer<EngineStart>();
    final w = WindowFixture(
      launchEngine: ({required cores, required memoryMb}) => engine.future,
    );
    addTearDown(w.dispose);
    await w.requests.open(kidMain);
    final search = w.parts.workspace.search;
    final run = search.start(const SearchRequest(elo: 2200));
    await pumpEventQueue();
    expect(search.state, isA<SearchRunning>());

    // The close begins, and the user stays: nothing happened to the search.
    w.parts.prepareToClose();
    expect((search.state as SearchRunning).stopping, isFalse);
    w.parts.resumeAfterClose();
    expect((search.state as SearchRunning).stopping, isFalse);

    // The close goes ahead: it is asked to pause, and waited for.
    w.parts.prepareToClose();
    var finished = false;
    final closing = w.parts.finishForClose().then((_) => finished = true);
    await pumpEventQueue();
    expect((search.state as SearchRunning).stopping, isTrue);
    expect(finished, isFalse);

    engine.complete(const StartFailed('no engine in this test'));
    await closing;
    await run;
    expect(search.state, isNot(isA<SearchRunning>()));
  });

  test('nothing is waited for when no search is running', () async {
    final w = WindowFixture();
    addTearDown(w.dispose);
    await w.parts.finishForClose();
    expect(w.requests.status.text, isNull);
  });
}
