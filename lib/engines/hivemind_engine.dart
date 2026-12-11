import 'dart:async';

import '../chess/bughouse/hivemind.dart';
import '../chess/bughouse/table.dart';
import '../diagnostics/log.dart';
import 'engine.dart';
import 'uci_process.dart';

/// One question for Hivemind: the table, the team to search for, the four
/// clocks to send with it and how long to think.
typedef HivemindQuestion = ({
  TablePosition position,
  Team team,
  TableClocks clocks,
  Duration time,
});

sealed class HivemindAnswer {
  const HivemindAnswer();
}

/// What the team chose — [JointOver] when the engine holds the game over —
/// and what the search showed by the end.
final class HivemindSearched extends HivemindAnswer {
  const HivemindSearched({required this.best, required this.report});

  final JointBest best;
  final HivemindReport report;
}

final class HivemindFailed extends HivemindAnswer {
  const HivemindFailed(this.reason);

  /// A sentence for the user; the log has the detail.
  final String reason;
}

sealed class HivemindStart {
  const HivemindStart();
}

final class HivemindStarted extends HivemindStart {
  const HivemindStarted(this.engine);

  final Hivemind engine;
}

final class HivemindStartFailed extends HivemindStart {
  const HivemindStartFailed(this.reason, {this.offerCpu = false});

  /// A sentence for the user.
  final String reason;

  /// Whether the built-in CPU build is the way on: a GPU or chosen
  /// executable failed, and the CPU build is there.
  final bool offerCpu;
}

/// What a search shows so far, each time it changes.
typedef HivemindReports = void Function(HivemindReport report);

/// Hivemind as the Bughouse mode uses it; a scripted engine in tests.
abstract interface class Hivemind {
  /// What the engine said it runs on: `ONNX Runtime (CPU)`, `TensorRT`…
  String get backend;

  /// Searches [question], handing [onReport] what the search shows each
  /// time it changes. Questions are answered one at a time, in the order
  /// asked.
  Future<HivemindAnswer> search(
    HivemindQuestion question, {
    HivemindReports? onReport,
  });

  /// Cuts the search now running short; its answer still arrives, with
  /// what it found so far.
  void stop();

  Future<EngineExit> get exited;

  Future<void> quit();
}

/// The options every search runs with. The app thinks for a fixed time
/// rather than by the clock, so the engine's own clock model only weighs
/// the time difference between the teams, sent per search as
/// `TimeLeadMs`, with the arena's mean move cost of two seconds for every
/// side; the side to move has not spent anything yet (`RootMoveTimeMs 0`).
/// Pondering is off: after `bestmove` the engine is told to `stop`.
const hivemindOptions = {
  'Ponder': 'false',
  'TimeModel': 'clock',
  'ReportIntervalMs': '500',
  'MultiPV': '8',
  'TeamMoveTimeMs': '2000',
  'OpponentMoveTimeMs': '2000',
  'RootMoveTimeMs': '0',
};

/// The conversation with one Hivemind 3 process: UCI with the table as
/// `position fen <board 1>|<board 2>` (hands in brackets), the team set by
/// the `Team` option, and joint answers, `bestmove (e2e4,pass)`.
///
/// Only the position is sent, never the moves that led to it: the engine
/// takes a move list it cannot play in part and says so only on stderr.
/// After `bestmove` it keeps thinking on its own ("permanent brain") and
/// prints a few `info string` lines, so each answer is followed by `stop`,
/// and each search starts with `isready`, whose `readyok` comes after
/// whatever the last one still had to say.
final class HivemindProcess implements Hivemind, EngineProcess {
  HivemindProcess._(this._process, this._onPreparing) {
    _process.lines.listen(_onLine, onDone: _onExit);
  }

  /// Handshakes and sets [hivemindOptions]. The model loads before the
  /// engine answers `uci`; a TensorRT build building its engine for this
  /// GPU first says so, and [onPreparing] hears it, so a first start that
  /// takes minutes does not look hung.
  ///
  /// An engine that says nothing by [patience], or exits without a word,
  /// is killed and the answer is null — the caller says why, with what the
  /// engine wrote to stderr.
  static Future<HivemindProcess?> start(
    UciProcess process, {
    Duration patience = const Duration(seconds: 90),
    void Function(String note)? onPreparing,
  }) async {
    final engine = HivemindProcess._(process, onPreparing);
    try {
      engine._send('uci');
      await engine._expect('uciok').timeout(patience);
      for (final MapEntry(:key, :value) in hivemindOptions.entries) {
        engine._set(key, value);
      }
      await engine._ready(const Duration(minutes: 1));
      return engine;
    } on TimeoutException {
      await process.kill();
      return null;
    } on EngineFailure {
      await process.kill();
      return null;
    }
  }

  final UciProcess _process;
  final void Function(String note)? _onPreparing;
  final _exited = Completer<EngineExit>();
  bool _unresponsive = false;
  Future<void> _queue = Future.value();

  String _backend = 'Hivemind 3';
  @override
  String get backend => _backend;

  /// Whether a search is under way, and whether it was asked to stop before
  /// its `go` went out.
  bool _searching = false;
  bool _cut = false;

  /// Each option's value as last sent, so an unchanged one is not sent.
  final _options = <String, String>{};
  ({String token, Completer<void> done})? _awaited;
  _Collecting? _collecting;

  @override
  int get pid => _process.pid;

