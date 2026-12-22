import 'dart:async';

import '../chess/fen.dart';
import '../chess/repetition.dart';
import '../diagnostics/log.dart';
import 'engine.dart';
import 'engine_line.dart';
import 'playing_engine.dart';
import 'uci_process.dart';

/// The UCI conversation with one engine process.
///
/// Searches are serialised: a new one waits for the previous `bestmove`
/// before sending `go`, and `info` lines go to whichever search the engine
/// is on. That is what keeps a stale evaluation off the board. Before an
/// analysis the engine is also asked whether it `isready`: all it had left to
/// say of the search before, a second `bestmove` included, has been read by
/// the time it answers, and is not taken for the new one's. Every wait is
/// bounded: an engine that answers neither `bestmove` nor anything else is
/// killed rather than waited on.
final class UciEngine implements PlayingEngine, EngineProcess {
  UciEngine._(this._process, this._finitePatience, this._ownThreads)
    : _threads = _ownThreads {
    _process.lines.listen(_onLine, onDone: _onExit);
  }

  /// A generous watchdog for one fixed-depth position. Jobs with different
  /// budgets may configure it at startup; continuous analysis has no deadline.
  static const defaultFinitePatience = Duration(minutes: 10);

  /// Handshakes and applies [options]. Throws [TimeoutException] when the
  /// process does not answer within [patience] and [EngineFailure] when it
  /// exits first.
  ///
  /// With [advertisedOnly], an option the engine did not list between
  /// `uci` and `uciok` is left out rather than sent: an engine the user
  /// registered need not have `Threads` or `Hash`.
  static Future<UciEngine> start(
    UciProcess process, {
    Map<String, String> options = const {},
    Duration patience = const Duration(seconds: 10),
    Duration finitePatience = defaultFinitePatience,
    bool advertisedOnly = false,
  }) async {
    if (finitePatience <= Duration.zero) {
      throw ArgumentError.value(
        finitePatience,
        'finitePatience',
        'must be positive',
      );
    }
    options = Map.unmodifiable(options);
    final engine = UciEngine._(
      process,
      finitePatience,
      int.tryParse(options['Threads'] ?? ''),
    );
    // Each wait names its token, so a failed start can say which never came.
    Never silent(String token) => throw TimeoutException('no $token', patience);
    engine._send('uci');
    await engine
        ._expect('uciok')
        .timeout(patience, onTimeout: () => silent('uciok'));
    for (final MapEntry(:key, :value) in options.entries) {
      if (advertisedOnly && !engine._offers(key)) {
        log.i('${engine._name} has no option $key; not set');
        continue;
      }
      engine._send('setoption name $key value $value');
    }
    engine._send('isready');
    await engine
        ._expect('readyok')
        .timeout(patience, onTimeout: () => silent('readyok'));
    return engine;
  }

  final UciProcess _process;
  final Duration _finitePatience;
  final _exited = Completer<EngineExit>();
  String _name = 'UCI engine';

  /// The option names the engine listed in its handshake, lower case.
  final _options = <String>{};

  /// The threads it was started with, null when nobody said, and those it
  /// has been told to use last.
  final int? _ownThreads;
  int? _threads;

  bool _offers(String option) => _options.contains(option.toLowerCase());

  /// Set when we kill the engine for saying nothing, so its exit says why.
  bool _unresponsive = false;
  Future<void>? _quitting;

  /// The handshake token being waited for and who to wake when it lands.
  ({String token, Completer<void> completer})? _awaited;

  /// The search the engine is on; `info` lines go here.
  _UciSearch? _current;

  /// The search most recently asked for, which the next one waits behind.
  _UciSearch? _latest;
  Future<void> _turn = Future.value();

  @override
  String get name => _name;

  @override
  int get pid => _process.pid;

  @override
  Future<EngineExit> get exited => _exited.future;

  @override
  Search analyse(
    Fen fen, {
    required int multiPv,
    int? depth,
    PlayedFrom? played,
    int? threads,
  }) => _queue(
    played == null
        ? 'position fen ${fen.value}'
        : _position(played.root, played.moves),
    depth == null ? 'go infinite' : 'go depth $depth',
    multiPv,
    depth == null ? null : _finitePatience,
    threads: threads,
    settle: true,
  ).public;

