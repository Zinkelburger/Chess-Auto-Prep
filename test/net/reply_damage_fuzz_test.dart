// Laws every network client keeps whatever comes back: no exception, a page
// or a refusal in the data's place is a failure and never "nothing there",
// what is good beside a damaged part is kept as it was sent, a request is
// tried a bounded number of times, and neither the token nor the account's
// name reaches the log.
import 'dart:convert';

import 'package:chess_auto_prep/chess/explorer_choice.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/chess/generation/evaluation_source.dart';
import 'package:chess_auto_prep/chess/generation/sources.dart';
import 'package:chess_auto_prep/chess/players/download_range.dart';
import 'package:chess_auto_prep/chess/players/found_player.dart';
import 'package:chess_auto_prep/diagnostics/log.dart';
import 'package:chess_auto_prep/net/chessdb_moves.dart';
import 'package:chess_auto_prep/net/github_releases.dart';
import 'package:chess_auto_prep/net/lichess_explorer.dart';
import 'package:chess_auto_prep/net/lichess_login.dart';
import 'package:chess_auto_prep/net/lichess_studies.dart';
import 'package:chess_auto_prep/net/lichess_study_writes.dart';
import 'package:chess_auto_prep/net/player_ratings.dart';
import 'package:chess_auto_prep/net/player_search.dart';
import 'package:chess_auto_prep/net/recent_games.dart';
import 'package:chess_auto_prep/net/remote_queue.dart';
import 'package:chess_auto_prep/net/search_evaluator.dart';
import 'package:dartchess/dartchess.dart' show Chess, Position, Side;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/gen/json_gen.dart';
import '../support/gen/reply_gen.dart';
import '../support/props.dart';

const _token = 'lip_neverInTheLog';
const _name = 'SecretTester';

/// One damaged reply, and the seed for anything else a case decides.
typedef _Case = ({Reply reply, int seed});

Generator<_Case> _failing(String good) =>
    Generator((r) => (reply: noAnswer(r, good), seed: r.nextInt(1 << 30)));

/// [good] with one value under [part] damaged, as JSON again.
typedef _Row = ({Object? json, int row, int seed});

final _logged = <String>[];

void _expectQuiet() {
  final said = _logged.join('\n').toLowerCase();
  expect(said, isNot(contains(_token.toLowerCase())));
  expect(said, isNot(contains(_name.toLowerCase())));
}

Future<String?> _signedIn() async => _token;

// ---------------------------------------------------------------- explorer

const _explorer = {
  'white': 60,
  'draws': 30,
  'black': 10,
  'moves': [
    {'uci': 'e2e4', 'san': 'e4', 'white': 30, 'draws': 15, 'black': 5},
    {'uci': 'd2d4', 'san': 'd4', 'white': 20, 'draws': 10, 'black': 3},
    {'uci': 'g1f3', 'san': 'Nf3', 'white': 10, 'draws': 5, 'black': 2},
  ],
  'topGames': [
    {
      'id': 'AbCd1234',
      'winner': 'white',
      'white': {'name': 'Rival, A', 'rating': 2700},
      'black': {'name': 'Rival, B', 'rating': 2690},
      'year': 2024,
    },
    {
      'id': 'EfGh5678',
      'winner': null,
      'white': {'name': 'Rival, C', 'rating': 2600},
      'black': {'name': 'Rival, D', 'rating': 2590},
      'year': 2023,
    },
  ],
  'recentGames': <Object?>[],
};

LichessExplorerApi _api(Reply reply, List<http.BaseRequest> asked) =>
    LichessExplorerApi(
      replying((_) => reply, asked: asked),
      token: _signedIn,
      wait: (_) async {},
    );

const _start = ExplorerQuery(Fen.initial, ExplorerChoice.defaults);

/// The name [game] gives its [side]'s player, or `?` where that is no text.
String _nameSent(Object? game, String side) => switch ((game! as Map)[side]) {
  {'name': final String name} => name,
  _ => '?',
};

