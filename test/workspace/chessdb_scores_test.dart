import 'package:chess_auto_prep/net/remote_queue.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/workspace/search/chessdb_scores.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/session_fixture.dart';

void main() {
  late SessionFixture fixture;
  late SettingsStore settings;
  late List<String> asked;
  late http.Response Function() answer;
  late ChessDbScores scores;

  setUp(() async {
    fixture = await openSession('[Event "x"]\n[Result "*"]\n\n1. e4 e5 *\n');
    settings = SettingsStore();
    asked = [];
    answer = () =>
        http.Response('move:g8f6,score:-20|move:e7e5,score:-31', 200);
    scores = ChessDbScores(
      session: fixture.session,
      settings: settings,
      rest: Duration.zero,
      lookups: RemoteQueue(
        MockClient((request) async {
          asked.add(request.url.queryParameters['board']!);
          return answer();
        }),
      ),
    );
  });

  tearDown(() {
    scores.dispose();
    settings.dispose();
    fixture.dispose();
  });

  Future<void> settle() => pumpEventQueue(times: 50);

  test('asks nothing until a table is up, then once for each position, and '
      'answers from White\'s side', () async {
    fixture.session.cursor.forward();
    await settle();
    expect(asked, isEmpty);
    scores.watch();
    await settle();
    expect(asked, hasLength(1));
    expect(asked.single, contains(' b '));
    // ChessDB speaks for the side to move: Black, a little worse.
    expect(scores.at(fixture.session.cursor.fen), {'g8f6': 20, 'e7e5': 31});
    fixture.session.cursor.forward();
    await settle();
    fixture.session.cursor.back();
    await settle();
    expect(asked, hasLength(2), reason: 'what is known is not asked again');
    scores.unwatch();
    fixture.session.cursor.goTo(fixture.session.cursor.value);
    await settle();
    expect(asked, hasLength(2));
  });

  test(
    'sends nothing with the setting off, and starts once it is on',
    () async {
      Future<void> column({required bool on}) => settings.update(
        settings.value.copyWith(
          expectimax: settings.value.expectimax.copyWith(chessDbColumn: on),
        ),
      );
      await column(on: false);
      scores.watch();
      await settle();
      expect(asked, isEmpty);
      expect(scores.shown, isFalse);
      await column(on: true);
      await settle();
      expect(asked, hasLength(1));
      expect(scores.shown, isTrue);
    },
  );

  test('the column goes once ChessDB refuses, and is tried again when a table '
      'next comes up', () async {
    answer = () => http.Response('', 429);
    scores.watch();
    await settle();
    expect(scores.shown, isFalse);
    fixture.session.cursor.forward();
    await settle();
    expect(asked, hasLength(1));
    scores.unwatch();
    answer = () => http.Response('unknown', 200);
    scores.watch();
    await settle();
    expect(scores.shown, isTrue);
    expect(scores.at(fixture.session.cursor.fen), isEmpty);
  });
}