  @override
  PlayingSearch play(Fen root, List<String> moves, MoveBudget budget) {
    final search = _queue(
      _position(root, moves),
      budget.command,
      1,
      budget.deadline,
    );
    return PlayingSearch(search.public, search.move.future);
  }

  static String _position(Fen root, List<String> moves) =>
      'position fen ${root.value}'
      '${moves.isEmpty ? '' : ' moves ${moves.join(' ')}'}';

  _UciSearch _queue(
    String position,
    String go,
    int multiPv,
    Duration? patience, {
    int? threads,
    bool settle = false,
  }) {
    final search = _UciSearch(_send, _expired, finitePatience: patience);
    final previous = _latest;
    _latest = search;
    // One search that fails must not break the queue: without this, a
    // single error would leave every later `analyse` waiting on a rejected
    // future and no `go` would ever be sent again.
    _turn = _turn
        .then(
          (_) => _begin(search, previous, (
            position: position,
            go: go,
            multiPv: multiPv,
            threads: threads ?? _ownThreads,
            settle: settle,
          )),
        )
        .catchError((Object error) {
          log.w('start a search on $_name', error);
          search.finish();
        });
    return search;
  }

  Future<void> _begin(
    _UciSearch search,
    _UciSearch? previous,
    _Request request,
  ) async {
    if (previous != null && !await _stopped(previous)) return search.finish();
    // A killed engine can take a while to be seen exiting, and what it
    // printed before the kill is still in the pipe: a search begun on it
    // would be sent to a dead process and handed the old search's lines.
    if (_unresponsive || _exited.isCompleted || _quitting != null) {
      return search.finish();
    }
    if (search.isDone) return; // stopped before it began
    // Not before a move of a game, whose clock is running.
    if (request.settle && previous != null) {
      if (!await _settled()) return search.finish();
      if (search.isDone) return;
    }
    _current = search;
    // An engine that lists its options and not MultiPV gives one line.
    if (_options.isEmpty || _offers('MultiPV')) {
      _send('setoption name MultiPV value ${request.multiPv}');
    }
    // Only for an engine that can be put back on its own threads after.
    if (_ownThreads != null &&
        request.threads != _threads &&
        (_options.isEmpty || _offers('Threads'))) {
      _threads = request.threads;
      _send('setoption name Threads value ${request.threads}');
    }
    _send(request.position);
    _send(request.go);
    search.markRunning();
  }

  /// Whether the engine has said all it had to say of its last search. One
  /// that does not answer in time is killed, as one that does not stop is.
  Future<bool> _settled() async {
    _send('isready');
    try {
      await _expect('readyok').timeout(_stopPatience);
    } on TimeoutException {
      if (_unresponsive || _exited.isCompleted) return false;
      _unresponsive = true;
      log.e('search on $_name', 'the engine did not answer isready');
      unawaited(_process.kill());
    } on EngineFailure {
      return false; // it went
    }
    return !_unresponsive && !_exited.isCompleted && _quitting == null;
  }

  /// Whether [previous] really stopped, waiting as long as an engine that is
  /// working can take to answer `stop` with `bestmove`.
  ///
  /// One that answers neither would otherwise hold every later search behind
  /// it for as long as the process lives, leaving the pane on a position the
  /// board has left. It is killed instead, and its exit says it was
  /// [EngineExit.unresponsive], which is what tells the workspace to start
  /// another engine rather than give up on the session.
  ///
  /// A fixed-depth search is waited for, not stopped: it ends on its own,
  /// and its verdict is what its caller is holding out for. One that takes
  /// longer than its configured budget is killed on the same terms.
  Future<bool> _stopped(_UciSearch previous) async {
    if (previous.finite && previous.isRunning) {
      await previous.done;
    } else {
      await previous.stop();
    }
    return !_unresponsive;
  }

  /// The deadline belongs to the running request, including when no later
  /// request is queued. Reject remaining pipe output before ending its stream.
  void _expired(_UciSearch search) {
    if (_unresponsive || _exited.isCompleted || search.isDone) return;
    _unresponsive = true;
    final failure = EngineFailure(
      search.stopping
          ? 'the engine did not answer stop'
          : 'the finite search exceeded its deadline',
    );
    log.e('search on $_name', failure);
    if (search.stopping) {
      search.finish();
    } else {
      search.fail(failure);
    }
    unawaited(_process.kill());
  }