  @override
  Future<EngineExit> get exited => _exited.future;

  @override
  Future<HivemindAnswer> search(
    HivemindQuestion question, {
    HivemindReports? onReport,
  }) {
    final answer = _queue.then((_) => _run(question, onReport));
    _queue = answer.then((_) {});
    return answer;
  }

  Future<HivemindAnswer> _run(
    HivemindQuestion question,
    HivemindReports? onReport,
  ) async {
    if (_exited.isCompleted || _unresponsive) {
      return const HivemindFailed(_gone);
    }
    _searching = true;
    _cut = false;
    try {
      // The search tree is one team's; another team's search starts afresh.
      final team = teamOption(question.team);
      if (_options['Team'] != team) _send('ucinewgame');
      _set('Team', team);
      _set('TimeLeadMs', '${question.clocks.leadMs(question.team)}');
      await _ready(const Duration(minutes: 1));
      _send('position fen ${question.position.dualFen}');
      final collecting = _collecting = _Collecting(
        time: question.time,
        onReport: onReport,
      );
      _send('go movetime ${question.time.inMilliseconds}');
      if (_cut) _stopCollecting(collecting);
      final answer = await collecting.done.future;
      // Not to ponder on: the next search, or nothing, comes next.
      _send('stop');
      return answer;
    } on TimeoutException {
      log.e('search on Hivemind', 'no bestmove; killed');
      _unresponsive = true;
      await _process.kill();
      return const HivemindFailed('Hivemind stopped answering.');
    } on EngineFailure catch (error) {
      log.e('search on Hivemind', error);
      return HivemindFailed(error.message);
    } finally {
      _collecting?.dispose();
      _collecting = null;
      _searching = false;
    }
  }

  void _set(String name, String value) {
    if (_options[name] == value) return;
    _options[name] = value;
    _send('setoption name $name value $value');
  }

  @override
  void stop() {
    if (!_searching || _cut) return;
    _cut = true;
    if (_collecting case final collecting?) _stopCollecting(collecting);
  }

  void _stopCollecting(_Collecting collecting) {
    collecting.stop();
    _send('stop');
  }

  @override
  Future<void> quit() async {
    if (_exited.isCompleted) return;
    _send('stop');
    _send('quit');
    await exited.timeout(
      const Duration(seconds: 5),
      onTimeout: () async {
        _unresponsive = true;
        await _process.kill();
        return EngineExit.unresponsive;
      },
    );
  }

  Future<void> _ready(Duration patience) {
    _send('isready');
    return _expect('readyok').timeout(patience);
  }

  Future<void> _expect(String token) {
    final done = Completer<void>();
    _awaited = (token: token, done: done);
    return done.future;
  }

  void _send(String line) => _process.send(line);

  void _onLine(String raw) {
    final line = raw.trim();
    _hearStart(line);
    final awaited = _awaited;
    if (awaited != null && line == awaited.token) {
      _awaited = null;
      awaited.done.complete();
    } else if (line.startsWith('bestmove')) {
      _collecting?.finish(line);
    } else if (line.startsWith('info ')) {
      _collecting?.add(line);
    }
  }

  /// What the engine says about itself while it loads: its backend, and
  /// TensorRT building an engine for this GPU.
  void _hearStart(String line) {
    final backend = RegExp(r'backend (.+?) model ').firstMatch(line);
    if (backend != null) {
      _backend = backend[1]!;
      log.i('Hivemind: $line');
    } else if (line.contains('Building TensorRT engine') ||
        line.contains('TensorRT cache is missing')) {
      log.i('Hivemind: $line');
      _onPreparing?.call(
        'Building the TensorRT engine for this GPU. The first start takes '
        'several minutes.',
      );
    } else if (line.contains('CUDA context is unrecoverable')) {
      log.e('Hivemind', line);
    }
  }

  void _onExit() {
    const failure = EngineFailure(_gone);
    _awaited?.done.completeError(failure);
    _awaited = null;
    _collecting?.fail(failure);
    _exited.complete(
      _unresponsive ? EngineExit.unresponsive : EngineExit.ended,
    );
  }
}

const _gone = 'Hivemind stopped.';

/// The output of one search, read as it comes and handed on each time what
/// it shows changes; the answer is what it shows at `bestmove`.
final class _Collecting {
  _Collecting({required Duration time, this.onReport}) {
    _watch(time + const Duration(minutes: 1));
  }

  final HivemindReports? onReport;
  final done = Completer<HivemindAnswer>();
  final _reader = HivemindReader();
  Timer? _watchdog;

  /// How long a stopped search may take to print `bestmove`; only a wedged
  /// engine runs past this.
  static const stopGrace = Duration(seconds: 30);

  void stop() => _watch(stopGrace);

  void add(String line) {
    if (_reader.read(line)) onReport?.call(_reader.report);
  }

  void _watch(Duration limit) {
    _watchdog?.cancel();
    _watchdog = Timer(limit, () {
      if (!done.isCompleted) done.completeError(TimeoutException(null));
    });
  }

  void finish(String line) {
    if (done.isCompleted) return;
    final best = parseJointBestMove(line);
    done.complete(
      best == null
          ? HivemindFailed('Hivemind answered something else: $line')
          : HivemindSearched(best: best, report: _reader.report),
    );
  }

  void fail(EngineFailure failure) {
    if (!done.isCompleted) done.completeError(failure);
  }

  void dispose() => _watchdog?.cancel();
}
