// The conversation with a Hivemind 3 process: the handshake and its
// options, one search for one team on both boards, stopping, and an engine
// that says nothing or goes.
import 'dart:async';

import 'package:chess_auto_prep/chess/bughouse/hivemind.dart';
import 'package:chess_auto_prep/chess/bughouse/table.dart';
import 'package:chess_auto_prep/engines/engine.dart';
import 'package:chess_auto_prep/engines/hivemind_engine.dart';
import 'package:chess_auto_prep/engines/uci_process.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

/// A Hivemind that answers the way the real one does: what it runs on and
/// `uciok`, `readyok`, then the lines the test gives each `go`.
final class AnsweringProcess implements UciProcess {
  AnsweringProcess({this.silent = false, this.loading = const []});

  /// Says nothing at all, as a binary that never reaches `main`.
  final bool silent;

  /// What the engine prints while it loads, before `uciok`.
  final List<String> loading;
  final sent = <String>[];
  final _out = StreamController<String>();
  bool killed = false;

  /// What the next `go` prints; left unset, the search runs until `stop`,
  /// which prints [onStop].
  List<String>? next;
  List<String> onStop = const ['bestmove (e2e4,pass)'];
  bool _searching = false;

  /// While set, `isready` waits for [ready].
  bool holdReady = false;
  int _readyOwed = 0;

  /// Answers every `isready` held.
  void ready() {
    for (; _readyOwed > 0; _readyOwed--) {
      say('readyok');
    }
  }

  @override
  int get pid => 4343;

  @override
  Stream<String> get lines => _out.stream;

  @override
  void send(String line) {
    sent.add(line);
    if (silent || _out.isClosed) return;
    if (line == 'uci') {
      loading.forEach(say);
      say('id name Hivemind 3.0.3');
      say('option name Team type combo default white var white var black');
      say('uciok');
    } else if (line == 'isready') {
      if (holdReady) {
        _readyOwed++;
      } else {
        say('readyok');
      }
    } else if (line.startsWith('go')) {
      final printed = next;
      next = null;
      _searching = printed == null;
      printed?.forEach(say);
    } else if (line == 'stop' && _searching) {
      _searching = false;
      onStop.forEach(say);
    } else if (line == 'quit') {
      crash();
    }
  }

  void say(String line) => scheduleMicrotask(() {
    if (!_out.isClosed) _out.add(line);
  });

  /// The process goes: its output ends.
  void crash() => scheduleMicrotask(_out.close);

  @override
  Future<void> kill() async {
    killed = true;
    crash();
  }
}

HivemindQuestion ask({
  Team team = Team.ab,
  TableClocks clocks = const TableClocks.level(Duration(minutes: 3)),
  Duration time = const Duration(seconds: 10),
}) => (position: TablePosition.initial, team: team, clocks: clocks, time: time);

const _cpu =
    'info string backend ONNX Runtime (CPU) model /engines/model.onnx '
    'threads 2';

