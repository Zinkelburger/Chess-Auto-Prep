// Ctrl+V on a Lichess game's link: what the answer may do once the player
// has gone on, and what is said of the ones that are no game to show.
import 'dart:async';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/request_result.dart';
import 'package:chess_auto_prep/app/window_input.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';
import '../support/viewer_fixture.dart';
import '../support/window_fixture.dart';

final class _Clipboard implements WindowInput {
  String text = 'https://lichess.org/AbCd1234';

  @override
  Future<String?> clipboard() async => text;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Clipboard input;
  late WindowFixture w;
  setUp(() async {
    input = _Clipboard();
    w = WindowFixture(input: input);
    final file = collectionRef('games');
    w.store.documents[file] = Opened(
      threeGameFile,
      scriptedRevision(threeGameFile),
    );
    await w.requests.openFile(file);
  });
  tearDown(() => w.dispose());

  /// A paste whose answer comes only after [meanwhile].
  Future<void> late(void Function() meanwhile) async {
    final gate = Completer<void>();
    w.lichess.holdGame = gate.future;
    final pasting = w.requests.analysis.paste();
    await pumpEventQueue();
    expect(w.requests.status.text, startsWith('Getting that game'));
    meanwhile();
    await pumpEventQueue();
    gate.complete();
    await pasting;
  }

  test('an answer after another game was opened leaves it up', () async {
    await late(() => w.session.showGame(1));
    expect(w.session.isScratch, isFalse);
    expect(w.session.game, 1);
    expect(w.requests.status.text, isNull);
  });

  test('nor does it end a solitaire begun meanwhile', () async {
    await late(() => w.session.showOnlyTo(const NodePath.root()));
    expect(w.session.isScratch, isFalse);
    expect(w.session.shownTo, const NodePath.root());
  });

  test('nor one played on in', () async {
    w.session.showOnlyTo(const NodePath.root());
    await late(() => w.session.showOnlyTo(NodePath.of(const [0])));
    expect(w.session.isScratch, isFalse);
  });

  test('nor another mode; a failure is then not said either', () async {
    w.lichess.pgn = null;
    await late(() => w.requests.switchTo(Mode.players));
    expect(w.requests.mode, Mode.players);
    expect(w.requests.status.text, isNull);
  });

  test('of two links pasted, the second is the one answered', () async {
    final first = Completer<void>(), second = Completer<void>();
    w.lichess.holdGame = first.future;
    final one = w.requests.analysis.paste();
    await pumpEventQueue();
    w.lichess.holdGame = second.future;
    final two = w.requests.analysis.paste();
    await pumpEventQueue();
    final game = w.lichess.pgn;
    w.lichess.pgn = null;
    first.complete();
    await one;
    expect(w.requests.status.text, startsWith('Getting that game'));
    w.lichess.pgn = game;
    second.complete();
    expect(await two, isA<RequestDone>());
    expect(w.session.isScratch, isTrue);
    expect(w.requests.status.text, isNull);
  });

  test('a request that throws is said like one not answered', () async {
    w.lichess.throwGame = StateError('no keyring');
    await w.requests.analysis.paste();
    expect(w.requests.status.text, startsWith('Could not get that game'));
  });

  test('a game with no moves is said of the game, not the clipboard', () async {
    w.lichess.pgn = '[Event "Aborted"]\n[Result "*"]\n\n*\n';
    await w.requests.analysis.paste();
    expect(
      w.requests.status.text,
      'That Lichess game has no moves that can be read.',
    );
  });

  test('another page of Lichess makes no repertoire and is not asked '
      'for', () async {
    await w.requests.open(kidMain);
    for (final page in ['study/AbCd1234/WxYz5678', 'timeline']) {
      input.text = 'https://lichess.org/$page';
      await w.requests.analysis.paste();
      expect(w.requests.status.text, 'That link is not to a Lichess game.');
    }
    expect(w.lichess.gamesAsked, isEmpty);
    expect(w.store.creates, isEmpty);
    expect(w.session.source, kidMain);
  });
}
