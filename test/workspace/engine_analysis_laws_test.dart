// The board's analysis over real UCI plumbing (`EngineSupervisor`,
// `UciEngine`, `EngineAnalysis`, `EngineJobs`) and a scripted process that
// answers truthfully, badly, late, twice or not at all, and dies or hangs
// whenever it likes, while the board, the settings and the jobs move on.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pv_text.dart';
import 'package:chess_auto_prep/engines/engine_line.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:dartchess/dartchess.dart' hide File;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/props.dart';
import '../support/session_fixture.dart';

/// Shuffles that repeat, a road that meets another, a mate and a stalemate.
const _game = '''
[Event "Everything"]
[Result "*"]

1. e4 (1. Nf3 Nf6 2. Ng1 Ng8 3. Nf3 Nf6 4. Ng1 Ng8) (1. f3 e5 2. g4 Qh4#)
1... e5 2. Nf3 Nc6 (2... Nf6 3. Ng1 Ng8 4. Nf3) 3. Bc4 Bc5 4. O-O Nf6
5. Qe2 -- 6. d3 *
''';

/// The threads the board's engine is started with, and has beside a job.
const _own = 8;
const _shared = 2;

/// What the engine truly thinks of a line in [position], from White's side.
int _truth(Fen position, int multiPv) =>
    stableScore(position.value) - multiPv * 7;

int stableScore(String text) {
  var sum = 17;
  for (final unit in text.codeUnits) {
    sum = (sum * 31 + unit) & 0xFFFFF;
  }
  return sum % 400 - 200;
}

/// How a process behaves from its start.
enum _Kind { good, silent, dead, refused, slow }

/// One engine process, played by the test: it holds the position it was
/// sent and searches it until told to stop.
final class _Process implements Process {
  _Process(this.kind, this.pid) {
    if (kind == _Kind.dead) Timer(const Duration(milliseconds: 5), die);
  }

  final _Kind kind;
  @override
  final int pid;

  final _out = StreamController<List<int>>();
  final _exit = Completer<int>();
  late final _in = _Input(_heard);

  Fen? position;
  bool searching = false;
  int multiPv = 1;
  int threads = 1;
  bool hung = false;
  bool get gone => _exit.isCompleted;

  /// What it was told that no engine may be: a second search, or an option
  /// or a position in the middle of one.
  final broken = <String>[];
  Timer? _talk;
  int _depth = 0;
  int? _limit;