  @override
  Future<void> quit() => _quitting ??= _quit();

  Future<void> _quit() async {
    if (_exited.isCompleted) return;
    _current?.disarm();
    _send('quit');
    await exited.timeout(
      const Duration(seconds: 2),
      onTimeout: () async {
        await _process.kill();
        // We asked it to go, so a slow goodbye is not a broken engine.
        return EngineExit.ended;
      },
    );
  }

  void _send(String line) => _process.send(line);

  Future<void> _expect(String token) {
    final completer = Completer<void>();
    _awaited = (token: token, completer: completer);
    return completer.future;
  }

  void _onLine(String line) {
    // Once killed, the rest of the pipe is the dead search's last words.
    if (_unresponsive) return;
    final awaited = _awaited;
    if (awaited != null && line.trim() == awaited.token) {
      _awaited = null;
      awaited.completer.complete();
    } else if (line.startsWith('id name ')) {
      _name = line.substring('id name '.length).trim();
    } else if (line.startsWith('option name ')) {
      final rest = line.substring('option name '.length);
      final type = rest.indexOf(' type ');
      _options.add(
        (type < 0 ? rest : rest.substring(0, type)).trim().toLowerCase(),
      );
    } else if (line.trim().split(_spaces)
        case ['bestmove', ...] && final words) {
      _current?.finish(bestMove: words.length > 1 ? words[1] : null);
      _current = null;
    } else if (parseInfoLine(line) case final info?) {
      _current?.add(info);
    }
  }

  void _onExit() {
    _awaited?.completer.completeError(const EngineFailure('engine exited'));
    _awaited = null;
    _current?.finish();
    _current = null;
    _exited.complete(
      _unresponsive ? EngineExit.unresponsive : EngineExit.ended,
    );
  }
}

final _spaces = RegExp(r'\s+');

/// What one search sends, once it is its turn.
typedef _Request = ({
  String position,
  String go,
  int multiPv,
  int? threads,
  bool settle,
});

/// How long a search that has been told to stop may take to say `bestmove`.
/// Stockfish answers within milliseconds; seconds of silence mean the engine
/// is not coming back.
const _stopPatience = Duration(seconds: 5);

/// A search as the engine sees it: queued, running, or finished once
/// `bestmove` arrived.
final class _UciSearch {
  _UciSearch(this._send, this._expired, {required this.finitePatience});

  final void Function(String line) _send;
  final void Function(_UciSearch) _expired;
  Timer? _deadline;

  /// Ends on its own at a depth, rather than when it is stopped.
  final Duration? finitePatience;
  bool get finite => finitePatience != null;
  final _lines = StreamController<EngineLine>();
  final _done = Completer<void>();
  final move = Completer<String?>();
  bool _running = false;
  bool _stopSent = false;
  late final public = Search(lines: _lines.stream, stop: stop);

  bool get isDone => _done.isCompleted;
  bool get stopping => _stopSent;

  bool get isRunning => _running && !isDone;

  Future<void> get done => _done.future;

  void markRunning() {
    _running = true;
    if (finitePatience case final patience?) {
      _deadline = Timer(patience, () => _expired(this));
    }
  }

  void disarm() => _deadline?.cancel();

  void fail(EngineFailure failure) {
    if (isDone) return;
    _lines.addError(failure);
    finish();
  }

  void add(EngineLine line) => _lines.add(line);

  /// Queued: cancelled outright. Running: one `stop`, then wait for the
  /// engine's `bestmove`, which is when it has really stopped.
  Future<void> stop() {
    if (isDone) return _done.future;
    if (!_running) {
      finish();
    } else if (!_stopSent) {
      _stopSent = true;
      _send('stop');
      disarm();
      _deadline = Timer(_stopPatience, () => _expired(this));
    }
    return _done.future;
  }

  void finish({String? bestMove}) {
    if (isDone) return;
    disarm();
    _done.complete();
    move.complete(bestMove);
    unawaited(_lines.close());
  }
}
