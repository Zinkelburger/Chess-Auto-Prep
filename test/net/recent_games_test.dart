import 'dart:async';
import 'dart:convert';

import 'package:chess_auto_prep/chess/players/download_range.dart';
import 'package:chess_auto_prep/chess/tactics/time_class.dart';
import 'package:chess_auto_prep/net/lichess_http.dart';
import 'package:chess_auto_prep/net/recent_games.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/my_games_fixture.dart';

final _asked = <http.Request>[];
final _waited = <Duration>[];

/// A Lichess client answering [answers] in turn, the last one repeated,
/// that records its requests and its waits instead of sleeping.
LichessGamesApi _lichess(
  List<http.Response Function()> answers, {
  String? token,
}) {
  _asked.clear();
  _waited.clear();
  return LichessGamesApi(
    MockClient((request) async {
      _asked.add(request);
      final answer = answers.length > 1 ? answers.removeAt(0) : answers.single;
      return answer();
    }),
    token: () async => token,
    wait: (d) async => _waited.add(d),
  );
}

/// A Lichess client whose export streams as [answer] gives it, on the fake
/// clock of the test, waiting for real (fake) time between attempts.
LichessGamesApi _streaming(
  Future<http.StreamedResponse> Function(http.BaseRequest) answer,
) => LichessGamesApi(
  MockClient.streaming((request, _) => answer(request)),
  token: () async => null,
);

/// Six months of [api]'s games on [clock], with [cancelled] as the cancel
/// check; the answer lands in the returned list once it arrives.
List<GamesFetch> _sixMonths(
  FakeAsync clock,
  LichessGamesApi api, {
  bool Function()? cancelled,
  void Function(String)? progress,
}) {
  final fetched = <GamesFetch>[];
  clock.run(
    (_) => unawaited(
      api
          .range(
            'me',
            const PlayerDownloadRange(months: 6),
            cancelled: cancelled ?? () => false,
            progress: progress ?? (_) {},
          )
          .then(fetched.add),
    ),
  );
  return fetched;
}

/// Moves [clock] on by [time] a second at a time, letting the real event
/// queue run between steps: a stream's cancel and done complete through
/// it, outside the fake zone.
Future<void> _elapse(FakeAsync clock, Duration time) async {
  const step = Duration(seconds: 1);
  for (var gone = Duration.zero; gone < time; gone += step) {
    clock.elapse(step);
    await Future<void>.delayed(Duration.zero);
  }
}

http.Response _pgn(String body) => http.Response.bytes(utf8.encode(body), 200);

const _archives = 'https://api.chess.com/pub/player/me/games';

/// A Chess.com client answering the pages it is given by address, and 404
/// for any other.
ChesscomGamesApi _chesscom(Map<String, http.Response Function()> pages) =>
    ChesscomGamesApi(
      MockClient((request) async {
        final page = pages['${request.url}'];
        if (page == null) return http.Response('', 404);
        expect(request.headers['User-Agent'], appUserAgent);
        return page();
      }),
      wait: (_) async {},
    );

http.Response _archiveList(List<String> months) => http.Response(
  jsonEncode({
    'archives': [for (final m in months) '$_archives/$m'],
  }),
  200,
);

