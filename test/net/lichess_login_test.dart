import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:chess_auto_prep/diagnostics/log.dart';
import 'package:chess_auto_prep/features/settings/lichess_account.dart';
import 'package:chess_auto_prep/net/lichess_http.dart';
import 'package:chess_auto_prep/net/lichess_login.dart';
import 'package:crypto/crypto.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The real flow against a real loopback server: this test is the
/// browser, coming back to the page the app opened.
void main() {
  // `flutter test` answers every HttpClient with an empty 400 once a widget
  // binding is up; none is here, but be sure the loopback is reachable.
  HttpOverrides.global = null;

  /// Lichess, as the client sees it: the token exchange and the account.
  late List<http.Request> seen;
  late Map<String, Object?> tokenAnswer;
  late int tokenStatus;
  late int accountStatus;

  MockClient lichess() => MockClient((request) async {
    seen.add(request);
    if (request.url.path == '/api/token' && request.method == 'POST') {
      return http.Response(json.encode(tokenAnswer), tokenStatus);
    }
    if (request.url.path == '/api/account') {
      return http.Response(
        json.encode({'username': 'DrNykterstein'}),
        accountStatus,
      );
    }
    if (request.url.path == '/api/token' && request.method == 'DELETE') {
      return http.Response('', 204);
    }
    return http.Response('nope', 404);
  });

  setUp(() {
    seen = [];
    tokenAnswer = {'access_token': 'lip_new', 'expires_in': 5184000};
    tokenStatus = 200;
    accountStatus = 200;
  });

  /// Runs the flow with a browser that only remembers the page, and hands
  /// back the page and the outcome's future.
  (Future<LoginOutcome>, Future<Uri>) start(
    LichessLoginApi api, {
    bool opens = true,
  }) {
    final page = Completer<Uri>();
    final outcome = api.logIn(
      waiting: (uri, {required opened}) {
        expect(opened, opens);
        page.complete(uri);
      },
    );
    return (outcome, page.future);
  }

  /// The browser, sent back to the app with what Lichess put in the query.
  Future<int> comeBack(Uri page, Map<String, String> query) async {
    final params = page.queryParameters;
    final redirect = Uri.parse(params['redirect_uri']!);
    final client = HttpClient();
    try {
      final request = await client.getUrl(
        redirect.replace(queryParameters: query),
      );
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close();
    }
  }

  LichessLoginApi api({bool opens = true, Duration? wait}) => LichessLoginApi(
    lichess(),
    openBrowser: (_) async => opens,
    wait: wait ?? const Duration(seconds: 5),
    random: Random(7),
  );

  test(
    'credential-bearing transport and parse errors never reach diagnostics',
    () async {
      final lines = <String>[];
      void sink(LogEntry entry) => lines.add(entry.line);
      log.install(sink);
      addTearDown(() => log.remove(sink));
      const secret = 'private-test-token';
      final broken = LichessLoginApi(
        MockClient((_) async => throw StateError(secret)),
        openBrowser: (_) async => false,
      );
      expect(await broken.withToken(secret), isA<LoginFailed>());
      await broken.revoke(secret);
      final malformed = LichessLoginApi(
        MockClient((_) async => http.Response('{"secret":"$secret",', 200)),
        openBrowser: (_) async => false,
      );
      await malformed.withToken(secret);
      expect(lines, isNotEmpty);
      expect(lines.join(), isNot(contains(secret)));
    },
  );

  test('cancelling during bind prevents the browser from opening', () {
    fakeAsync((time) {
      final bind = Completer<ServerSocket>();
      final listener = _CallbackListener();
      var binding = false;
      var opens = 0;
      final login = LichessLoginApi(
        lichess(),
        openBrowser: (_) async {
          opens++;
          return true;
        },
      );
      LoginOutcome? result;
      IOOverrides.runZoned(
        () {
          unawaited(
            login
                .logIn(waiting: (_, {required opened}) {})
                .then((value) => result = value),
          );
        },
        serverSocketBind:
            (_, _, {backlog = 0, v6Only = false, shared = false}) {
              binding = true;
              return bind.future;
            },
      );
      time.flushMicrotasks();
      expect(binding, isTrue);
      unawaited(login.cancel());
      time.flushMicrotasks();
      bind.complete(listener);
      time.elapse(login.wait);
      expect(opens, 0);
      expect(result, isA<LoginCancelled>());
      expect(listener.closed, isTrue);
    });
  });

  test('cancelling during the token exchange discards and revokes the '
      'grant', () async {
    final listener = _CallbackListener();
    final page = Completer<Uri>();
    final exchanging = Completer<void>();
    final token = Completer<http.Response>();
    final revoked = Completer<String?>();
    final client = MockClient((request) async {
      if (request.url.path == '/api/token' && request.method == 'DELETE') {
        revoked.complete(request.headers['Authorization']);
        return http.Response('', 204);
      }
      if (request.url.path == '/api/token') {
        exchanging.complete();
        return token.future;
      }
      return http.Response('{"username":"Player"}', 200);
    });
    final login = LichessLoginApi(
      client,
      openBrowser: (uri) async {
        page.complete(uri);
        return true;
      },
    );
    var writes = 0;
    final owner = LichessAccountState(
      login: login,
      read: () async => null,
      write: (_) async {
        writes++;
        return true;
      },
    );
    addTearDown(owner.dispose);
    final loggingIn = IOOverrides.runZoned(
      owner.logIn,
      serverSocketBind:
          (_, _, {backlog = 0, v6Only = false, shared = false}) async =>
              listener,
    );
    final uri = await page.future;
    listener.callback(uri.queryParameters['state']!);
    await exchanging.future;
    final cancelling = owner.cancel();
    token.complete(http.Response('{"access_token":"lip_grant"}', 200));
    await cancelling;
    await loggingIn;
    expect(writes, 0);
    expect(owner.status, isA<SignedOut>());
    // Lichess issued a token nobody here keeps; it must not stay valid.
    expect(
      await revoked.future.timeout(const Duration(seconds: 5)),
      'Bearer lip_grant',
    );
  });

  test('a stalled browser launcher times out and frees the account', () {
    fakeAsync((time) {
      final listener = _CallbackListener();
      final launcher = Completer<bool>();
      var launching = false;
      final login = LichessLoginApi(
        lichess(),
        openBrowser: (_) {
          launching = true;
          return launcher.future;
        },
        wait: const Duration(seconds: 5),
      );
      final owner = LichessAccountState(
        login: login,
        read: () async => null,
        write: (_) async => true,
      );
      try {
        var settled = false;
        IOOverrides.runZoned(
          () {
            unawaited(owner.logIn().then((_) => settled = true));
          },
          serverSocketBind:
              (_, _, {backlog = 0, v6Only = false, shared = false}) async =>
                  listener,
        );
        time.flushMicrotasks();
        expect(launching, isTrue);
        time.elapse(login.wait);

        expect(settled, isTrue);
        expect(owner.problem, LoginProblem.timedOut.sentence);
        expect(listener.closed, isTrue);
        bool? accepted;
        unawaited(owner.useToken('lip_next').then((value) => accepted = value));
        time.flushMicrotasks();
        expect(accepted, isTrue);
        launcher.complete(false);
        time.flushMicrotasks();
        expect(owner.status, isA<SignedIn>());
      } finally {
        owner.dispose();
        time.flushMicrotasks();
      }
    });
  });

  test('Copy link gives the player a full callback window', () {
    fakeAsync((time) {
      final listener = _CallbackListener();
      final launcher = Completer<bool>();
      final login = LichessLoginApi(
        lichess(),
        openBrowser: (_) => launcher.future,
      );
      final (outcome, page) = IOOverrides.runZoned(
        () => start(login, opens: false),
        serverSocketBind:
            (_, _, {backlog = 0, v6Only = false, shared = false}) async =>
                listener,
      );
      var linkShown = false;
      LoginOutcome? result;
      unawaited(page.then((_) => linkShown = true));
      unawaited(outcome.then((value) => result = value));

      time.elapse(const Duration(minutes: 1));
      launcher.complete(false);
      time.flushMicrotasks();
      expect(linkShown, isTrue);
      time.elapse(login.wait - const Duration(seconds: 1));
      expect(listener.closed, isFalse);
      expect(result, isNull);

      time.elapse(const Duration(seconds: 1));
      expect((result as LoginFailed).problem, LoginProblem.timedOut);
      expect(listener.closed, isTrue);
    });
  });

  test('the page asks Lichess with S256 and a loopback redirect', () async {
    final login = api();
    final (outcome, pageFuture) = start(login);
    final page = await pageFuture;
    expect(page.host, 'lichess.org');
    expect(page.path, '/oauth');
    final q = page.queryParameters;
    expect(q['response_type'], 'code');
    expect(q['client_id'], lichessClientId);
    expect(q['code_challenge_method'], 'S256');
    expect(q['scope'], 'preference:read study:read study:write');
    expect(q['state'], isNotEmpty);
    final redirect = Uri.parse(q['redirect_uri']!);
    expect(redirect.host, '127.0.0.1');
    expect(redirect.path, '/callback');
    await login.cancel();
    expect(await outcome, isA<LoginCancelled>());
  });

  test('the browser coming back with a code logs in', () async {
    final login = api();
    final (outcome, pageFuture) = start(login);
    final page = await pageFuture;
    final status = await comeBack(page, {
      'code': 'c0de',
      'state': page.queryParameters['state']!,
    });
    expect(status, 200);
    final result = await outcome;
    final account = (result as LoggedIn).account;
    expect(account.token, 'lip_new');
    expect(account.username, 'DrNykterstein');
    expect(account.personal, isFalse);
    expect(
      account.until!.difference(DateTime.now()).inDays,
      inInclusiveRange(59, 60),
    );

    final exchange = seen.firstWhere((r) => r.method == 'POST');
    expect(exchange.headers['User-Agent'], appUserAgent);
    expect(
      exchange.headers['content-type'],
      startsWith('application/x-www-form-urlencoded'),
    );
    final body = Uri.splitQueryString(exchange.body);
    expect(body['grant_type'], 'authorization_code');
    expect(body['code'], 'c0de');
    expect(body['redirect_uri'], page.queryParameters['redirect_uri']);
    // The verifier the client sent hashes to the challenge the page carried.
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(body['code_verifier']!)).bytes)
        .replaceAll('=', '');
    expect(page.queryParameters['code_challenge'], challenge);
    final whose = seen.firstWhere((r) => r.url.path == '/api/account');
    expect(whose.headers['Authorization'], 'Bearer lip_new');
  });

  test('a token answer with no expiry lasts a year', () async {
    tokenAnswer = {'access_token': 'lip_new'};
    final login = api();
    final (outcome, pageFuture) = start(login);
    final page = await pageFuture;
    await comeBack(page, {
      'code': 'c0de',
      'state': page.queryParameters['state']!,
    });
    final account = (await outcome as LoggedIn).account;
    expect(
      account.until!.difference(DateTime.now()).inHours,
      inInclusiveRange(365 * 24 - 1, 365 * 24),
    );
  });

  test('a life no token can have reads as the usual year', () async {
    for (final odd in [-5, 0, 9223372036854775807]) {
      tokenAnswer = {'access_token': 'lip_new', 'expires_in': odd};
      final (outcome, pageFuture) = start(api());
      final page = await pageFuture;
      await comeBack(page, {
        'code': 'c0de',
        'state': page.queryParameters['state']!,
      });
      final account = (await outcome as LoggedIn).account;
      final days = account.until!.difference(DateTime.now()).inDays;
      expect(days, inInclusiveRange(364, 365), reason: '$odd');
    }
  });

  test(
    'a call with a query that is not text leaves the login waiting',
    () async {
      final (outcome, pageFuture) = start(api());
      final page = await pageFuture;
      final redirect = page.queryParameters['redirect_uri']!;
      final client = HttpClient();
      final request = await client.getUrl(Uri.parse('$redirect?code=%ff'));
      final response = await request.close().timeout(
        const Duration(seconds: 3),
      );
      await response.drain<void>();
      client.close();
      expect(response.statusCode, 404);
      await comeBack(page, {
        'code': 'c0de',
        'state': page.queryParameters['state']!,
      });
      expect(await outcome, isA<LoggedIn>());
    },
  );

  test('the browser coming back with the wrong state is a stranger', () async {
    final login = api();
    final (outcome, pageFuture) = start(login);
    final page = await pageFuture;
    expect(await comeBack(page, {'code': 'c0de', 'state': 'forged'}), 404);
    expect(seen, isEmpty, reason: 'no exchange for a forged callback');
    await login.cancel();
    expect(await outcome, isA<LoginCancelled>());
  });

  test('the browser coming back with an error is a denial', () async {
    final login = api();
    final (outcome, pageFuture) = start(login);
    final page = await pageFuture;
    await comeBack(page, {
      'error': 'access_denied',
      'state': page.queryParameters['state']!,
    });
    expect((await outcome as LoginFailed).problem, LoginProblem.denied);
  });

  test('no browser in time is a timeout, and the port is freed', () async {
    final login = api(wait: const Duration(milliseconds: 200));
    final (outcome, pageFuture) = start(login);
    final page = await pageFuture;
    expect((await outcome as LoginFailed).problem, LoginProblem.timedOut);
    final redirect = Uri.parse(page.queryParameters['redirect_uri']!);
    final again = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      redirect.port,
    );
    await again.close();
  });

  test('a browser that does not open is said so, and the flow waits', () async {
    final login = api(opens: false);
    final (outcome, pageFuture) = start(login, opens: false);
    final page = await pageFuture;
    await comeBack(page, {
      'code': 'c0de',
      'state': page.queryParameters['state']!,
    });
    expect(await outcome, isA<LoggedIn>());
  });

  test('a busy old port is passed over for another', () async {
    // Hold the address the redirect actually names, on every operating system.
    final busy = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      lichessCallbackPort,
    );
    try {
      final login = api();
      final (outcome, pageFuture) = start(login);
      final page = await pageFuture;
      final redirect = Uri.parse(page.queryParameters['redirect_uri']!);
      expect(redirect.port, isNot(lichessCallbackPort));
      await login.cancel();
      await outcome;
    } finally {
      await busy.close();
    }
  });

  test(
    'a refused exchange is a rejection; a broken one is unreachable',
    () async {
      tokenStatus = 400;
      var login = api();
      var (outcome, pageFuture) = start(login);
      var page = await pageFuture;
      await comeBack(page, {
        'code': 'c0de',
        'state': page.queryParameters['state']!,
      });
      expect((await outcome as LoginFailed).problem, LoginProblem.rejected);

      login = LichessLoginApi(
        MockClient((_) => throw const SocketException('down')),
        openBrowser: (_) async => true,
        wait: const Duration(seconds: 5),
      );
      (outcome, pageFuture) = start(login);
      page = await pageFuture;
      await comeBack(page, {
        'code': 'c0de',
        'state': page.queryParameters['state']!,
      });
      expect((await outcome as LoginFailed).problem, LoginProblem.unreachable);
    },
  );

  test('a personal token is checked with the account and marked', () async {
    final login = api();
    final account = (await login.withToken(' lip_mine ') as LoggedIn).account;
    expect(account.token, 'lip_mine');
    expect(account.username, 'DrNykterstein');
    expect(account.personal, isTrue);
    expect(account.until, isNull);
    final asked = seen.single;
    expect(asked.headers['Authorization'], 'Bearer lip_mine');
    expect(asked.headers['User-Agent'], appUserAgent);
  });

  test('a rejected or empty personal token says so', () async {
    accountStatus = 401;
    final login = api();
    expect(
      (await login.withToken('bad') as LoginFailed).problem,
      LoginProblem.tokenRejected,
    );
    expect(
      (await login.withToken('  ') as LoginFailed).problem,
      LoginProblem.tokenRejected,
    );
  });

  test('revoking sends the token to Lichess and swallows a failure', () async {
    final login = api();
    await login.revoke('lip_old');
    final delete = seen.single;
    expect(delete.method, 'DELETE');
    expect(delete.headers['Authorization'], 'Bearer lip_old');
    expect(delete.headers['User-Agent'], appUserAgent);
    final broken = LichessLoginApi(
      MockClient((_) => throw const SocketException('down')),
      openBrowser: (_) async => true,
    );
    await broken.revoke('lip_old');
  });

  test('revoking reads the answer to its end, so the connection is free '
      'again', () async {
    var read = false;
    Stream<List<int>> body() async* {
      yield utf8.encode('{}');
      read = true;
    }

    final login = LichessLoginApi(
      MockClient.streaming((_, _) async => http.StreamedResponse(body(), 200)),
      openBrowser: (_) async => true,
    );
    await login.revoke('lip_old');
    expect(read, isTrue);
  });

  test('a browser that cannot be opened at all is said so', () async {
    final login = LichessLoginApi(
      lichess(),
      openBrowser: (_) async => throw const ProcessException('xdg-open', []),
      wait: const Duration(seconds: 5),
      random: Random(7),
    );
    final (outcome, pageFuture) = start(login, opens: false);
    await pageFuture;
    await login.cancel();
    expect(await outcome, isA<LoginCancelled>());
  });

  test('the browser coming back with neither a code nor an error is a '
      'denial', () async {
    final login = api();
    final (outcome, pageFuture) = start(login);
    final page = await pageFuture;
    await comeBack(page, {'state': page.queryParameters['state']!});
    expect((await outcome as LoginFailed).problem, LoginProblem.denied);
    expect(seen, isEmpty);
  });

  test('every login asks with a verifier and a state Lichess can read, '
      'whatever the random bytes', () async {
    for (var seed = 0; seed < 10; seed++) {
      final login = LichessLoginApi(
        lichess(),
        openBrowser: (_) async => true,
        wait: const Duration(seconds: 5),
        random: Random(seed),
      );
      final (outcome, pageFuture) = start(login);
      final page = await pageFuture;
      expect(page.queryParameters['state'], hasLength(32));
      expect(page.queryParameters['code_challenge'], hasLength(43));
      await login.cancel();
      expect(await outcome, isA<LoginCancelled>());
    }
  });
}