/// [json] with the row at [list]`[row]` damaged somewhere, or replaced.
Object? _damagedRow(Object? json, String list, int row, Rand rand) => atPath(
  json,
  [list, row],
  (value) => rand.chance(25)
      ? rand.pick(oddNumbers)
      : rand.chance(50)
      ? atPath(value, [
          rand.pick((value! as Map<String, Object?>).keys.toList()),
        ], (_) => rand.pick(oddNumbers))
      : mutateJson(value, rand).json,
);

// ----------------------------------------------------------------- ChessDB

const _queryAll =
    'move:e2e4,score:32,rank:2,note:! (20-10),winrate:52.10|'
    'move:d2d4,score:25,rank:2,note:! (20-02),winrate:51.70|'
    'move:g1f3,score:-7,rank:1,note:* (20-00),winrate:49.00';
const _dbMoves = [
  (uci: 'e2e4', cp: 32),
  (uci: 'd2d4', cp: 25),
  (uci: 'g1f3', cp: -7),
];

// --------------------------------------------------------------- evaluator

final class _Local implements PositionEvaluator {
  int asked = 0;

  @override
  Future<EvaluationResult> evaluate(Position position) async {
    asked++;
    return const Evaluated(Eval(11), depth: 9);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ------------------------------------------------------------------- games

String _game(int n) =>
    '[Event "Rated blitz game"]\n'
    '[Site "https://lichess.org/Game000$n"]\n'
    '[Date "2026.09.0$n"]\n'
    '[White "$_name"]\n[Black "Rival"]\n[Result "1-0"]\n\n'
    '1. e4 e5 $n. Nf3 1-0';
final _pgnGame = _game(1);
const _player = 'https://api.chess.com/pub/player/secrettester/games';

/// The months Chess.com lists, oldest first, one game each.
const _months = ['2026/07', '2026/08', '2026/09'];

// ----------------------------------------------------------------- studies

bool _blankOrJson(String body) {
  try {
    if (body.trim().isEmpty) return true;
    final json = jsonDecode(body);
    return json is Map && json['error'] == null;
  } on FormatException {
    return false;
  }
}

const _link = LichessStudyLink(studyId: 'abcdefgh');

// ----------------------------------------------------------------- ratings

const _member = {
  'id': '12345678',
  'firstName': 'Alex',
  'lastName': 'Example',
  'ratings': [
    {'ratingSystem': 'Q', 'rating': 1500},
    {'ratingSystem': 'R', 'rating': 1650},
  ],
};

// ---------------------------------------------------------------- releases

const _release = {
  'tag_name': 'v9.8.7',
  'draft': false,
  'prerelease': false,
  'assets': [
    {
      'name': 'one.zip',
      'browser_download_url': 'https://github.com/x/one.zip',
      'size': 100,
      'digest': 'sha256:00',
      'state': 'uploaded',
    },
    {
      'name': 'two.zip',
      'browser_download_url': 'https://github.com/x/two.zip',
      'size': 200,
      'digest': 'sha256:11',
      'state': 'uploaded',
    },
  ],
};

void main() {
  void sink(LogEntry entry) => _logged.add(entry.line);
  setUp(() {
    _logged.clear();
    log.install(sink);
  });
  tearDown(() => log.remove(sink));

  group('the explorer', () {
    forAllAsync(
      'answers no data as a failure, and asks a bounded number of '
      'times',
      _failing(jsonEncode(_explorer)),
      (c) async {
        final asked = <http.BaseRequest>[];
        final api = _api(c.reply, asked);
        expect(await api.fetch(_start), isA<ExplorerNotFetched>());
        expect(asked.length, lessThanOrEqualTo(explorerAttempts));
        if (c.reply.status == 429 && c.reply.arrives) {
          asked.clear();
          expect(await api.fetch(_start), isA<ExplorerNotFetched>());
          expect(asked, isEmpty, reason: 'the door is shut');
        }
        _expectQuiet();
      },
    );

    forAllAsync(
      'keeps every move beside a damaged one as it was sent',
      Generator<_Row>((r) {
        final row = r.nextInt(3);
        return (
          json: _damagedRow(_explorer, 'moves', row, r),
          row: row,
          seed: r.nextInt(1 << 30),
        );
      }),
      (c) async {
        final reply = Reply.text('a row', jsonEncode(c.json));
        final read = await _api(reply, []).fetch(_start);
        final answer = (read as ExplorerFetched).answer;
        for (final (i, move) in (_explorer['moves']! as List).indexed) {
          if (i == c.row) continue;
          final good = move as Map<String, Object?>;
          final kept = answer.moves.where(
            (m) =>
                m.uci == good['uci'] &&
                m.san == good['san'] &&
                m.white == good['white'] &&
                m.draws == good['draws'] &&
                m.black == good['black'],
          );
          expect(kept, isNotEmpty, reason: '${good['san']}');
        }
        for (final move in answer.moves) {
          expect([
            move.white,
            move.draws,
            move.black,
          ], everyElement(isNonNegative));
        }
        expect(answer.games.map((g) => g.id), ['AbCd1234', 'EfGh5678']);
      },
    );

    forAllAsync(
      'keeps every game beside a damaged one, and lists none it '
      'cannot open',
      Generator<_Row>((r) {
        final row = r.nextInt(2);
        return (
          json: _damagedRow(_explorer, 'topGames', row, r),
          row: row,
          seed: 0,
        );
      }),
      (c) async {
        final reply = Reply.text('a game', jsonEncode(c.json));
        final read = await _api(reply, []).fetch(_start);
        final answer = (read as ExplorerFetched).answer;
        expect(answer.moves, hasLength(3));
        expect(
          answer.games.map((g) => g.id),
          contains(const ['AbCd1234', 'EfGh5678'][1 - c.row]),
        );
        for (final game in answer.games) {
          expect(game.id, isNotEmpty);
          final sent = (c.json! as Map)['topGames'] as List;
          final row = sent.firstWhere((g) => g is Map && g['id'] == game.id);
          expect(game.white, _nameSent(row, 'white'));
          expect(game.black, _nameSent(row, 'black'));
        }
      },
    );

    forAllAsync(
      'never throws on any other damage',
      Generator<_Row>((r) {
        final json = mutateJson(_explorer, r).json;
        return (json: json, row: 0, seed: r.nextInt(1 << 30));
      }),
      (c) async {
        final reply = Reply(
          'json',
          utf8.encode(jsonEncode(c.json)),
          headers: contentTypes(Rand(c.seed)),
        );
        await _api(reply, []).fetch(_start);
      },
    );

    forAllAsync(
      'a game that did not come is no game',
      _failing('$_pgnGame\n'),
      (c) async {
        final asked = <http.BaseRequest>[];
        final pgn = await _api(
          c.reply,
          asked,
        ).gamePgn('AbCd1234', masters: true);
        expect(pgn, isNull);
        expect(asked.length, lessThanOrEqualTo(explorerAttempts));
      },
    );
  });
  group('ChessDB', () {
    forAllAsync(
      'a reply with no data is not a position it has no moves for',
      _failing(_queryAll),
      (c) async {
        var reply = c.reply;
        final asked = <http.BaseRequest>[];
        final run = RemoteQueue(replying((_) => reply, asked: asked)).run();
        final moves = ChessDbMoves(run);
        expect(await moves.movesAt(Fen.initial), isNull);
        expect(asked, hasLength(1));
        // Not remembered: once the site is back the same run hears it.
        reply = Reply.text('good', _queryAll);
        if (!moves.dropped) expect(await moves.movesAt(Fen.initial), _dbMoves);
      },
    );

    forAll(
      'keeps every move beside a damaged one',
      Generator((r) {
        final rows = _queryAll.split('|');
        final row = r.nextInt(rows.length);
        rows[row] = r.pick([
          '',
          ',,,',
          'move',
          'move:,score:',
          'score:12',
          'move:z9z9,score:12',
          'move:e2e4,score:${r.pick(oddNumbers)}',
          'move:a2a3,score:99999999999999999999999',
          'move:a2a3,score:-9223372036854775808',
          rows[row].substring(0, r.nextInt(12)),
          r.pick(strangerPages).replaceAll('|', ''),
        ]);
        return (rows: rows.join('|'), row: row);
      }),
      (c) {
        final read = chessDbMoves(c.rows)!;
        for (final (i, move) in _dbMoves.indexed) {
          if (i != c.row) expect(read, contains(move));
        }
        for (final move in read) {
          expect(move.uci, matches(RegExp(r'^[a-h][1-8][a-h][1-8][qrbn]?$')));
          expect(move.cp.abs(), lessThanOrEqualTo(mateBaseCp));
        }
      },
    );
  });
  group('the evaluator', () {
    for (final (source, good) in [
      (EvaluationSource.chessDb, 'eval:35'),
      (
        EvaluationSource.lichess,
        '{"fen":"x","knodes":1,"depth":40,"pvs":[{"moves":"e2e4","cp":35}]}',
      ),
    ]) {
      Future<(EvaluationResult, _Local)> ask(Reply reply) async {
        final local = _Local();
        final evaluator = SearchEvaluator(
          source: source,
          fallback: local,
          minDepth: 20,
          run: RemoteQueue(replying((_) => reply)).run(),
        );
        return (await evaluator.evaluate(Chess.initial), local);
      }

      test('${source.name} good replies are used', () async {
        final (score, local) = await ask(Reply.text('good', good));
        expect((score as Evaluated).eval, const Eval(35));
        expect(local.asked, 0);
      });

      forAllAsync(
        '${source.name}: the engine answers where the site did not',
        _failing(good),
        (c) async {
          final (score, local) = await ask(c.reply);
          expect((score as Evaluated).eval, const Eval(11));
          expect(local.asked, 1);
        },
      );

      forAllAsync(
        '${source.name}: a damaged score is never one out of range',
        Generator<_Case>((r) {
          final text = source == EvaluationSource.chessDb
              ? 'eval:${r.pick(const ['', '-', '99999999999999999999999', '-9223372036854775808', '30001', '1e5', 'NaN'])}'
              : jsonEncode(mutateJson(jsonDecode(good), r).json);
          return (reply: Reply.text('score', text), seed: 0);
        }),
        (c) async {
          final (score, _) = await ask(c.reply);
          expect(
            (score as Evaluated).eval.cp.abs(),
            lessThanOrEqualTo(mateBaseCp),
          );
        },
      );
    }
  });
  group('games', () {
    forAllAsync(
      'a Lichess export that is not games is a failure, not no games',
      _failing('${_game(1)}\n\n${_game(2)}\n\n${_game(3)}\n'),
      (c) async {
        final asked = <http.BaseRequest>[];
        final waited = <Duration>[];
        final fetched = await LichessGamesApi(
          replying((_) => c.reply, asked: asked),
          token: _signedIn,
          wait: (d) async => waited.add(d),
        ).recent(_name, max: 20);
        switch (fetched) {
          case GamesFetched(:final games, :final complete) when complete:
            // An account with no games answers nothing at all.
            expect(games, isEmpty);
            expect(c.reply.name, 'empty');
            expect(utf8.decode(c.reply.bytes).trim(), isEmpty);
          case GamesFetched(:final games):
            expect(c.reply.arrives, isFalse);
            expect(games, [_game(1), _game(2)].take(games.length));
          case GamesNotFetched():
        }
        expect(asked.length, lessThanOrEqualTo(2 * (lichessRetries + 1)));
        expect(waited.length, lessThanOrEqualTo(lichessRetries));
        _expectQuiet();
      },
    );

    forAllAsync(
      'a Chess.com month that did not come costs only itself, and is '
      'named',
      Generator<({List<Reply?> months, int seed})>((r) {
        final months = [
          for (var i = 0; i < _months.length; i++)
            r.chance(45) ? noAnswer(r, '${_game(i + 1)}\n') : null,
        ];
        return (months: months, seed: 0);
      }),
      (c) async {
        final asked = <http.BaseRequest>[];
        final fetched =
            await ChesscomGamesApi(
              replying((request) {
                final at = _months.indexWhere(
                  (m) => '${request.url}'.contains(m),
                );
                return at < 0
                    ? Reply.text(
                        'list',
                        jsonEncode({
                          'archives': [for (final m in _months) '$_player/$m'],
                        }),
                      )
                    : c.months[at] ?? Reply.text('good', '${_game(at + 1)}\n');
              }, asked: asked),
              wait: (_) async {},
            ).range(
              _name,
              const PlayerDownloadRange(max: 100),
              cancelled: () => false,
              progress: (_) {},
            );
        bool blank(Reply? reply) =>
            reply != null &&
            reply.arrives &&
            reply.status == 200 &&
            utf8.decode(reply.bytes, allowMalformed: true).trim().isEmpty;
        final lost = [
          for (final (i, reply) in c.months.indexed)
            if (reply != null && !blank(reply)) _months[i].replaceAll('/', '-'),
        ];
        if (lost.length == _months.length) {
          expect(fetched, isA<GamesNotFetched>());
        } else {
          fetched as GamesFetched;
          expect(fetched.unread.toSet(), lost.toSet());
          expect(fetched.games, [
            for (var i = _months.length - 1; i >= 0; i--)
              if (c.months[i] == null) _game(i + 1),
          ]);
        }
        expect(asked.length, lessThanOrEqualTo(2 * (_months.length + 1)));
        _expectQuiet();
      },
    );

    forAllAsync(
      'a damaged list of months is never fewer months in silence',
      Generator<_Row>((r) {
        final row = r.nextInt(_months.length);
        return (
          json: atPath(
            {
              'archives': [for (final m in _months) '$_player/$m'],
            },
            ['archives', row],
            (value) => r.pick([
              ...oddNumbers,
              'https://[half',
              'https://api.chess.com/%ff/2026/08',
              'https://api.chess.com/x/99999999999/08',
              'https://api.chess.com/x/2026/99999999999999',
              'http://127.0.0.1:1/x/2026/08',
              '::',
              'not a url %%%',
              '$value'.substring(0, r.nextInt(30)),
            ]),
          ),
          row: row,
          seed: 0,
        );
      }),
      (c) async {
        final asked = <http.BaseRequest>[];
        final fetched = await ChesscomGamesApi(
          replying((request) {
            final at = _months.indexWhere(
              (m) => '${request.url}' == '$_player/$m/pgn',
            );
            if ('${request.url}' == '$_player/archives') {
              return Reply.text('list', jsonEncode(c.json));
            }
            return at < 0
                ? Reply.text('no', '', status: 404)
                : Reply.text('good', '${_game(at + 1)}\n');
          }, asked: asked),
          wait: (_) async {},
        ).recent(_name, max: 100);
        fetched as GamesFetched;
        expect(fetched.complete, isFalse);
        expect(fetched.games, [
          for (var i = _months.length - 1; i >= 0; i--)
            if (i != c.row) _game(i + 1),
        ]);
        expect(asked.map((r) => r.url.host).toSet(), {
          'api.chess.com',
        }, reason: 'the list cannot send the app elsewhere');
      },
    );
  });
  group('studies', () {
    forAllAsync('a study that did not come is said so', _failing(_pgnGame), (
      c,
    ) async {
      final fetched = await LichessStudyApi(
        replying((_) => c.reply),
        token: _signedIn,
      ).fetch(_link);
      expect(fetched, isA<StudyNotFetched>());
      _expectQuiet();
    });

    Future<List<LichessWrite>> writes(Reply reply) async {
      final api = LichessStudyWriterApi(
        replying((_) => reply),
        token: _signedIn,
      );
      return [
        await api.create('Study'),
        await api.addChapter(
          'abcdefgh',
          pgn: _pgnGame,
          name: 'One',
          orientation: Side.white,
        ),
        await api.replaceChapter(
          'abcdefgh',
          'chapter1',
          pgn: _pgnGame,
          tags: const {'White': 'A'},
        ),
      ];
    }

    forAllAsync(
      'a write that Lichess did not take is never called done',
      _failing('{"id":"wxyz9876","chapters":[{"id":"chapter1"}]}'),
      (c) async {
        final [made, added, replaced] = await writes(c.reply);
        expect(made, isA<LichessNotWritten>());
        expect(added, isA<LichessNotWritten>());
        // Lichess answers a replaced chapter with nothing, or JSON.
        final taken =
            c.reply.arrives &&
            c.reply.status == 200 &&
            _blankOrJson(utf8.decode(c.reply.bytes, allowMalformed: true));
        expect(
          replaced,
          taken ? isA<LichessWritten>() : isA<LichessNotWritten>(),
        );
        _expectQuiet();
      },
    );

    forAllAsync(
      'an id is a name or nothing',
      Generator<_Row>((r) {
        const good = {
          'id': 'wxyz9876',
          'chapters': [
            {'id': 'chapter1', 'name': 'One'},
          ],
        };
        return (json: mutateJson(good, r).json, row: 0, seed: 0);
      }),
      (c) async {
        for (final write in (await writes(
          Reply.text('id', jsonEncode(c.json)),
        )).take(2)) {
          if (write case LichessWritten(:final id)) expect(id, isNotEmpty);
        }
      },
    );
  });
  group('the account', () {
    LichessLoginApi api(Reply reply) =>
        LichessLoginApi(replying((_) => reply), openBrowser: (_) async => true);

    forAllAsync(
      'a typed token is taken only from an account that answers',
      _failing('{"id":"secrettester","username":"$_name"}'),
      (c) async {
        expect(await api(c.reply).withToken(_token), isA<LoginFailed>());
        _expectQuiet();
      },
    );

    forAllAsync(
      'whatever is pasted for a token is an answer, not an error',
      Generator(
        (r) => String.fromCharCodes([
          for (var i = r.between(0, 40); i > 0; i--)
            r.pick([0, 9, 10, 13, 32, 58, 65, 122, 127, 233, 0x2019, 0xd83d]),
        ]),
      ),
      (typed) async {
        final asked = <http.BaseRequest>[];
        final outcome = await LichessLoginApi(
          replying((_) => Reply.text('no', '', status: 401), asked: asked),
          openBrowser: (_) async => true,
        ).withToken(typed);
        expect((outcome as LoginFailed).problem, LoginProblem.tokenRejected);
        if (asked.isNotEmpty) {
          expect(
            asked.single.headers['Authorization'],
            matches(RegExp(r'^Bearer [\x21-\x7e]+$')),
          );
        }
      },
    );
  });
  group('ratings', () {
    Future<PlayerRating?> ask(Reply reply) async {
      try {
        return await PlayerRatings(replying((_) => reply)).lookup('12345678');
      } on FormatException {
        return null;
      } on StateError {
        return null;
      } on http.ClientException {
        return null;
      }
    }

    test('a good reply is a rating', () async {
      final read = await ask(Reply.text('good', jsonEncode(_member)));
      expect(read, (name: 'Alex Example', rating: 1650));
    });

    forAllAsync(
      'no data is a failure in words',
      _failing(jsonEncode(_member)),
      (c) async {
        expect(await ask(c.reply), isNull);
      },
    );

    forAllAsync(
      'a rating is one a player can have, or none',
      Generator<_Row>(
        (r) => (json: _damagedRow(_member, 'ratings', 1, r), row: 1, seed: 0),
      ),
      (c) async {
        final read = await ask(Reply.text('member', jsonEncode(c.json)));
        expect(read, isNotNull);
        if (read!.rating case final rating?) {
          expect(rating, inInclusiveRange(100, 3500));
        }
      },
    );
  });
  group('looking a player up', () {
    Future<PlayersFound> ask(Reply reply) => PlayerSearch(
      replying((_) => reply),
      grace: Duration.zero,
    ).find(_name).last;

    forAllAsync(
      'no data is a failure of both, and the name asked for is not logged',
      _failing(
        jsonEncode({
          'items': [_member],
        }),
      ),
      (c) async {
        final found = await ask(c.reply);
        expect(found.players, isEmpty);
        expect(found.unreached, unorderedEquals(['US Chess', 'FIDE']));
        _expectQuiet();
      },
    );

    forAllAsync(
      'a damaged member costs only itself',
      Generator<_Row>((r) {
        final row = r.nextInt(2);
        final rows = {
          'items': [
            {..._member, 'id': '10000000', 'firstName': 'First'},
            {..._member, 'id': '10000001', 'firstName': 'Second'},
          ],
        };
        return (json: _damagedRow(rows, 'items', row, r), row: row, seed: 0);
      }),
      (c) async {
        final found = await ask(Reply.text('members', jsonEncode(c.json)));
        final kept = '1000000${1 - c.row}';
        expect(found.players.map((p) => p.usChessId), contains(kept));
        for (final player in found.players) {
          expect(player.rating ?? 100, inInclusiveRange(100, 3500));
        }
      },
    );
  });
  group('releases', () {
    Future<ReleaseCheck> ask(Reply reply) =>
        GitHubReleases(replying((_) => reply)).latest();

    forAllAsync(
      'no data is never the latest release',
      _failing(jsonEncode(_release)),
      (c) async {
        final check = await ask(c.reply);
        if (c.reply.arrives && c.reply.status == 404) {
          expect(check, isA<NoRelease>());
        } else {
          expect(check, isA<ReleaseCheckFailed>());
        }
      },
    );

    forAllAsync(
      'a damaged file costs only itself',
      Generator<_Row>((r) {
        final row = r.nextInt(2);
        return (
          json: _damagedRow(_release, 'assets', row, r),
          row: row,
          seed: 0,
        );
      }),
      (c) async {
        final check = await ask(Reply.text('asset', jsonEncode(c.json)));
        final release = (check as LatestRelease).release;
        expect(release.stable, isTrue);
        final other = const ['one.zip', 'two.zip'][1 - c.row];
        final kept = release.assets.singleWhere((a) => a.name == other);
        expect(kept.size, const [100, 200][1 - c.row]);
        expect(kept.uploaded, isTrue);
      },
    );

    forAllAsync(
      'a release that does not say it is one is unreadable, not old',
      Generator<_Row>((r) {
        final key = r.pick(const ['draft', 'prerelease', 'tag_name']);
        return (
          json: atPath(_release, [
            key,
          ], (_) => r.pick(const <Object?>[null, 'false', 0, 1, <Object?>[]])),
          row: 0,
          seed: 0,
        );
      }),
      (c) async {
        if ((c.json! as Map)['tag_name'] is String &&
            (c.json! as Map)['draft'] is bool &&
            (c.json! as Map)['prerelease'] is bool) {
          return;
        }
        final check = await ask(Reply.text('flags', jsonEncode(c.json)));
        expect((check as ReleaseCheckFailed).problem, ReleaseProblem.malformed);
      },
    );
  });
}