void main() {
  Future<HivemindProcess> started(AnsweringProcess process) async =>
      (await HivemindProcess.start(process))!;

  /// What was sent after the handshake.
  List<String> since(AnsweringProcess process, int from) =>
      process.sent.sublist(from);

  group('starting', () {
    test('handshakes, sets every option once and waits until ready', () async {
      final process = AnsweringProcess(loading: const [_cpu]);
      final engine = await started(process);
      expect(process.sent, [
        'uci',
        for (final MapEntry(:key, :value) in hivemindOptions.entries)
          'setoption name $key value $value',
        'isready',
      ]);
      expect(engine.backend, 'ONNX Runtime (CPU)');
      expect(engine.pid, 4343);
    });

    test(
      'searches for a fixed time, by the clock model, without pondering',
      () {
        expect(hivemindOptions['Ponder'], 'false');
        expect(hivemindOptions['TimeModel'], 'clock');
        expect(hivemindOptions['RootMoveTimeMs'], '0');
        expect(hivemindOptions.keys, isNot(contains('MateProbe')));
      },
    );

    test(
      'an engine that never says what it runs on is still Hivemind 3',
      () async {
        final engine = await started(AnsweringProcess());
        expect(engine.backend, 'Hivemind 3');
      },
    );

    test('a first GPU start says it is building its TensorRT engine', () async {
      final notes = <String>[];
      final process = AnsweringProcess(
        loading: const [
          'info string TensorRT cache is missing; building engines',
          'info string backend TensorRT model /gpu/model.onnx',
        ],
      );
      final engine = await HivemindProcess.start(
        process,
        onPreparing: notes.add,
      );
      expect(engine!.backend, 'TensorRT');
      expect(notes.single, startsWith('Building the TensorRT engine'));
    });

    test('an engine that says nothing is killed, and the start is null', () {
      fakeAsync((time) {
        final process = AnsweringProcess(silent: true);
        HivemindProcess? engine;
        var answered = false;
        unawaited(
          HivemindProcess.start(
            process,
            patience: const Duration(seconds: 20),
          ).then((value) {
            engine = value;
            answered = true;
          }),
        );
        time.elapse(const Duration(seconds: 19));
        expect(answered, isFalse);
        time.elapse(const Duration(seconds: 2));
        expect(answered, isTrue);
        expect(engine, isNull);
        expect(process.killed, isTrue);
      });
    });

    test('an engine that exits without a word is null at once', () async {
      final process = AnsweringProcess(silent: true)..crash();
      expect(await HivemindProcess.start(process), isNull);
    });
  });

  group('a search', () {
    test('sets the team and its lead, then the table, then thinks for the '
        'time; the answer is followed by stop', () async {
      final process = AnsweringProcess();
      final engine = await started(process);
      final from = process.sent.length;
      process.next = const [
        'info depth 4 multipv 1 score cp 35 nodes 348 pv (e2e4,pass) (pass,d7d5)',
        'info depth 4 multipv 2 score cp 20 nodes 120 pv (d2d4,pass)',
        'bestmove (e2e4,pass)',
      ];
      final answer = await engine.search(
        ask(
          clocks: const TableClocks(
            a: Duration(seconds: 100),
            b: Duration(seconds: 90),
            c: Duration(seconds: 90),
            d: Duration(seconds: 40),
          ),
          time: const Duration(seconds: 4),
        ),
      );
      expect(since(process, from), [
        'ucinewgame',
        'setoption name Team value white',
        'setoption name TimeLeadMs value 60000',
        'isready',
        'position fen ${TablePosition.initial.dualFen}',
        'go movetime 4000',
        'stop',
      ]);
      final searched = answer as HivemindSearched;
      expect((searched.best as JointPlay).action, (one: 'e2e4', two: null));
      expect(searched.report.nodes, 348);
      expect(searched.report.lines.map((line) => line.cp), [35, 20]);
    });

    test('only the position is sent, never the moves that led to it', () async {
      final process = AnsweringProcess();
      final engine = await started(process);
      process.next = const ['bestmove (e2e4,pass)'];
      await engine.search(ask());
      final position = process.sent.singleWhere(
        (line) => line.startsWith('position'),
      );
      expect(position, isNot(contains('moves')));
      expect(position, contains('|'));
    });

    test('the same team again sends neither its team nor an unchanged lead; '
        'the other team starts a new game', () async {
      final process = AnsweringProcess();
      final engine = await started(process);
      process.next = const ['bestmove (e2e4,pass)'];
      await engine.search(ask());
      var from = process.sent.length;
      process.next = const ['bestmove (e2e4,pass)'];
      await engine.search(ask());
      expect(since(process, from), [
        'isready',
        'position fen ${TablePosition.initial.dualFen}',
        'go movetime 10000',
        'stop',
      ]);
      from = process.sent.length;
      process.next = const ['bestmove (pass,e2e4)'];
      await engine.search(ask(team: Team.cd));
      expect(since(process, from).take(3), [
        'ucinewgame',
        'setoption name Team value black',
        'isready',
      ]);
    });

    test('hands on what it shows each time a line comes', () async {
      final process = AnsweringProcess();
      final engine = await started(process);
      process.next = const [
        'info string searching',
        'info depth 2 multipv 1 score cp 10 nodes 50 pv (e2e4,pass)',
        'info depth 3 multipv 1 score cp 12 nodes 150 pv (e2e4,pass)',
        'bestmove (e2e4,pass)',
      ];
      final seen = <int>[];
      await engine.search(ask(), onReport: (report) => seen.add(report.nodes));
      expect(seen, [50, 150]);
    });

    test('bestmove (none) is a game the engine holds over', () async {
      final process = AnsweringProcess();
      final engine = await started(process);
      process.next = const ['bestmove (none)'];
      final answer = await engine.search(ask()) as HivemindSearched;
      expect(answer.best, isA<JointOver>());
      expect(answer.report.lines, isEmpty);
    });

    test('an answer that is no joint move fails in words', () async {
      final process = AnsweringProcess();
      final engine = await started(process);
      process.next = const ['bestmove e2e4'];
      final answer = await engine.search(ask()) as HivemindFailed;
      expect(answer.reason, 'Hivemind answered something else: bestmove e2e4');
    });

    test('questions are answered one at a time, in the order asked', () async {
      final process = AnsweringProcess();
      final engine = await started(process);
      final from = process.sent.length;
      final first = engine.search(ask());
      final second = engine.search(ask(team: Team.cd));
      await pumpEventQueue();
      // The first runs until it is stopped; the second has sent nothing.
      expect(
        since(process, from).where((l) => l.startsWith('go')),
        hasLength(1),
      );
      expect(since(process, from), isNot(contains(contains('black'))));
      engine.stop();
      expect(await first, isA<HivemindSearched>());
      process.next = const ['bestmove (pass,e7e5)'];
      await pumpEventQueue();
      engine.stop();
      expect(await second, isA<HivemindSearched>());
      expect(
        since(process, from).where((l) => l.startsWith('go')),
        hasLength(2),
      );
    });
  });

  group('stopping', () {
    test(
      'cuts the search short: its answer still comes, with what it found',
      () async {
        final process = AnsweringProcess()
          ..onStop = const [
            'info depth 2 multipv 1 score cp 10 nodes 50 pv (d2d4,pass)',
            'bestmove (d2d4,pass)',
          ];
        final engine = await started(process);
        final answer = engine.search(ask());
        await pumpEventQueue();
        engine
          ..stop()
          // A second stop of the same search sends nothing more.
          ..stop();
        final searched = await answer as HivemindSearched;
        expect((searched.best as JointPlay).action.one, 'd2d4');
        expect(searched.report.nodes, 50);
        // One stop to cut it, one after the answer so it does not ponder on.
        expect(process.sent.where((line) => line == 'stop'), hasLength(2));
      },
    );

    test(
      'before the search has gone out, it is stopped as soon as it does',
      () async {
        final process = AnsweringProcess();
        final engine = await started(process);
        process.holdReady = true;
        final answer = engine.search(ask());
        await pumpEventQueue();
        expect(process.sent, isNot(contains(startsWith('go'))));
        engine.stop();
        process
          ..holdReady = false
          ..ready();
        expect(await answer, isA<HivemindSearched>());
        final go = process.sent.indexWhere((line) => line.startsWith('go'));
        expect(process.sent[go + 1], 'stop');
      },
    );

    test('with nothing searching, stop sends nothing', () async {
      final process = AnsweringProcess();
      final engine = await started(process);
      final from = process.sent.length;
      engine.stop();
      expect(since(process, from), isEmpty);
    });
  });

  group('an engine that goes', () {
    test(
      'mid-search fails that search in words, and every one after it',
      () async {
        final process = AnsweringProcess();
        final engine = await started(process);
        final answer = engine.search(ask());
        await pumpEventQueue();
        process.crash();
        expect((await answer as HivemindFailed).reason, 'Hivemind stopped.');
        expect(await engine.exited, EngineExit.ended);
        final from = process.sent.length;
        final next = await engine.search(ask()) as HivemindFailed;
        expect(next.reason, 'Hivemind stopped.');
        expect(since(process, from), isEmpty);
      },
    );

    test('that never answers a search is killed a minute past its time', () {
      fakeAsync((time) {
        final process = AnsweringProcess();
        HivemindProcess? engine;
        unawaited(HivemindProcess.start(process).then((e) => engine = e));
        time.flushMicrotasks();
        process.onStop = const [];
        HivemindAnswer? answer;
        unawaited(engine!.search(ask()).then((value) => answer = value));
        time.elapse(const Duration(seconds: 69));
        expect(answer, isNull);
        time.elapse(const Duration(seconds: 2));
        expect(
          (answer! as HivemindFailed).reason,
          'Hivemind stopped answering.',
        );
        expect(process.killed, isTrue);
        EngineExit? exit;
        unawaited(engine!.exited.then((value) => exit = value));
        time.flushMicrotasks();
        expect(exit, EngineExit.unresponsive);
      });
    });

    test('that ignores a stop is given thirty seconds, then killed', () {
      fakeAsync((time) {
        final process = AnsweringProcess()..onStop = const [];
        HivemindProcess? engine;
        unawaited(HivemindProcess.start(process).then((e) => engine = e));
        time.flushMicrotasks();
        HivemindAnswer? answer;
        unawaited(engine!.search(ask()).then((value) => answer = value));
        time.flushMicrotasks();
        engine!.stop();
        time.elapse(const Duration(seconds: 29));
        expect(answer, isNull);
        time.elapse(const Duration(seconds: 2));
        expect(answer, isA<HivemindFailed>());
        expect(process.killed, isTrue);
      });
    });
  });

  group('quitting', () {
    test('stops whatever runs and asks the engine to quit', () async {
      final process = AnsweringProcess();
      final engine = await started(process);
      final from = process.sent.length;
      await engine.quit();
      expect(since(process, from), ['stop', 'quit']);
      expect(await engine.exited, EngineExit.ended);
      expect(process.killed, isFalse);
      // Again is nothing.
      await engine.quit();
      expect(since(process, from), ['stop', 'quit']);
    });
  });
}