  @override
  IOSink get stdin => _in;
  @override
  Stream<List<int>> get stdout => _out.stream;
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  Future<int> get exitCode => _exit.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    die();
    return true;
  }

  void die() {
    if (gone) return;
    _talk?.cancel();
    searching = false;
    _exit.complete(0);
    unawaited(_out.close());
    unawaited(_in.close());
  }

  void write(String text) {
    if (!gone) _out.add(utf8.encode(text));
  }

  void say(String line) => write('$line\n');

  void _heard(String line) {
    if (gone || hung || kind == _Kind.silent) return;
    if (kind == _Kind.slow) {
      Timer(const Duration(milliseconds: 40), () => _answer(line));
    } else {
      _answer(line);
    }
  }

  void _answer(String line) {
    if (gone || hung) return;
    final words = line.split(' ');
    if (searching && const {'go', 'position', 'setoption'}.contains(words[0])) {
      broken.add(line);
    }
    switch (words) {
      case ['uci']:
        say('id name Wild 1');
        say('option name Threads type spin default 1 min 1 max 512');
        say('option name Hash type spin default 16 min 1 max 4096');
        say('option name MultiPV type spin default 1 min 1 max 256');
        say('uciok');
      case ['isready']:
        say('readyok');
      case ['setoption', 'name', 'MultiPV', 'value', final value]:
        multiPv = int.parse(value);
      case ['setoption', 'name', 'Threads', 'value', final value]:
        threads = int.parse(value);
      case ['position', 'fen', ...final rest]:
        position = _played(rest);
      case ['go', 'infinite']:
        _search(null);
      case ['go', 'depth', final depth]:
        _search(int.parse(depth));
      case ['stop']:
        if (searching) Timer(const Duration(milliseconds: 3), finish);
      case ['quit']:
        die();
    }
  }

  /// The position `fen <FEN> [moves …]` comes to; a move that is not legal
  /// there is one more thing no engine may be told.
  Fen _played(List<String> rest) {
    final fen = Fen(rest.take(6).join(' '));
    final line = pvMoves(fen, rest.skip(7).toList());
    if (line.length != (rest.length > 7 ? rest.length - 7 : 0)) {
      broken.add('position ${rest.join(' ')}');
    }
    return line.isEmpty ? fen : line.last.after;
  }

  void _search(int? limit) {
    searching = true;
    _limit = limit;
    _depth = 0;
    _talk?.cancel();
    _think();
  }

  void _think() {
    if (hung || !searching) return;
    _depth++;
    for (var n = 1; n <= multiPv; n++) {
      say(truth(n));
    }
    if (_limit case final limit?) {
      if (_depth >= limit) return finish();
      _talk = Timer(const Duration(milliseconds: 5), _think);
      return;
    }
    // Slower as it goes deeper, as engines are.
    _talk = Timer(Duration(milliseconds: 5 << _depth.clamp(0, 9)), _think);
  }

  /// A true line about the position it is on.
  String truth(int n) {
    final fen = position!;
    final moves = _legal(fen);
    final score = _truth(fen, n) * (fen.whiteToMove ? 1 : -1);
    final pv = moves.isEmpty ? '' : ' pv ${moves[n % moves.length]}';
    return 'info depth $_depth multipv $n score cp $score nodes 9$pv';
  }

  void finish() {
    if (!searching || hung || gone) return;
    searching = false;
    _talk?.cancel();
    say('bestmove ${_legal(position!).firstOrNull ?? '(none)'}');
  }

  static List<String> _legal(Fen fen) {
    final at = Chess.fromSetup(Setup.parseFen(fen.value));
    return [
      for (final MapEntry(key: from, value: tos) in at.legalMoves.entries)
        for (final to in tos.squares)
          if (at.board.roleAt(from) == Role.knight ||
              at.board.roleAt(from) == Role.bishop)
            NormalMove(from: from, to: to).uci,
    ];
  }
}

/// The process's standard input, a line at a time.
final class _Input implements IOSink {
  _Input(this._heard);
  final void Function(String) _heard;

  @override
  void writeln([Object? line = '']) => _heard('$line');
  @override
  Future<void> close() async {}
  @override
  Future<void> get done => Completer<void>().future;
  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

/// One thing that happens; [n] picks which of its kind.
typedef _Step = ({_Do what, int n});

enum _Do {
  move,
  wait,
  shortWait,
  on,
  off,
  lines,
  threat, //
  hide,
  show,
  takeJob,
  releaseJob, //
  truth,
  stale,
  junk,
  again,
  endEarly,
  hang,
  die,
}

final _steps = listOf(
  Generator<_Step>(
    (r) => (
      // The engine misbehaves for good now and then, not every other step.
      what: r.chance(5)
          ? r.pick(const [_Do.hang, _Do.die])
          : r.pick(_Do.values.sublist(0, _Do.hang.index)),
      n: r.nextInt(100),
    ),
    shrinker: (s) sync* {
      if (s.what != _Do.move) yield (what: _Do.move, n: 0);
      if (s.n > 0) yield (what: s.what, n: 0);
    },
  ),
  min: 1,
  max: 40,
);

/// The steps, and how the first processes behave; later ones are good.
typedef _Case = ({List<_Step> steps, List<_Kind> kinds});

final _cases = Generator<_Case>(
  (r) => (
    steps: _steps.sample(r),
    kinds: [
      for (var i = 0; i < 3; i++)
        r.chance(70) ? _Kind.good : r.pick(_Kind.values),
    ],
  ),
  shrinker: (c) sync* {
    for (final steps in _steps.shrink(c.steps)) {
      yield (steps: steps, kinds: c.kinds);
    }
    for (var i = 0; i < c.steps.length; i++) {
      yield (steps: [...c.steps]..removeAt(i), kinds: c.kinds);
    }
    for (final (i, kind) in c.kinds.indexed) {
      if (kind == _Kind.good) continue;
      yield (steps: c.steps, kinds: [...c.kinds]..[i] = _Kind.good);
    }
  },
);

_Case _allGood(List<_Step> steps) =>
    (steps: steps, kinds: [_Kind.good, _Kind.good, _Kind.good]);

const _junk = [
  'info', 'info depth', 'info depth x score cp 5 pv e2e4', //
  'info depth 9 multipv 1 score cp', 'info depth 9 score mate',
  'info depth 9 multipv 0 score cp 31 pv e2e4',
  'info depth 9 multipv 99 score cp 31 pv e2e4',
  'info string depth 5 score cp 900 pv a2a4', 'readyok', 'uciok', '', '   ',
  'info depth 9 multipv 1 score cp 31 lowerbound pv e2e4',
  'Illegal instruction', 'bestmovee2e4', 'id', 'option name',
];

/// The parts of one case and what is checked of them after every step.
final class _Bench {
  _Bench(this.async, this.session, this.kinds) {
    analysis.addListener(_told);
    analysis.threat.addListener(_told);
  }

