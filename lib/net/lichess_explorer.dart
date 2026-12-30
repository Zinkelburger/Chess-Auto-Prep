import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../chess/explorer_answer.dart';
import '../chess/explorer_choice.dart';
import '../chess/fen.dart';
import '../chess/pgn/game_text.dart' show splitChapterText;
import '../diagnostics/log.dart';
import 'lichess_http.dart';

/// The Lichess opening explorer: the masters database and the Lichess
/// players' database, one request per position, and the PGN of a game
/// either one names.
///
/// The request policy: at least 100 ms between requests, a request
/// that dies on the way is tried three times, and a 429 shuts the door for
/// a minute, then two, then four, so the position after it is answered as
/// rate-limited at once rather than by another request Lichess would
/// refuse. The door opens again on the first answer that comes through.

/// What one position is asked about.
final class ExplorerQuery {
  const ExplorerQuery(this.fen, this.choice);

  final Fen fen;
  final ExplorerChoice choice;

  bool get masters => choice.source == ExplorerSource.masters;
}

sealed class ExplorerFetch {
  const ExplorerFetch();
}

final class ExplorerFetched extends ExplorerFetch {
  const ExplorerFetched(this.answer);

  final ExplorerAnswer answer;
}

/// Why the answer did not arrive. The sentence is what the tab shows.
enum ExplorerProblem {
  unreachable('Could not reach the Lichess database — it needs a connection.'),
  rateLimited('Lichess is rate-limiting requests.'),
  rejected(
    'Log in to Lichess to use the opening explorer. '
    'If you were already logged in, your session may have expired.',
  ),
  http('Lichess could not answer.');

  const ExplorerProblem(this.sentence);

  final String sentence;
}

final class ExplorerNotFetched extends ExplorerFetch {
  const ExplorerNotFetched(this.problem, {this.status});

  final ExplorerProblem problem;

  /// The HTTP status, when the problem was one.
  final int? status;

  String get sentence => status == null
      ? problem.sentence
      : '${problem.sentence} It answered HTTP $status.';
}

/// The network is a real boundary: [LichessExplorerApi] in the app, a
/// scripted one in tests, which never reach it.
abstract interface class LichessExplorer {
  Future<ExplorerFetch> fetch(ExplorerQuery query);

  /// The PGN of the game [id] names, or null when it cannot be fetched.
  Future<String?> gamePgn(String id, {required bool masters});
}

/// How long one request may take before it counts as not arriving.
const explorerTimeout = Duration(seconds: 15);

/// The least time between two requests to Lichess.
const explorerMinimumGap = Duration(milliseconds: 100);

/// How long the door stays shut after a 429: this, then double, then double
/// again, until an answer comes through.
const explorerBackoff = Duration(seconds: 60);
const explorerBackoffMost = Duration(seconds: 240);

/// How many times a request that throws is tried.
const explorerAttempts = 3;

const _explorerHost = 'explorer.lichess.org';
const _siteHost = 'lichess.org';

final class LichessExplorerApi implements LichessExplorer {
  LichessExplorerApi(
    this._client, {
    required this._token,
    this._now = DateTime.now,
    this._wait = _sleep,
  });

  final http.Client _client;

  /// The user's Lichess token, read at the call and never logged.
  final Future<String?> Function() _token;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _wait;

  DateTime? _lastRequest;

  /// The turn of the request asked for last; the next one's comes after it.
  Future<void> _turns = Future.value();
  DateTime? _shutUntil;
  Duration _backoff = explorerBackoff;

  static Future<void> _sleep(Duration d) => Future<void>.delayed(d);

  @override
  Future<ExplorerFetch> fetch(ExplorerQuery query) async {
    if (_shut) return const ExplorerNotFetched(ExplorerProblem.rateLimited);
    final response = await _get(_url(query), 'ask the explorer');
    if (response == null) {
      return ExplorerNotFetched(
        _shut ? ExplorerProblem.rateLimited : ExplorerProblem.unreachable,
      );
    }
    if (response.statusCode == 429) {
      _shutTheDoor();
      return const ExplorerNotFetched(ExplorerProblem.rateLimited);
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      log.w('ask the explorer', 'HTTP ${response.statusCode}');
      return const ExplorerNotFetched(ExplorerProblem.rejected);
    }
    if (response.statusCode != 200) {
      log.w('ask the explorer', 'HTTP ${response.statusCode}');
      return ExplorerNotFetched(
        ExplorerProblem.http,
        status: response.statusCode,
      );
    }
    _backoff = explorerBackoff;
    try {
      return ExplorerFetched(
        parseExplorerAnswer(
          // JSON is UTF-8 whatever the headers say or leave out.
          utf8.decode(response.bodyBytes, allowMalformed: true),
        ),
      );
    } on FormatException catch (error) {
      log.w('read the explorer answer', error.runtimeType);
      return const ExplorerNotFetched(ExplorerProblem.http);
    }
  }

  @override
  Future<String?> gamePgn(String id, {required bool masters}) async {
    if (_shut) return null;
    final safe = Uri.encodeComponent(id);
    final url = masters
        ? Uri.https(_explorerHost, '/masters/pgn/$safe')
        : Uri.https(_siteHost, '/game/export/$safe', {
            'evals': '0',
            'clocks': '0',
            'literate': '0',
          });
    final response = await _get(
      url,
      'fetch the game $id',
      accept: 'application/x-chess-pgn',
    );
    if (response == null) return null;
    if (response.statusCode == 429) _shutTheDoor();
    if (response.statusCode != 200) {
      log.w('fetch the game $id', 'HTTP ${response.statusCode}');
      return null;
    }
    final pgn = const Utf8Decoder(
      allowMalformed: true,
    ).convert(response.bodyBytes).trim();
    if (splitChapterText(pgn).games.isEmpty) {
      log.w('fetch the game $id', 'the answer is not a game');
      return null;
    }
    return pgn;
  }

