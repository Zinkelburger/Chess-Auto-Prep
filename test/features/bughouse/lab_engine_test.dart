import 'dart:async';

import 'package:chess_auto_prep/chess/bughouse/hivemind.dart';
import 'package:chess_auto_prep/chess/bughouse/hivemind_options.dart';
import 'package:chess_auto_prep/chess/bughouse/table.dart';
import 'package:chess_auto_prep/engines/hivemind_engine.dart';
import 'package:chess_auto_prep/features/bughouse/bughouse_lab.dart';
import 'package:chess_auto_prep/features/bughouse/lab_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/scripted_bughouse.dart';

void main() {
  late BughouseLab lab;
  late ScriptedHivemind hivemind;
  late LabEngine engine;
  late ValueNotifier<HivemindOptions> options;
  HivemindStartFailed? startFailure;
  var starts = 0;
  var cpuAsked = 0;

  setUp(() {
    lab = BughouseLab();
    hivemind = ScriptedHivemind();
    options = ValueNotifier(HivemindOptions.defaults);
    startFailure = null;
    starts = 0;
    cpuAsked = 0;
    engine = LabEngine(
      lab: lab,
      options: () => options.value,
      settingsChanged: options,
      onUseCpu: () {
        cpuAsked++;
        options.value = options.value.copyWith(runOn: HivemindRunOn.cpu);
      },
      startEngine: (preparing, _) async {
        starts++;
        if (startFailure case final failure?) return failure;
        if (hivemind.gone) hivemind = ScriptedHivemind();
        return HivemindStarted(hivemind);
      },
    );
  });

  tearDown(() {
    engine.dispose();
    lab.dispose();
    options.dispose();
  });

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> on() async {
    engine.open();
    engine.toggle();
    await settle();
  }

  LinesOn shown() => engine.lines as LinesOn;

  test(
    'nothing is searched until the switch is on and the mode open',
    () async {
      engine.toggle();
      await settle();
      expect(hivemind.asked, isEmpty);
      engine.toggle();
      engine.open();
      await settle();
      expect(hivemind.asked, isEmpty);
      expect(engine.lines, isA<LinesOff>());
    },
  );

  test('one board: the team on move on board 1, for the whole thinking '
      'time, on level clocks, its board 1 halves as rows', () async {
    await on();
    final asked = hivemind.asked.single;
    expect(asked.team, Team.ab);
    expect(asked.time, const Duration(seconds: 10));
    expect(asked.clocks.leadMs(Team.ab), 0);
    // The partner board is passed as the table has it.
    expect(asked.position, lab.position);
    expect(starts, 1);
    final lines = shown();
    expect(lines.thinking, isFalse);
    expect(lines.nodes, 200);
    expect(lines.backend, 'CPU');
    expect(lines.rows.keys, [BoardNumber.one]);
    final rows = lines.rows[BoardNumber.one]!;
    expect(rows.map((r) => r.move), ['b1a3', 'b1c3', 'g1f3']);
    // cp −200 for A + B is a 23% chance as Hivemind maps its value, which
    // Lichess gives −3.26 pawns.
    expect(rows.map((r) => r.score.text), ['-3.26', '-3.61', '-3.93']);
    expect(rows.first.shift, 0);
    expect(rows[1].shift, greaterThan(0));
    expect(lines.score.text, '-3.26');
  });

  test('one board, Black to move: C + D is searched and the score is '
      'turned to A + B\'s', () async {
    lab.play(BoardNumber.one, 'e2e4');
    await on();
    expect(hivemind.asked.single.team, Team.cd);
    expect(shown().score.text, '+3.26');
    expect(shown().rows[BoardNumber.one]!.first.score.text, '+3.26');
  });

  test('two boards, a player of each team on move: both teams searched, '
      'one after the other, sharing the thinking time', () async {
    lab.showBoards(LabBoards.two);
    await on();
    expect(hivemind.asked.map((q) => (q.team, q.time)), [
      (Team.ab, const Duration(seconds: 5)),
      (Team.cd, const Duration(seconds: 5)),
    ]);
    expect(starts, 1);
    final lines = shown();
    expect(lines.rows.keys, BoardNumber.values);
    // A + B's own on board 1; C + D's, turned to A + B's side, on board 2.
    expect(lines.rows[BoardNumber.one]!.first.score.text, '-3.26');
    expect(lines.rows[BoardNumber.two]!.first.score.text, '+3.26');
    expect(lines.score.text, '+0.00');
    expect(lines.nodes, 400);
  });

  test('two boards, one team on move on both: one search serves both '
      'boards', () async {
    lab.showBoards(LabBoards.two);
    // Black (C) to move on board 1 and White (D) on board 2: both C + D.
    lab.play(BoardNumber.one, 'e2e4');
    await on();
    final asked = hivemind.asked.single;
    expect(asked.team, Team.cd);
    expect(asked.time, const Duration(seconds: 10));
    final lines = shown();
    expect(lines.rows[BoardNumber.one]!.first.move, 'a7a5');
    expect(lines.rows[BoardNumber.two]!.first.move, 'b1a3');
  });

  test('a line that passes on a board where the team is on move is a sit '
      'row there', () async {
    hivemind.answer = (q) => searched([
      jointLine(1, [(one: null, two: null)], cp: 40),
      jointLine(2, [(one: 'e2e4', two: null)], cp: 20),
      jointLine(3, [(one: null, two: null)], cp: 10),
    ]);
    await on();
    final rows = shown().rows[BoardNumber.one]!;
    // One sit row however many lines pass, and the decision first.
    expect(rows.map((r) => r.move), [null, 'e2e4']);
    expect(rows.first.score.text, '+0.77');
  });

  test('the decision leads even when the last report ranked another line '
      'first', () async {
    hivemind.answer = (q) => searched([
      jointLine(1, [(one: 'a2a3', two: null)]),
      jointLine(2, [(one: 'e2e4', two: null)]),
    ], best: const JointPlay((one: 'e2e4', two: null)));
    await on();
    expect(shown().rows[BoardNumber.one]!.map((r) => r.move), ['e2e4', 'a2a3']);
  });

  test(
    'each row\'s line is its board\'s halves along the joint line',
    () async {
      lab.showBoards(LabBoards.two);
      hivemind.answer = (q) => q.team == Team.ab
          ? searched([
              jointLine(1, [
                (one: 'e2e4', two: null),
                (one: 'e7e5', two: 'd2d4'),
                (one: 'g1f3', two: null),
              ]),
            ])
          : firstMoves(q);
      await on();
      expect(shown().rows[BoardNumber.one]!.single.pv, [
        'e2e4',
        'e7e5',
        'g1f3',
      ]);
    },
  );

  test('a mate is the table\'s score', () async {
    lab.showBoards(LabBoards.two);
    hivemind.answer = (q) => q.team == Team.cd
        ? searched([
            jointLine(1, [(one: null, two: 'e2e4')], mate: 3),
          ])
        : firstMoves(q);
    await on();
    expect(shown().rows[BoardNumber.two]!.first.score.text, '#-3');
    expect(shown().score.text, '#-3');
  });

  test('a game the engine holds over shows no rows and says so', () async {
    lab.loadDualFen(
      'rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3',
    );
    hivemind.answer = (_) =>
        const HivemindSearched(best: JointOver(), report: emptyReport);
    await on();
    final lines = shown();
    expect(lines.over, isTrue);
    expect(lines.rows, isEmpty);
    expect(lines.thinking, isFalse);
    expect(lines.score.isEmpty, isTrue);
  });

  group('clocks', () {
    /// Every seat has moved once, its clock noted after the move.
    const game = '''
[WhiteA "a"]
[BlackA "c"]
[WhiteB "d"]
[BlackB "b"]
[TimeControl "120+0"]

1A. e4 {118.500} 1B. d4 {117.000} 1a. e5 {116.200} 1b. d5 {115.900} *
''';

    test('two boards with all four clocks: each team its own lead', () async {
      lab.pasteMoves(game);
      expect(lab.boards, LabBoards.two);
      await on();
      expect(
        hivemind.asked.map((q) => (q.team, q.clocks.leadMs(q.team))),
        // A − D for A + B; C − B for C + D.
        [(Team.ab, 1500), (Team.cd, 300)],
      );
    });

    test('one board, or a table without all four clocks, sends level '
        'clocks', () async {
      lab.pasteMoves(game);
      lab.showBoards(LabBoards.one);
      await on();
      expect(hivemind.asked.single.clocks.leadMs(Team.ab), 0);

      hivemind.asked.clear();
      lab
        ..pasteMoves('1A. e4 {118.500} 1B. d4 {117.000} *')
        ..showBoards(LabBoards.two);
      await settle();
      expect(hivemind.asked.map((q) => q.clocks.leadMs(q.team)), [0, 0]);
    });

    test('the clocks are part of what is remembered', () async {
      lab.pasteMoves(game);
      await on();
      expect(hivemind.asked, hasLength(2));
      lab.pasteMoves(game.replaceAll('118.500', '60.000'));
      await settle();
      expect(hivemind.asked, hasLength(4));
      lab.pasteMoves(game);
      await settle();
      expect(hivemind.asked, hasLength(4));
    });
  });

  test('a new position drops the stale answer and starts over', () async {
    hivemind.hold = true;
    await on();
    expect(hivemind.waiting, 1);
    lab.play(BoardNumber.one, 'e2e4');
    expect(hivemind.stops, greaterThan(0));
    hivemind.hold = false;
    await settle();
    final lines = shown();
    expect(lines.position, lab.position);
    expect(lines.rows[BoardNumber.one]!.first.move, 'a7a5');
    expect(hivemind.asked, hasLength(2));
  });

  test('a table seen before is answered from memory', () async {
    await on();
    lab.play(BoardNumber.one, 'e2e4');
    await settle();
    lab.step(-1);
    await settle();
    expect(hivemind.asked, hasLength(2));
    expect(shown().nodes, 200);
    expect(shown().thinking, isFalse);
  });

  test('another thinking time asks again on the same engine', () async {
    await on();
    options.value = options.value.copyWith(thinkSeconds: 3);
    await settle();
    expect(hivemind.asked.map((q) => q.time), [
      const Duration(seconds: 10),
      const Duration(seconds: 3),
    ]);
    expect(starts, 1);
  });

  test('another engine in the settings quits the one running and starts '
      'it, both ways', () async {
    await on();
    final first = hivemind;
    options.value = options.value.copyWith(
      runOn: HivemindRunOn.custom,
      executable: '/opt/hivemind',
    );
    await settle();
    expect(first.gone, isTrue);
    // The engine now named is asked about the table on screen: what the
    // other found is not its answer.
    expect(starts, 2);
    final second = hivemind;
    expect(identical(second, first), isFalse);
    expect(second.asked, hasLength(1));
    expect(second.asked.single.position, lab.position);
    expect(shown().rows[BoardNumber.one], hasLength(3));
    options.value = options.value.copyWith(runOn: HivemindRunOn.cpu);
    await settle();
    expect(second.gone, isTrue);
    expect(starts, 3);
    expect(hivemind.asked, hasLength(1));
    // Its own answers are remembered as before.
    lab.play(BoardNumber.one, 'e2e4');
    await settle();
    lab.stepOn(BoardNumber.one, -1);
    await settle();
    expect(starts, 3);
    expect(hivemind.asked, hasLength(2));
  });

  test(
    'an engine that will not start turns the switch off and says why',
    () async {
      startFailure = const HivemindStartFailed('No engine here.');
      await on();
      expect(engine.on, isFalse);
      final stopped = engine.lines as LinesStopped;
      expect(stopped.reason, 'No engine here.');
      expect(stopped.offerCpu, isFalse);
    },
  );

  test('a GPU build that will not start offers the CPU build, which runs '
      'when taken', () async {
    options.value = options.value.copyWith(runOn: HivemindRunOn.nvidia);
    startFailure = const HivemindStartFailed(
      'Hivemind did not start. CUDA failed',
      offerCpu: true,
    );
    await on();
    expect((engine.lines as LinesStopped).offerCpu, isTrue);
    startFailure = null;
    engine.useCpu();
    await settle();
    expect(cpuAsked, 1);
    expect(options.value.runOn, HivemindRunOn.cpu);
    expect(engine.on, isTrue);
    expect(shown().rows[BoardNumber.one], hasLength(3));
  });

  test('a first GPU start says what it is doing until the engine '
      'answers', () async {
    final started = Completer<HivemindStart>();
    final slow = LabEngine(
      lab: lab,
      options: () => options.value,
      startEngine: (preparing, _) {
        preparing('Building the TensorRT engine for this GPU.');
        return started.future;
      },
    );
    addTearDown(slow.dispose);
    slow
      ..open()
      ..toggle();
    await settle();
    expect(
      (slow.lines as LinesOn).note,
      'Building the TensorRT engine for this GPU.',
    );
    expect((slow.lines as LinesOn).nodes, isNull);
    started.complete(HivemindStarted(hivemind));
    await settle();
    expect((slow.lines as LinesOn).note, isNull);
    expect((slow.lines as LinesOn).nodes, 200);
  });

  test('a start that throws is a start that failed, and the next one tries '
      'again', () async {
    var throwing = true;
    final flaky = LabEngine(
      lab: lab,
      options: () => options.value,
      startEngine: (_, _) async {
        starts++;
        if (throwing) throw const FormatException('bad manifest');
        return HivemindStarted(hivemind);
      },
    );
    addTearDown(flaky.dispose);
    flaky
      ..open()
      ..toggle();
    await settle();
    expect(flaky.on, isFalse);
    expect((flaky.lines as LinesStopped).reason, 'Hivemind did not start.');
    throwing = false;
    flaky.toggle();
    await settle();
    expect(starts, 2);
    expect((flaky.lines as LinesOn).rows[BoardNumber.one], hasLength(3));
  });

  group('while the engine is still starting', () {
    late List<Completer<HivemindStart>> launches;
    late List<bool> abandoned;
    late List<ScriptedHivemind> arrived;
    late LabEngine slow;

    setUp(() {
      launches = [];
      abandoned = [];
      arrived = [];
      slow = LabEngine(
        lab: lab,
        options: () => options.value,
        settingsChanged: options,
        startEngine: (_, abandon) {
          final at = launches.length;
          abandoned.add(false);
          abandon.then((_) => abandoned[at] = true).ignore();
          expect(
            arrived.every((e) => e.gone),
            isTrue,
            reason: 'one process at a time',
          );
          final launch = Completer<HivemindStart>();
          launches.add(launch);
          return launch.future;
        },
      );
      slow
        ..open()
        ..toggle();
    });

    tearDown(() => slow.dispose());

    /// The engine launched last answers.
    Future<ScriptedHivemind> arrive() async {
      final engine = ScriptedHivemind();
      arrived.add(engine);
      launches.last.complete(HivemindStarted(engine));
      await settle();
      return engine;
    }

    test('a move played is searched on the engine that arrives', () async {
      await settle();
      lab.play(BoardNumber.one, 'e2e4');
      await settle();
      final started = await arrive();
      expect(started.gone, isFalse);
      expect(launches, hasLength(1));
      expect(started.asked.single.position, lab.position);
      expect((slow.lines as LinesOn).rows[BoardNumber.one], hasLength(3));
    });

    test('another engine chosen: the one on its way is quit as it arrives, '
        'and only then is the chosen one started', () async {
      await settle();
      options.value = options.value.copyWith(runOn: HivemindRunOn.nvidia);
      await settle();
      expect(launches, hasLength(1));
      final old = await arrive();
      expect(old.gone, isTrue);
      expect(old.asked, isEmpty);
      expect(launches, hasLength(2));
      final chosen = await arrive();
      expect(chosen.gone, isFalse);
      expect(chosen.asked, hasLength(1));
      expect((slow.lines as LinesOn).rows[BoardNumber.one], hasLength(3));
    });

    test('another engine chosen: the start on its way is told that nobody '
        'waits for it, and the chosen one starts once it has ended', () async {
      await settle();
      options.value = options.value.copyWith(runOn: HivemindRunOn.nvidia);
      await settle();
      expect(abandoned, [true]);
      launches.single.complete(const HivemindStartFailed('Stopped.'));
      await settle();
      expect(abandoned, [true, false]);
      expect((await arrive()).asked, hasLength(1));
      expect((slow.lines as LinesOn).rows[BoardNumber.one], hasLength(3));
      expect(abandoned, [true, false]);
    });

    test('a move, the switch or leaving the mode does not end a start: only '
        'the end of the lab does', () async {
      await settle();
      lab.play(BoardNumber.one, 'e2e4');
      slow
        ..toggle()
        ..toggle()
        ..close()
        ..open();
      await settle();
      expect(abandoned, [false]);
    });

    test('another engine chosen: that the one on its way does not start is '
        'no answer about the chosen one', () async {
      await settle();
      options.value = options.value.copyWith(runOn: HivemindRunOn.nvidia);
      await settle();
      launches.single.complete(const HivemindStartFailed('No engine here.'));
      await settle();
      expect(slow.on, isTrue);
      expect(launches, hasLength(2));
      expect((await arrive()).asked, hasLength(1));
    });

    test('an engine chosen and changed again before it could start is never '
        'started', () async {
      await settle();
      options.value = options.value.copyWith(runOn: HivemindRunOn.nvidia);
      await settle();
      options.value = options.value.copyWith(
        runOn: HivemindRunOn.custom,
        executable: '/opt/hivemind',
      );
      await settle();
      await arrive();
      expect(launches, hasLength(2));
      expect((await arrive()).asked, hasLength(1));
    });

    test('the mode left and come back to keeps the start under way', () async {
      await settle();
      slow
        ..close()
        ..open();
      await settle();
      final started = await arrive();
      expect(started.gone, isFalse);
      expect(launches, hasLength(1));
      expect(started.asked, hasLength(1));
    });

    test('the mode left for good quits the engine as it arrives', () async {
      await settle();
      slow.close();
      final started = await arrive();
      expect(started.gone, isTrue);
      slow.open();
      await settle();
      expect(launches, hasLength(2));
    });
  });

  test('an engine that fails mid-search turns the switch off', () async {
    hivemind.hold = true;
    await on();
    hivemind.crash();
    await settle();
    expect(engine.on, isFalse);
    expect(
      (engine.lines as LinesStopped).reason,
      'Analysis failed: Hivemind stopped.',
    );
  });

  test(
    'leaving the mode quits the engine, and coming back starts one',
    () async {
      await on();
      final first = hivemind;
      engine.close();
      await settle();
      expect(first.gone, isTrue);
      engine.open();
      lab.play(BoardNumber.one, 'e2e4');
      await settle();
      expect(starts, 2);
      expect(hivemind.asked, hasLength(1));
    },
  );

  group('as the engine reports', () {
    test('the rows, nodes and progress follow each report', () async {
      hivemind.hold = true;
      await on();
      var lines = shown();
      expect(lines.rows[BoardNumber.one], hasLength(3));
      expect(lines.nodes, 50);
      expect(lines.progress, inInclusiveRange(0.0, 1.0));
      expect(lines.thinking, isTrue);
      hivemind.report();
      await settle();
      expect(shown().nodes, 100);
      hivemind.release();
      await settle();
      lines = shown();
      expect(lines.nodes, 200);
      expect(lines.thinking, isFalse);
      expect(lines.progress, 1);
      expect(hivemind.asked, hasLength(1));
    });

    test(
      'switched off, the search is cut short and nothing is shown',
      () async {
        hivemind.hold = true;
        await on();
        engine.toggle();
        expect(hivemind.stops, greaterThan(0));
        await settle();
        expect(engine.lines, isA<LinesOff>());
      },
    );
  });
}
