// The Bughouse mode's engine owner over the real Hivemind 3 named by
// `HIVEMIND_BIN`: the single-file CPU executable the app bundles. Started
// the way the app starts it, through the engine supervisor. Without the
// variable none of it runs.
import 'dart:async';
import 'dart:io';

import 'package:chess_auto_prep/chess/bughouse/hivemind.dart';
import 'package:chess_auto_prep/chess/bughouse/hivemind_options.dart';
import 'package:chess_auto_prep/chess/bughouse/table.dart';
import 'package:chess_auto_prep/chess/bughouse/table_setup.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/hivemind_engine.dart';
import 'package:chess_auto_prep/features/bughouse/bughouse_lab.dart';
import 'package:chess_auto_prep/features/bughouse/lab_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

final _bin = Platform.environment['HIVEMIND_BIN'] ?? '';
final Object _skip = _bin.isEmpty
    ? 'set HIVEMIND_BIN to the bundled Hivemind 3 executable to run it'
    : false;

/// A drop or a move as the engine writes one.
final _uci = RegExp(r'^([a-h][1-8][a-h][1-8][qrbn]?|[PNBRQ]@[a-h][1-8])$');

/// Scholar's mate on board 1: the queen on f7 is guarded and touches the
/// king, so no drop saves Black (C) whatever comes across from board 2.
const _mated =
    'r1bqkb1r/pppp1Qpp/2n2n2/4p3/2B1P3/8/PPPP1PPP/RNB1K1NR[] b KQkq - 0 4';

/// The mate with C's partner D on move on board 2: C + D still have a move.
const _matedPartnerMoves =
    '$_mated|rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR[] w KQkq - 0 1';

/// The mate with B on move on board 2: C + D have no move anywhere.
const _matedNoMove =
    '$_mated|rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR[] b KQkq - 0 1';