void main() {
  group('Lichess', () {
    test('asks for the newest games of standard chess, with the token as a '
        'bearer, and answers each game', () async {
      final fetched = await _lichess([
        () => _pgn('$scholarsMate\n\n$quietChesscomGame\n'),
      ], token: 'tok').recent('Me', max: 20);

      expect((fetched as GamesFetched).games, [
        scholarsMate,
        quietChesscomGame,
      ]);
      final request = _asked.single;
      expect(request.url.path, '/api/games/user/Me');
      expect(request.url.queryParameters['max'], '20');
      expect(request.url.queryParameters['perfType'], contains('blitz'));
      expect(request.headers['Authorization'], 'Bearer tok');
      expect(request.headers['Accept'], 'application/x-chess-pgn');
      expect(request.headers['User-Agent'], appUserAgent);
    });

    test('since a day, every game of the time controls asked for, those by '
        'post from half a year before', () async {
      final since = DateTime.utc(2026, 8);
      final fetched =
          await _lichess([
            () => _pgn(scholarsMate),
            () => _pgn(quietChesscomGame),
          ]).recent(
            'me',
            since: since,
            speeds: {GameSpeed.rapid, GameSpeed.classical},
          );
      expect((fetched as GamesFetched).games, [
        scholarsMate,
        quietChesscomGame,
      ]);
      expect(fetched.unread, isEmpty);
      final [live, byPost] = [
        for (final request in _asked) request.url.queryParameters,
      ];
      expect(live['since'], '${since.millisecondsSinceEpoch}');
      expect(live['perfType']!.split(',').toSet(), {'rapid', 'classical'});
      expect(live.containsKey('max'), isFalse);
      expect(byPost['perfType'], 'correspondence');
      expect(
        int.parse(byPost['since']!),
        since.subtract(const Duration(days: 180)).millisecondsSinceEpoch,
      );
    });

    test('no token, no Authorization header', () async {
      await _lichess([() => _pgn('')]).recent('me', max: 1);
      expect(_asked.single.headers.containsKey('Authorization'), isFalse);
    });

    test('a refused token is dropped and the export asked for again', () async {
      final fetched = await _lichess([
        () => http.Response('{"error":"No such token"}', 401),
        () => _pgn(scholarsMate),
      ], token: 'stale').recent('me', max: 20);

      expect((fetched as GamesFetched).games, [scholarsMate]);
      expect(_asked, hasLength(2));
      expect(_asked.first.headers['Authorization'], 'Bearer stale');
      expect(_asked.last.headers.containsKey('Authorization'), isFalse);
      expect(_waited, isEmpty);
    });

    test('a token refused after a 429 wait is dropped too', () async {
      final fetched = await _lichess([
        () => http.Response('', 429),
        () => http.Response('', 401),
        () => _pgn(scholarsMate),
      ], token: 'stale').recent('me', max: 20);

      expect((fetched as GamesFetched).games, [scholarsMate]);
      expect(_asked, hasLength(3));
      expect(_waited, const [Duration(seconds: 60)]);
      expect(_asked[1].headers['Authorization'], 'Bearer stale');
      expect(_asked.last.headers.containsKey('Authorization'), isFalse);
    });

    test('a 401 without the token too fails after one retry', () async {
      final fetched = await _lichess([
        () => http.Response('', 401),
      ], token: 'stale').recent('me', max: 20);

      expect((fetched as GamesNotFetched).problem, GamesProblem.http);
      expect(fetched.status, 401);
      expect(_asked, hasLength(2));
      expect(_waited, isEmpty);
    });

    test('a 401 with no token is not retried', () async {
      final fetched = await _lichess([
        () => http.Response('', 401),
      ]).recent('me', max: 20);

      expect((fetched as GamesNotFetched).status, 401);
      expect(_asked, hasLength(1));
    });
  });

  group('Lichess when it will not answer', () {
    test(
      'a 429 waits a minute, then two, then four, and then gives up',
      () async {
        final fetched = await _lichess([
          () => http.Response('', 429),
        ]).recent('me', max: 20);

        expect(_waited, const [
          Duration(seconds: 60),
          Duration(seconds: 120),
          Duration(seconds: 240),
        ]);
        expect(_asked, hasLength(4));
        expect((fetched as GamesNotFetched).problem, GamesProblem.rateLimited);
      },
    );

    test('a 429 that clears gives the games', () async {
      final fetched = await _lichess([
        () => http.Response('', 429),
        () => _pgn(scholarsMate),
      ]).recent('me', max: 20);

      expect(_waited, const [Duration(seconds: 60)]);
      expect((fetched as GamesFetched).games, [scholarsMate]);
    });

    test('no connection is tried again after two seconds, then is '
        'unreachable', () async {
      final fetched = await _lichess([
        () => throw http.ClientException('offline'),
      ]).recent('me', max: 20);

      expect(_waited, List.filled(3, const Duration(seconds: 2)));
      expect((fetched as GamesNotFetched).problem, GamesProblem.unreachable);
    });

    test('an unknown player is said so', () async {
      final fetched = await _lichess([
        () => http.Response('', 404),
      ]).recent('nobody', max: 20);
      expect((fetched as GamesNotFetched).problem, GamesProblem.noSuchPlayer);
    });
  });

  group('Lichess streaming its export', () {
    test('a long throttled export is read to the end', () async {
      final clock = FakeAsync();
      Stream<List<int>> throttled() async* {
        for (var i = 0; i < 900; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          yield utf8.encode('$scholarsMate\n\n');
        }
      }

      final fetched = _sixMonths(
        clock,
        _streaming((_) async => http.StreamedResponse(throttled(), 200)),
      );
      await _elapse(clock, const Duration(seconds: 91));

      expect((fetched.single as GamesFetched).games, hasLength(900));
    });

    test('games are counted even when a chunk splits a tag', () async {
      final clock = FakeAsync();
      final said = <String>[];
      final text = utf8.encode('$scholarsMate\n\n$scholarsMate\n\n');
      final split = utf8.encode('$scholarsMate\n\n[Ev').length;
      final fetched = _sixMonths(
        clock,
        _streaming(
          (_) async => http.StreamedResponse(
            Stream.fromIterable([text.sublist(0, split), text.sublist(split)]),
            200,
          ),
        ),
        progress: said.add,
      );
      await _elapse(clock, const Duration(seconds: 2));

      expect((fetched.single as GamesFetched).games, hasLength(2));
      expect(said.last, '2 games downloaded');
    });

    test('a game is counted once when a chunk ends on its tag, and only a '
        'chunk with games says how many', () async {
      final clock = FakeAsync();
      final said = <String>[];
      final first = utf8.encode('[Event ');
      final rest = utf8.encode(scholarsMate.substring('[Event '.length));
      final fetched = _sixMonths(
        clock,
        _streaming(
          (_) async =>
              http.StreamedResponse(Stream.fromIterable([first, rest]), 200),
        ),
        progress: said.add,
      );
      await _elapse(clock, const Duration(seconds: 2));

      expect((fetched.single as GamesFetched).games, hasLength(1));
      expect(said, ['1 game downloaded']);
    });

    test('a span of months asks for every game in it; a number of games '
        'asks for that many', () async {
      final api = _lichess([() => _pgn('$scholarsMate\n')]);
      await api.range(
        'me',
        const PlayerDownloadRange(months: 3),
        cancelled: () => false,
        progress: (_) {},
      );
      expect(_asked.single.url.queryParameters.containsKey('max'), isFalse);
      await api.range(
        'me',
        const PlayerDownloadRange(max: 50),
        cancelled: () => false,
        progress: (_) {},
      );
      expect(_asked.last.url.queryParameters['max'], '50');
    });

    test('cancel while the export is quiet aborts it promptly', () async {
      final clock = FakeAsync();
      var cancel = false, asked = 0, aborted = false;
      final fetched = _sixMonths(
        clock,
        _streaming((request) async {
          asked++;
          // One game, then silence; an abort ends the body as IOClient does.
          final body = StreamController<List<int>>()
            ..add(utf8.encode('$scholarsMate\n\n'));
          unawaited(
            (request as http.Abortable).abortTrigger!.whenComplete(() {
              aborted = true;
              body.addError(http.RequestAbortedException(request.url));
              unawaited(body.close());
            }),
          );
          return http.StreamedResponse(body.stream, 200);
        }),
        cancelled: () => cancel,
      );
      await _elapse(clock, const Duration(seconds: 5));
      expect(fetched, isEmpty);

      cancel = true;
      await _elapse(clock, const Duration(seconds: 2));
      expect(aborted, isTrue);
      expect((fetched.single as GamesFetched).games, isEmpty);

      await _elapse(clock, const Duration(minutes: 2));
      expect(asked, 1);
    });

    test('a stalled export is aborted before it is tried again', () async {
      final clock = FakeAsync();
      final aborted = <bool>[];
      final abortedBeforeNext = <bool>[];
      var open = 0, most = 0;
      final fetched = _sixMonths(
        clock,
        _streaming((request) async {
          abortedBeforeNext.add(aborted.every((a) => a));
          final at = aborted.length;
          aborted.add(false);
          most = ++open > most ? open : most;
          final trigger = request is http.Abortable
              ? request.abortTrigger
              : null;
          if (trigger != null) {
            unawaited(
              trigger.whenComplete(() {
                aborted[at] = true;
                open--;
              }),
            );
          }
          // One game, then silence: the body is never finished.
          final body = StreamController<List<int>>()
            ..add(utf8.encode('$scholarsMate\n\n'));
          addTearDown(() => body.close());
          return http.StreamedResponse(body.stream, 200);
        }),
      );
      await _elapse(clock, const Duration(minutes: 10));

      expect(aborted, hasLength(4));
      expect(abortedBeforeNext, everyElement(isTrue));
      expect(most, 1);
      expect(
        (fetched.single as GamesNotFetched).problem,
        GamesProblem.unreachable,
      );
    });

    test('an export that keeps breaking off keeps the whole games it sent, '
        'and says older ones were not read', () async {
      final clock = FakeAsync();
      final newer = scholarsMate.replaceFirst('AbCd1234', 'Newer123');
      final fetched = _sixMonths(
        clock,
        _streaming((_) async {
          // Two whole games and the start of a third, then silence.
          final body = StreamController<List<int>>()
            ..add(utf8.encode('$newer\n\n$scholarsMate\n\n[Event "Cut'));
          addTearDown(() => body.close());
          return http.StreamedResponse(body.stream, 200);
        }),
      );
      await _elapse(clock, const Duration(minutes: 10));

      final kept = fetched.single as GamesFetched;
      expect(kept.games, hasLength(2));
      expect(kept.games.first, contains('Newer123'));
      expect(kept.complete, isFalse);
      expect(kept.unread, ['games older than the newest 2']);
    });

    test('cancel during a 429 backoff returns promptly', () async {
      final clock = FakeAsync();
      var cancel = false, asked = 0;
      final fetched = _sixMonths(
        clock,
        _streaming((_) async {
          asked++;
          return http.StreamedResponse(const Stream.empty(), 429);
        }),
        cancelled: () => cancel,
      );
      await _elapse(clock, const Duration(seconds: 10));
      expect(fetched, isEmpty);

      cancel = true;
      await _elapse(clock, const Duration(seconds: 1));
      expect((fetched.single as GamesFetched).games, isEmpty);

      await _elapse(clock, const Duration(minutes: 10));
      expect(asked, 1);
    });
  });

  group('Chess.com', () {
    test('walks the months from the newest, each month newest first, and '
        'stops at enough games', () async {
      final older = scholarsMate.replaceFirst('AbCd1234', 'Older123');
      final fetched = await _chesscom({
        '$_archives/archives': () => _archiveList(['2026/07', '2026/08']),
        '$_archives/2026/08/pgn': () =>
            http.Response([scholarsMate, quietChesscomGame].join('\n\n'), 200),
        '$_archives/2026/07/pgn': () => http.Response(older, 200),
      }).recent('Me', max: 2);

      expect((fetched as GamesFetched).games, [
        quietChesscomGame,
        scholarsMate,
      ]);
    });

    test('a number of games asked for is as many as come back', () async {
      final fetched =
          await _chesscom({
            '$_archives/archives': () => _archiveList(['2026/08']),
            '$_archives/2026/08/pgn': () => http.Response(
              [scholarsMate, quietChesscomGame].join('\n\n'),
              200,
            ),
          }).range(
            'Me',
            const PlayerDownloadRange(max: 1),
            cancelled: () => false,
            progress: (_) {},
          );
      expect((fetched as GamesFetched).games, hasLength(1));
    });

    test('since a day, whole months from that one on, of the time controls '
        'asked for, and the month it could not read by name', () async {
      String game(String day, String control) =>
          '[Event "Live"]\n[Site "Chess.com"]\n[Date "$day"]\n[White "me"]\n[Black "x"]\n'
          '[Result "1-0"]\n[TimeControl "$control"]\n\n1. e4 1-0';
      final asked = <String>[];
      http.Response Function() month(String name, List<String> games) => () {
        asked.add(name);
        return _pgn(games.join('\n\n'));
      };
      final fetched = await _chesscom({
        '$_archives/archives': () =>
            _archiveList(['2026/06', '2026/07', '2026/08', '2026/09']),
        '$_archives/2026/06/pgn': month('06', [game('2026.06.30', '600')]),
        '$_archives/2026/07/pgn': month('07', [
          game('2026.07.02', '600'),
          game('2026.07.03', '60'),
        ]),
        '$_archives/2026/08/pgn': () => http.Response('', 500),
        '$_archives/2026/09/pgn': month('09', [game('2026.09.01', '600')]),
      }).recent('me', since: DateTime(2026, 7, 20), speeds: {GameSpeed.rapid});
      expect((fetched as GamesFetched).games, [
        game('2026.09.01', '600'),
        game('2026.07.02', '600'),
      ]);
      expect(fetched.unread, ['2026-08']);
      expect(asked, isNot(contains('06')));
    });

    test('a span of months stops at the first month before it', () async {
      final now = DateTime.now();
      final thisMonth = '${now.year}/${now.month.toString().padLeft(2, '0')}';
      final asked = <String>[];
      http.Response Function() page(String month, String body) => () {
        asked.add(month);
        return http.Response(body, 200);
      };
      final said = <String>[];
      await _chesscom({
        '$_archives/archives': () => _archiveList(['2000/01', thisMonth]),
        '$_archives/$thisMonth/pgn': page(thisMonth, ''),
        '$_archives/2000/01/pgn': page('2000/01', ''),
      }).range(
        'Me',
        const PlayerDownloadRange(months: 1),
        cancelled: () => false,
        progress: said.add,
      );
      expect(asked, [thisMonth]);
      expect(said.single, endsWith('${now.year}-${now.month}'));
    });

    test('an unknown player is said so', () async {
      final fetched = await _chesscom({}).recent('Me', max: 2);
      expect((fetched as GamesNotFetched).problem, GamesProblem.noSuchPlayer);
    });

    test('a month that cannot be fetched fails the download', () async {
      final fetched = await _chesscom({
        '$_archives/archives': () => _archiveList(['2026/08']),
        '$_archives/2026/08/pgn': () => throw http.ClientException('offline'),
      }).recent('me', max: 2);
      expect((fetched as GamesNotFetched).problem, GamesProblem.unreachable);
    });

    test('a month that cannot be fetched leaves the other months standing, '
        'and is named', () async {
      final older = scholarsMate.replaceFirst('AbCd1234', 'Older123');
      var tries = 0;
      final fetched = await _chesscom({
        '$_archives/archives': () =>
            _archiveList(['2026/07', '2026/08', '2026/09']),
        '$_archives/2026/09/pgn': () => http.Response(scholarsMate, 200),
        '$_archives/2026/08/pgn': () {
          tries++;
          throw http.ClientException('offline');
        },
        '$_archives/2026/07/pgn': () => http.Response(older, 200),
      }).recent('me', max: 10);
      expect(tries, 2);
      fetched as GamesFetched;
      expect(fetched.games, [scholarsMate, older]);
      expect(fetched.unread, ['2026-08']);
      expect(fetched.complete, isFalse);
    });

    test('an archive list that is not one is unreadable, not empty', () {
      expect(archivesNewestFirst('nonsense'), isNull);
      expect(archivesNewestFirst('{"code":0}'), isNull);
      expect(archivesNewestFirst('{"archives": []}'), isEmpty);
      // An entry that is no address is still a month, and counts as unread.
      expect(archivesNewestFirst('{"archives": ["a", 3, "b"]}'), [
        'b',
        '3',
        'a',
      ]);
    });

    test('an unreadable archive list fails the download', () async {
      final fetched = await _chesscom({
        '$_archives/archives': () => http.Response('<html>', 200),
      }).recent('me', max: 2);
      expect((fetched as GamesNotFetched).problem, GamesProblem.http);
      expect(fetched.status, 200);
    });
  });
}
