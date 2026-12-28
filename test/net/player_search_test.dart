// Looking a player up at US Chess and FIDE: what is asked and what is told
// of the user (nothing), a number asked for by itself, and one source that
// fails or is slow never hiding the other.
import 'dart:async';
import 'dart:convert';

import 'package:chess_auto_prep/chess/players/found_player.dart';
import 'package:chess_auto_prep/net/lichess_http.dart';
import 'package:chess_auto_prep/net/player_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _member = {
  'id': '12641216',
  'firstName': 'HIKARU',
  'lastName': 'NAKAMURA',
  'stateRep': 'NY',
  'fideId': '2016192',
  'fideTitle': 'G',
  'ratings': [
    {'ratingSystem': 'Q', 'rating': 2713},
    {'ratingSystem': 'R', 'rating': 2846},
  ],
};
const _fide = {
  'id': 2016192,
  'name': 'Nakamura, Hikaru',
  'federation': 'USA',
  'year': 1987,
  'title': 'GM',
  'standard': 2792,
};

http.Response _json(Object? body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

void main() {
  final asked = <http.Request>[];
  setUp(asked.clear);

  PlayerSearch search({
    required FutureOr<http.Response> Function() usChess,
    required FutureOr<http.Response> Function() fide,
  }) => PlayerSearch(
    MockClient((request) async {
      asked.add(request);
      return request.url.host == 'lichess.org' ? fide() : usChess();
    }),
    timeout: const Duration(milliseconds: 200),
    grace: const Duration(milliseconds: 40),
  );

  Object members() => {
    'items': [_member],
  };

  test('asks both for a name and answers with one person', () async {
    final found = await search(
      usChess: () => _json(members()),
      fide: () => _json([_fide]),
    ).find(' Hikaru Nakamura ').toList();
    final (:players, :unreached) = found.single;
    expect(unreached, isEmpty);
    expect(players.single.name, 'Hikaru Nakamura');
    expect(players.single.title, 'GM');
    expect(players.single.rating, 2846);
    expect(players.single.facts, 'US Chess 12641216 · FIDE 2016192 · NY');

    final usChess = asked.singleWhere((r) => r.url.host != 'lichess.org').url;
    expect(usChess.host, 'ratings-api.uschess.org');
    expect(usChess.path, '/api/v1/members');
    expect(usChess.queryParameters['Fuzzy'], 'Hikaru Nakamura');
    final fide = asked.singleWhere((r) => r.url.host == 'lichess.org').url;
    expect(fide.path, '/api/fide/player');
    expect(fide.queryParameters, {'q': 'Hikaru Nakamura'});
    for (final request in asked) {
      expect(request.headers['User-Agent'], appUserAgent);
      expect(request.headers.keys, isNot(contains('Authorization')));
    }
  });

  test('a number is asked for by itself, of US Chess only when it is as long '
      'as theirs', () async {
    final by = search(
      usChess: () => _json(_member),
      fide: () => http.Response('', 404),
    );
    final eight = await by.find('12641216').last;
    expect(eight.players.single.name, 'Hikaru Nakamura');
    expect(eight.unreached, isEmpty);
    expect(asked.map((r) => r.url.path).toSet(), {
      '/api/v1/members/12641216',
      '/api/fide/player/12641216',
    });
    asked.clear();
    final seven = await by.find('2016192').last;
    expect(seven.players, isEmpty);
    expect(asked.map((r) => r.url.path), ['/api/fide/player/2016192']);
  });

  test('one that fails is named and never hides the other', () async {
    final failures = <FutureOr<http.Response> Function()>[
      () => http.Response('busy', 503),
      () => http.Response('<html>', 200),
      () => throw http.ClientException('no network'),
      () => Completer<http.Response>().future,
    ];
    for (final fails in failures) {
      final noFide = await search(
        usChess: () => _json(members()),
        fide: fails,
      ).find('nakamura').last;
      expect(noFide.players.single.usChessId, '12641216');
      expect(noFide.unreached, ['FIDE']);
      final noMembers = await search(
        usChess: fails,
        fide: () => _json([_fide]),
      ).find('nakamura').last;
      expect(noMembers.players.single.rating, 2792);
      expect(noMembers.unreached, ['US Chess']);
    }
  });

  test('a slow one is not waited for, and joins when it comes', () async {
    final slow = Completer<http.Response>();
    final answers = <PlayersFound>[];
    final done =
        search(
          usChess: () => _json(members()),
          fide: () => slow.future,
        ).find('nakamura').forEach((found) {
          answers.add(found);
          if (!slow.isCompleted) slow.complete(_json([_fide]));
        });
    await done;
    expect(answers, hasLength(2));
    expect(answers.first.players.single.fideRating, isNull);
    expect(answers.last.players.single.fideRating, 2792);
  });

  test('a row that cannot be read costs only itself', () async {
    final found = await search(
      usChess: () => _json({
        'items': [
          7,
          {'id': 5},
          {'id': 'x', 'firstName': 'A'},
          _member,
        ],
      }),
      fide: () => _json([
        {'id': 'none', 'name': 'Nakamura'},
        {'id': 4, 'name': 9},
      ]),
    ).find('nakamura').last;
    expect(found.players.single.name, 'Hikaru Nakamura');
    expect(found.unreached, isEmpty);
  });
}