  bool get _shut {
    final until = _shutUntil;
    return until != null && _now().isBefore(until);
  }

  void _shutTheDoor() {
    log.w(
      'ask the explorer',
      'HTTP 429; not asking for ${_backoff.inSeconds} s',
    );
    _shutUntil = _now().add(_backoff);
    if (_backoff < explorerBackoffMost) _backoff *= 2;
  }

  /// One request, [explorerAttempts] times over when it throws, never
  /// sooner than [explorerMinimumGap] after the last. Null when every
  /// attempt threw, or the door was shut before one could go out.
  Future<http.Response?> _get(Uri url, String action, {String? accept}) async {
    final headers = lichessHeaders(token: await _token(), accept: accept);
    for (var attempt = 1; attempt <= explorerAttempts; attempt++) {
      await (_turns = _turns.then((_) => _keepTheGap()));
      if (_shut) return null;
      try {
        return await _client
            .get(url, headers: headers)
            .timeout(explorerTimeout);
      } on Object catch (error) {
        log.w('$action (attempt $attempt)', error.runtimeType);
      }
    }
    return null;
  }

  /// Waits until a request may go out. In turn: two waiting at once would
  /// count from the same last request and go out together.
  Future<void> _keepTheGap() async {
    final last = _lastRequest;
    if (last != null) {
      final since = _now().difference(last);
      if (since < explorerMinimumGap) await _wait(explorerMinimumGap - since);
    }
    _lastRequest = _now();
  }

  /// Masters lists up to 15 games; the players' database lists four top
  /// and four recent, as lila does.
  static Uri _url(ExplorerQuery query) => query.masters
      ? Uri.https(_explorerHost, '/masters', {
          'fen': query.fen.value,
          'topGames': '15',
        })
      : Uri.https(_explorerHost, '/lichess', {
          'variant': 'standard',
          'speeds': query.choice.speedsInOrder.map((s) => s.name).join(','),
          'ratings': query.choice.ratingsInOrder.join(','),
          'topGames': '4',
          'recentGames': '4',
          'fen': query.fen.value,
        });
}

/// The explorer's JSON as an answer. Throws [FormatException] when the text
/// is not the shape the API sends.
ExplorerAnswer parseExplorerAnswer(String body) {
  final data = jsonDecode(body);
  if (data is! Map<String, Object?>) {
    throw const FormatException('the explorer answer is not an object');
  }
  final rows = data['moves'];
  if (data.containsKey('error') || rows is! List) {
    throw const FormatException('the explorer did not return a move list');
  }
  int? count(Map<String, Object?> map, String key) => switch (map[key]) {
    final int n when n >= 0 => n,
    null => 0,
    _ => null,
  };
  final moves = <ExplorerMove>[];
  for (final row in rows) {
    if (row case {
      'uci': final String uci,
      'san': final String san,
    } when uci.isNotEmpty && san.isNotEmpty && row is Map<String, Object?>) {
      final white = count(row, 'white');
      final draws = count(row, 'draws');
      final black = count(row, 'black');
      if (white == null || draws == null || black == null) continue;
      moves.add(
        ExplorerMove(
          uci: uci,
          san: san,
          white: white,
          draws: draws,
          black: black,
        ),
      );
    }
  }
  if (rows.isNotEmpty && moves.isEmpty) {
    throw const FormatException('the explorer returned no readable moves');
  }
  moves.sort((a, b) => b.games.compareTo(a.games));
  final seen = <String>{};
  final games = [
    for (final game in [
      ..._maps(data['topGames']),
      ..._maps(data['recentGames']),
    ])
      if (game['id'] case final String id when id.isNotEmpty && seen.add(id))
        _game(id, game),
  ];
  return ExplorerAnswer(
    moves: moves,
    games: games,
    white: data['white'] == null ? null : count(data, 'white'),
    draws: data['draws'] == null ? null : count(data, 'draws'),
    black: data['black'] == null ? null : count(data, 'black'),
  );
}

List<Map<String, Object?>> _maps(Object? list) => [
  if (list is List)
    for (final item in list)
      if (item is Map<String, Object?>) item,
];

/// One listed game; the caller leaves out one with no [id], which nothing
/// could open.
ExplorerGame _game(String id, Map<String, Object?> game) {
  final white = game['white'];
  final black = game['black'];
  String name(Object? player) => switch (player) {
    {'name': final String name} => name,
    _ => '?',
  };
  int? rating(Object? player) =>
      player is Map<String, Object?> && player['rating'] is int
      ? player['rating'] as int
      : null;
  return ExplorerGame(
    id: id,
    white: name(white),
    black: name(black),
    whiteElo: rating(white),
    blackElo: rating(black),
    result: switch (game['winner']) {
      'white' => '1-0',
      'black' => '0-1',
      null => game.containsKey('winner') ? '1/2-1/2' : '*',
      _ => '*',
    },
    year: game['year'] is int ? game['year'] as int : null,
  );
}