void main() {
  late EngineSupervisor engines;
  late BughouseLab lab;
  late LabEngine engine;
  late ValueNotifier<HivemindOptions> options;
  final started = <int>[];

  setUp(() {
    engines = EngineSupervisor();
    lab = BughouseLab();
    started.clear();
    options = ValueNotifier(HivemindOptions.defaults.copyWith(thinkSeconds: 2));
    final path = p.absolute(_bin);
    engine = LabEngine(
      lab: lab,
      options: () => options.value,
      settingsChanged: options,
      startEngine: (preparing, _) async {
        final start = await engines.startHivemind((
          executable: path,
          directory: p.dirname(path),
          gpu: false,
        ), onPreparing: preparing);
        if (start case HivemindStarted(:final HivemindProcess engine)) {
          started.add(engine.pid);
        }
        return start;
      },
    );
  });

  tearDown(() async {
    engine.dispose();
    lab.dispose();
    options.dispose();
    await engines.dispose();
    for (final pid in started) {
      expect(_alive(pid), isFalse, reason: 'Hivemind $pid outlived the app');
    }
  });

  /// The lines once the searches of the table on screen rest.
  Future<LinesOn> rested() async {
    final done = Completer<void>();
    void check() {
      if (done.isCompleted) return;
      switch (engine.lines) {
        case LinesOn(thinking: false, :final position, :final nodes)
            when position == lab.position && nodes != null:
          done.complete();
        case LinesOn(over: true, thinking: false, :final position)
            when position == lab.position:
          done.complete();
        case LinesStopped(:final reason):
          done.completeError(StateError(reason));
        default:
      }
    }

    engine.addListener(check);
    check();
    try {
      await done.future.timeout(const Duration(seconds: 90));
    } finally {
      engine.removeListener(check);
    }
    return engine.lines as LinesOn;
  }

  void switchOn() => engine
    ..open()
    ..toggle();

  test(
    'two boards from the start: each team is searched on both boards, '
    'and each board has the moves of the team on move there',
    () async {
      lab.showBoards(LabBoards.two);
      switchOn();
      final lines = await rested();
      expect(lines.backend, 'CPU');
      expect(lines.over, isFalse);
      expect(lines.nodes, greaterThan(0));
      // Nobody is better at the first move.
      expect(lines.score.chance, inInclusiveRange(0.3, 0.7));
      for (final board in BoardNumber.values) {
        final rows = lines.rows[board]!;
        expect(rows, isNotEmpty, reason: '$board');
        expect(rows.length, lessThanOrEqualTo(labLineCount));
        for (final row in rows) {
          expect(row.score.isEmpty, isFalse);
          if (row.move case final move?) {
            expect(move, matches(_uci), reason: '$board');
          }
        }
        // White is on move on both boards: the first row's move plays.
        final best = rows.first.move;
        expect(best, isNotNull, reason: '$board: no wait at the first move');
        final before = lab.line.of(board).length;
        lab.play(board, best!);
        expect(lab.line.of(board), hasLength(before + 1), reason: best);
      }
      expect(started, hasLength(1), reason: 'one process for both teams');
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'two boards with both of A + B on move: one search gives both boards '
    'their moves',
    () async {
      lab
        ..showBoards(LabBoards.two)
        // Board 1 as it starts, White (A) to move; board 2 after 1. e4, where
        // Black (B) is to move.
        ..loadDualFen(
          'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR[] w KQkq - 0 1|'
          'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR[] b KQkq - 0 1',
        );
      switchOn();
      final lines = await rested();
      for (final board in BoardNumber.values) {
        expect(lines.rows[board], isNotEmpty, reason: '$board');
        expect(lines.rows[board]!.first.table, lab.position);
      }
      // The whole thinking time went to the one team on move.
      expect(lines.score.isEmpty, isFalse);
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'one board: board 1\'s team is searched with board 2 as it stands, '
    'and only board 1 has rows',
    () async {
      expect(lab.boards, LabBoards.one);
      lab.play(BoardNumber.one, 'e2e4');
      switchOn();
      final lines = await rested();
      final rows = lines.rows[BoardNumber.one]!;
      expect(rows, isNotEmpty);
      expect(rows.first.move, matches(_uci));
      expect(lines.rows[BoardNumber.two] ?? const <EngineRow>[], isEmpty);
      // Black's reply plays on the board.
      lab.play(BoardNumber.one, rows.first.move!);
      expect(lab.line.of(BoardNumber.one), hasLength(2));
      // The new table is searched in turn, by the same process.
      final next = await rested();
      expect(next.position, lab.position);
      expect(next.rows[BoardNumber.one], isNotEmpty);
      expect(started, hasLength(1));
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'a mated team with no move left: the engine has none, and the bar '
    'says the game is over',
    () async {
      lab
        ..showBoards(LabBoards.two)
        ..loadDualFen(_matedNoMove);
      switchOn();
      final lines = await rested();
      expect(lines.over, isTrue);
      expect(lines.rows.values.expand((rows) => rows), isEmpty);
      expect(lines.score.isEmpty, isTrue);
      // It is still there for the next table.
      lab.loadDualFen(TablePosition.initial.dualFen);
      final again = await rested();
      expect(again.over, isFalse);
      expect(again.rows[BoardNumber.one], isNotEmpty);
      expect(started, hasLength(1));
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'a mated player whose partner can still move: A + B\'s mate is the '
    'score, the mated board waits and the partner has a move',
    () async {
      lab
        ..showBoards(LabBoards.two)
        ..loadDualFen(_matedPartnerMoves);
      switchOn();
      final lines = await rested();
      expect(lines.over, isFalse);
      // C + D are mated: the score, from A + B's side, is their mate.
      expect(lines.score.mate, isPositive);
      expect(lines.score.text, startsWith('#'));
      expect(lines.rows[BoardNumber.one]!.first.move, isNull, reason: 'waits');
      expect(lines.rows[BoardNumber.two]!.first.move, matches(_uci));
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'off, away and a restart each end the process cleanly; the next '
    'search starts a new one',
    () async {
      switchOn();
      await rested();
      final first = started.single;
      expect(_alive(first), isTrue);

      // Another thinking time is the same engine.
      options.value = options.value.copyWith(thinkSeconds: 1);
      await rested();
      expect(started, [first]);

      // Leaving the mode quits it; coming back starts another.
      engine.close();
      await _gone(first);
      // The system can say so a moment before the app hears of it.
      await _until(() => engines.pids.isEmpty, 'Hivemind $first still counted');
      engine.open();
      lab.play(BoardNumber.one, 'd2d4');
      await rested();
      expect(started, hasLength(2));
      final second = started.last;
      expect(second, isNot(first));

      // Settings that name another engine restart it.
      engine.restart();
      await _gone(second);
      lab.play(BoardNumber.one, 'd7d5');
      final lines = await rested();
      expect(started, hasLength(3));
      expect(lines.rows[BoardNumber.one], isNotEmpty);

      // Off stops the search; the process stays for the next switch on.
      engine.toggle();
      expect(engine.lines, isA<LinesOff>());
      expect(_alive(started.last), isTrue);
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test(
    'the engine itself, asked directly: a joint move, the clocks taken, '
    'and a finished game',
    () async {
      final path = p.absolute(_bin);
      final start = await engines.startHivemind((
        executable: path,
        directory: p.dirname(path),
        gpu: false,
      ));
      final hivemind = (start as HivemindStarted).engine as HivemindProcess;
      started.add(hivemind.pid);
      expect(hivemind.backend, contains('CPU'));

      final reports = <HivemindReport>[];
      final first =
          await hivemind.search((
                position: TablePosition.initial,
                team: Team.ab,
                clocks: const TableClocks.level(Duration(minutes: 3)),
                time: const Duration(seconds: 1),
              ), onReport: reports.add)
              as HivemindSearched;
      final action = (first.best as JointPlay).action;
      // At the start A + B move on board 1 only.
      expect(action.one, matches(_uci));
      expect(action.two, isNull);
      expect(reports, isNotEmpty);
      expect(first.report.lines, isNotEmpty);
      expect(first.report.lines.first.pv.first, action);
      expect(first.report.lines.length, lessThanOrEqualTo(8));

      // With real clocks the lead goes with the question: A is fifty
      // seconds up on D, and the engine answers as before — a move, or a
      // wait on board 1, which a team ahead on time may prefer.
      final ahead =
          await hivemind.search((
                position: TablePosition.initial,
                team: Team.ab,
                clocks: const TableClocks(
                  a: Duration(seconds: 170),
                  b: Duration(seconds: 180),
                  c: Duration(seconds: 180),
                  d: Duration(seconds: 120),
                ),
                time: const Duration(seconds: 1),
              ))
              as HivemindSearched;
      final withLead = (ahead.best as JointPlay).action;
      expect(withLead.two, isNull);
      if (withLead.one case final move?) expect(move, matches(_uci));
      expect(ahead.report.lines, isNotEmpty);

      // The other team, straight after: C + D move on board 2 only.
      final other =
          await hivemind.search((
                position: TablePosition.initial,
                team: Team.cd,
                clocks: const TableClocks.level(Duration(minutes: 3)),
                time: const Duration(seconds: 1),
              ))
              as HivemindSearched;
      final reply = (other.best as JointPlay).action;
      expect(reply.one, isNull);
      expect(reply.two, matches(_uci));

      // Mated with nothing to move anywhere: no action at all.
      final over =
          await hivemind.search((
                position: (readDualFen(_matedNoMove) as SetupReady).position,
                team: Team.cd,
                clocks: const TableClocks.level(Duration(minutes: 3)),
                time: const Duration(seconds: 1),
              ))
              as HivemindSearched;
      expect(over.best, isA<JointOver>());

      // Mated, but the partner moves: a pass on the mated board, and the
      // score says the mate.
      final lost =
          await hivemind.search((
                position:
                    (readDualFen(_matedPartnerMoves) as SetupReady).position,
                team: Team.cd,
                clocks: const TableClocks.level(Duration(minutes: 3)),
                time: const Duration(seconds: 1),
              ))
              as HivemindSearched;
      final waits = (lost.best as JointPlay).action;
      expect(waits.one, isNull);
      expect(waits.two, matches(_uci));
      expect(lost.report.lines.single.mate, isNegative);

      await hivemind.quit();
      await _gone(hivemind.pid);
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

/// Whether process [pid] still runs. Windows is asked through `tasklist`: a
/// `kill` found there is Git's, which knows only its own shell's processes.
bool _alive(int pid) {
  if (Platform.isLinux) return Directory('/proc/$pid').existsSync();
  if (!Platform.isWindows) {
    return Process.runSync('kill', ['-0', '$pid']).exitCode == 0;
  }
  final listed = Process.runSync('tasklist', [
    '/FI',
    'PID eq $pid',
    '/FO',
    'CSV',
    '/NH',
  ]);
  if (listed.exitCode != 0) fail('tasklist: ${listed.stderr}');
  return '${listed.stdout}'.contains('"$pid"');
}

/// Waits for process [pid] to end.
Future<void> _gone(int pid) =>
    _until(() => !_alive(pid), 'Hivemind $pid did not exit');

Future<void> _until(bool Function() done, String otherwise) async {
  final until = DateTime.now().add(const Duration(seconds: 15));
  while (!done()) {
    if (DateTime.now().isAfter(until)) fail(otherwise);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}