  /// What was wrong when somebody was told something; thrown by the next
  /// step, since a notifier reports its listeners' errors and goes on.
  Object? _wrong;

  void _told() {
    try {
      _check();
    } on Object catch (error) {
      _wrong ??= error;
    }
  }

  final FakeAsync async;
  final DocumentSession session;
  final List<_Kind> kinds;
  final processes = <_Process>[];
  late final supervisor = EngineSupervisor(startProcess: _spawn);
  late final analysis = EngineAnalysis(
    session,
    () => supervisor.start('wild', options: const {'Threads': '$_own'}),
  );
  late final jobs = EngineJobs(analysis, boardCores: () => _shared);
  final _holders = [Object(), Object()];
  final _job = Object();
  bool disposed = false;

  Future<Process> _spawn(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    final n = processes.length;
    final kind = n < kinds.length ? kinds[n] : _Kind.good;
    if (kind == _Kind.refused) {
      kinds[n] = _Kind.good;
      throw const ProcessException('wild', []);
    }
    processes.add(_Process(kind, n + 1));
    return processes.last;
  }

  _Process? get engine => processes.lastOrNull;

  void _check() {
    expect(disposed, isFalse, reason: 'told after dispose');
    final at = analysis.position;
    if (analysis.threat.value case final threat?) {
      expect(threat.fen, at, reason: 'a threat for another position');
      expect(analysis.threatShown, isTrue);
    }
    final snapshot = analysis.snapshot;
    if (snapshot == null) return;
    expect(snapshot.fen, at, reason: 'lines for another position');
    expect(analysis.enabled, isTrue, reason: 'lines with the engine off');
    expect(analysis.paused, isFalse, reason: 'lines while they are hidden');
    final numbers = [for (final line in snapshot.lines) line.multiPv];
    expect(numbers, [...numbers.toSet()]..sort());
    for (final line in snapshot.lines) {
      expect(line.multiPv, inInclusiveRange(1, analysis.multiPv));
      expect(pvMoves(at, line.pv), hasLength(line.pv.length));
      expect(line.score, Centipawns(_truth(at, line.multiPv)));
    }
  }

  void run(_Step step) {
    final (:what, :n) = step;
    final cursor = session.cursor;
    switch (what) {
      case _Do.move:
        [
          cursor.forward, cursor.back, cursor.toEnd, cursor.toStart, //
          cursor.enterVariation, cursor.forward,
          () => cursor.goTo(cursor.value.parent.child(n % 3)),
        ][n % 7]();
      case _Do.wait:
        async.elapse(Duration(milliseconds: 60 * n));
      case _Do.shortWait:
        async.elapse(Duration(milliseconds: n % 12));
      case _Do.on:
        unawaited(analysis.turn(true));
      case _Do.off:
        unawaited(analysis.turn(false));
      case _Do.lines:
        analysis.setLines(1 + n % 5);
      case _Do.threat:
        analysis.showThreat(n.isEven);
      case _Do.hide:
        analysis.pause(_holders[n % 2], 'Hidden');
      case _Do.show:
        analysis.resume(_holders[n % 2]);
      case _Do.takeJob:
        jobs.take(
          _job,
          'working',
          kind: EngineJobKind.values[n % EngineJobKind.values.length],
        );
      case _Do.releaseJob:
        jobs.release(_job);
      case _Do.truth:
        if (engine case final e? when e.searching && !e.hung) {
          final line = e.truth(1 + n % e.multiPv);
          // In two pieces, as a pipe may hand it over.
          e.write(line.substring(0, n % line.length));
          async.flushMicrotasks();
          e.say(line.substring(n % line.length));
        }
      case _Do.stale:
        // Something about a position it was on, with no search under way.
        if (engine case final e? when !e.searching && e.position != null) {
          e.say('info depth 9 multipv 1 score cp 31 pv g1f3');
        }
      case _Do.junk:
        if (engine case final e? when n < 30 && e.searching && !e.hung) {
          // Moves broken off, or nobody can play.
          final line = e.truth(1);
          final at = line.indexOf(' pv ');
          if (at < 0) return;
          e.say(
            n.isEven
                ? '$line zz a1a1'
                : line.substring(0, at + 4 + n % (line.length - at - 3)),
          );
        } else {
          engine?.say(_junk[n % _junk.length]);
        }
      case _Do.again:
        // `bestmove` twice over.
        if (engine case final e? when e.searching && !e.hung) {
          e.finish();
          e.say('bestmove e2e4');
        }
      case _Do.endEarly:
        engine?.finish();
      case _Do.hang:
        engine?.hung = true;
      case _Do.die:
        engine?.die();
    }
    async.flushMicrotasks();
    _checkNow();
  }