final class _CallbackListener extends StreamView<Socket>
    implements ServerSocket {
  _CallbackListener() : this._(StreamController<Socket>.broadcast());
  _CallbackListener._(this._connections) : super(_connections.stream);

  final StreamController<Socket> _connections;

  bool get closed => _connections.isClosed;

  @override
  int get port => lichessCallbackPort;

  @override
  InternetAddress get address => InternetAddress.loopbackIPv4;

  void callback(String state) {
    final bytes = ascii.encode(
      'GET /callback?code=c0de&state=$state HTTP/1.1\r\n'
      'Host: localhost\r\nConnection: close\r\n\r\n',
    );
    _connections.add(_CallbackSocket(bytes));
  }

  @override
  Future<ServerSocket> close() async {
    await _connections.close();
    return this;
  }
}

/// The browser sends one GET and consumes the entire response.
final class _CallbackSocket extends Fake implements Socket {
  _CallbackSocket(List<int> request) {
    _input.add(Uint8List.fromList(request));
  }

  final _input = StreamController<Uint8List>();

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _input.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  InternetAddress get address => InternetAddress.loopbackIPv4;

  @override
  bool setOption(SocketOption option, bool enabled) => true;

  @override
  void add(List<int> bytes) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();

  @override
  Future<void> flush() async {}

  @override
  void destroy() => unawaited(_input.close());
}