  void _checkNow() {
    if (_wrong case final wrong?) throw wrong;
    _check();
  }

  /// Everything is let go and the cursor moved once, which is when a hung
  /// engine is found out: lines come, or the pane says why not.
  void settle() {
    jobs.release(_job);
    _holders.forEach(analysis.resume);
    session.cursor.toStart();
    if (analysis.state is EngineOff) unawaited(analysis.enable());
    async.elapse(const Duration(seconds: 2));
    session.cursor.forward();
    async.elapse(const Duration(seconds: 20));
    _checkNow();
    switch (analysis.state) {
      case EngineRunning():
        final snapshot = analysis.snapshot;
        expect(snapshot, isNotNull, reason: 'running and saying nothing');
        final e = engine!;
        expect(e.position, analysis.position);
        expect(e.threads, _own, reason: 'its own threads again');
        expect(e.multiPv, analysis.multiPv);
      case EngineFailed(:final reason):
        expect(reason, isNotEmpty);
      case final other:
        fail('left $other');
    }
    kinds.fillRange(0, kinds.length, _Kind.good);
    unawaited(analysis.disable());
    unawaited(analysis.enable());
    async.elapse(const Duration(seconds: 3));
    _checkNow();
    expect(analysis.snapshot, isNotNull, reason: 'switched off and on again');
  }

  void close() {
    analysis.dispose();
    jobs.dispose();
    disposed = true;
    var closed = false;
    unawaited(supervisor.dispose().then((_) => closed = true));
    async.elapse(const Duration(seconds: 20));
    expect(closed, isTrue);
    if (_wrong case final wrong?) throw wrong;
    for (final (n, process) in processes.indexed) {
      expect(process.gone, isTrue, reason: 'process ${n + 1} outlived the app');
      expect(process.broken, isEmpty, reason: 'told process ${n + 1}');
    }
    expect(supervisor.pids, isEmpty);
    expect(async.pendingTimers, isEmpty);
  }
}

void main() {
  late DocumentSession session;
  setUpAll(() async => session = (await openSession(_game)).session);

  forAll(
    'the analysis keeps to the board whatever the engine does',
    _cases,
    (c) {
      session.cursor.goTo(const NodePath.root());
      fakeAsync((async) {
        final bench = _Bench(async, session, [...c.kinds]);
        unawaited(bench.analysis.enable());
        async.flushMicrotasks();
        c.steps.forEach(bench.run);
        bench
          ..settle()
          ..close();
      });
    },
    runs: 300,
    timeout: const Timeout(Duration(minutes: 9)),
    regressions: [
      // Whoever was told that the threat went found the lines of the position
      // before, or lines that were being hidden.
      _allGood([(what: _Do.threat, n: 38)]),
      _allGood([
        (what: _Do.threat, n: 56),
        (what: _Do.wait, n: 46),
        (what: _Do.hide, n: 33),
      ]),
      // `bestmovee2e4` ended a search the engine was still on.
      _allGood([(what: _Do.junk, n: 31)]),
    ],
  );
}
