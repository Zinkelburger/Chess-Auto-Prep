// Hivemind 3's protocol as the Bughouse mode reads it: joint actions, the
// search lines, a score as a chance of winning, the clocks' lead and the
// rows a board shows.
import 'package:chess_auto_prep/chess/bughouse/hivemind.dart';
import 'package:chess_auto_prep/chess/bughouse/table.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a joint action', () {
    test('is board 1\'s half then board 2\'s; pass is no move there', () {
      expect(parseJointAction('(e2e4,pass)'), (one: 'e2e4', two: null));
      expect(parseJointAction('(pass,d7d5)'), (one: null, two: 'd7d5'));
      expect(parseJointAction('(g8f6,d2d4)'), (one: 'g8f6', two: 'd2d4'));
      expect(parseJointAction('(pass,pass)'), (one: null, two: null));
    });

    test('carries drops and promotions as the engine writes them', () {
      expect(parseJointAction('(P@g4,N@h5)'), (one: 'P@g4', two: 'N@h5'));
      expect(parseJointAction('(e7e8q,pass)'), (one: 'e7e8q', two: null));
    });

    test('anything else is not one', () {
      for (final token in ['e2e4', '(e2e4)', '(e2e4,pass', '(a,b,c)', '']) {
        expect(parseJointAction(token), isNull, reason: token);
      }
    });

    test('is read by board', () {
      const action = (one: 'e2e4', two: null);
      expect(action.on(BoardNumber.one), 'e2e4');
      expect(action.on(BoardNumber.two), isNull);
    });
  });

  group('bestmove', () {
    test('names the action to play', () {
      final best = parseJointBestMove('bestmove (g8f6,d2d4)');
      expect((best! as JointPlay).action, (one: 'g8f6', two: 'd2d4'));
    });

    test('(none) is a game the engine holds over', () {
      expect(parseJointBestMove('bestmove (none)'), isA<JointOver>());
    });

    test('a one-board move or another line is no joint answer', () {
      expect(parseJointBestMove('bestmove e2e4'), isNull);
      expect(parseJointBestMove('bestmove'), isNull);
      expect(parseJointBestMove('info depth 1'), isNull);
    });
  });

  group('a search line', () {
    test('is read with its rank, size, score and joint moves', () {
      final line = parseJointInfo(
        'info depth 5 seldepth 9 multipv 2 score cp -35 nodes 348 nps 120 '
        'time 2900 pv (e2e4,pass) (g8f6,d2d4) (pass,N@h5)',
      )!;
      expect(line.rank, 2);
      expect(line.depth, 5);
      expect(line.nodes, 348);
      expect(line.cp, -35);
      expect(line.mate, isNull);
      expect(line.pv, [
        (one: 'e2e4', two: null),
        (one: 'g8f6', two: 'd2d4'),
        (one: null, two: 'N@h5'),
      ]);
    });

    test('a mate is moves to mate, not centipawns', () {
      final line = parseJointInfo(
        'info depth 1 multipv 1 score mate -1 nodes 1 pv (c2b1,pass)',
      )!;
      expect(line.mate, -1);
      expect(line.cp, isNull);
    });

    test('without a rank it is the first line', () {
      expect(
        parseJointInfo('info depth 3 score cp 10 nodes 9 pv (e2e4,pass)')!.rank,
        1,
      );
    });

    test('a line without a score or without joint moves is not one', () {
      for (final line in [
        'info string backend ONNX Runtime (CPU) model model.onnx',
        'info depth 3 nodes 9 pv (e2e4,pass)',
        'info depth 3 score cp 10 nodes 9',
        'info depth 3 score cp 10 nodes 9 pv e2e4 e7e5',
        'info depth 3 score lowerbound 10 nodes 9 pv (e2e4,pass)',
        'bestmove (e2e4,pass)',
      ]) {
        expect(parseJointInfo(line), isNull, reason: line);
      }
    });

    test('the moves stop at the first token that is not a joint action', () {
      final line = parseJointInfo(
        'info depth 3 score cp 10 nodes 9 pv (e2e4,pass) string later',
      )!;
      expect(line.pv, [(one: 'e2e4', two: null)]);
    });
  });

  group('the reader', () {
    String info(int rank, String first, {int nodes = 100, int cp = 10}) =>
        'info depth 4 multipv $rank score cp $cp nodes $nodes pv ($first,pass)';

    test('keeps lines in rank order whatever order they came in', () {
      final reader = HivemindReader();
      expect(reader.read(info(2, 'd2d4')), isTrue);
      expect(reader.read(info(1, 'e2e4')), isTrue);
      expect(reader.report.lines.map((line) => line.pv.first.one), [
        'e2e4',
        'd2d4',
      ]);
    });

    test('a new set replaces line by line, so a row never blinks out', () {
      final reader = HivemindReader()
        ..read(info(1, 'e2e4'))
        ..read(info(2, 'd2d4'))
        ..read(info(1, 'c2c4', nodes: 300));
      final report = reader.report;
      expect(report.lines.map((line) => line.pv.first.one), ['c2c4', 'd2d4']);
      expect(report.nodes, 300);
      expect(report.depth, 4);
    });

    test('the size never goes back, and what is no line changes nothing', () {
      final reader = HivemindReader()
        ..read(info(1, 'e2e4', nodes: 500))
        ..read(info(1, 'e2e4', nodes: 200));
      expect(reader.report.nodes, 500);
      expect(reader.read('info string hello'), isFalse);
      final nothing = HivemindReader().report;
      expect(nothing.lines, isEmpty);
      expect((nothing.nodes, nothing.depth), (0, 0));
    });
  });

  group('a score', () {
    test('level is an even chance, and the mapping is the engine\'s own', () {
      expect(winningChance(0), 0.5);
      // q = 0.5 prints as 180·tan(0.78) ≈ 178 centipawns.
      expect(winningChance(178), closeTo(0.75, 0.002));
      expect(winningChance(-178), closeTo(0.25, 0.002));
      expect(winningChance(100000), 1);
      expect(winningChance(-100000), 0);
    });

    test('is turned to A + B\'s side, whichever team was searched', () {
      final ab = TableScore.forTeam(cp: 178, team: Team.ab);
      final cd = TableScore.forTeam(cp: 178, team: Team.cd);
      // A 75% chance, as the pawns Lichess gives it.
      expect(ab.text, '+2.98');
      expect(cd.text, '-2.98');
      expect(const TableScore(chance: 0.5).text, '+0.00');
      expect(const TableScore(chance: 1).text, '+10.00');
      expect(const TableScore(chance: 0).text, '-10.00');
      expect(TableScore.forTeam(mate: 3, team: Team.ab).text, '#3');
      expect(TableScore.forTeam(mate: 3, team: Team.cd).text, '#-3');
      expect(TableScore.forTeam(team: Team.ab).isEmpty, isTrue);
      expect(const TableScore().text, '—');
    });

    test('a mate counts as all or nothing for a team\'s chance', () {
      expect(const TableScore(mate: 2).chanceFor(Team.ab), 1);
      expect(const TableScore(mate: 2).chanceFor(Team.cd), 0);
      expect(const TableScore(mate: -2).chanceFor(Team.ab), 0);
      expect(
        const TableScore(chance: 0.7).chanceFor(Team.cd),
        closeTo(.3, 1e-9),
      );
      expect(const TableScore().chanceFor(Team.ab), isNull);
    });

    test('two teams\' searches combine: a mate wins out, the quicker of two, '
        'else the mean', () {
      expect(
        TableScore.combined(const [
          TableScore(chance: 0.6),
          TableScore(chance: 0.8),
        ]).chance,
        closeTo(0.7, 1e-9),
      );
      expect(
        TableScore.combined(const [
          TableScore(chance: 0.6),
          TableScore(mate: -4),
          TableScore(mate: 2),
        ]),
        const TableScore(mate: 2),
      );
      expect(
        TableScore.combined(const [TableScore(), TableScore(chance: 0.4)]),
        const TableScore(chance: 0.4),
      );
      expect(TableScore.combined(const [TableScore()]).isEmpty, isTrue);
    });
  });

  group('the clocks', () {
    const clocks = TableClocks(
      a: Duration(seconds: 100),
      b: Duration(seconds: 80),
      c: Duration(seconds: 70),
      d: Duration(seconds: 40),
    );

    test('a team\'s lead is its board 1 player against the same colour on '
        'board 2, as the arena sends it', () {
      expect(clocks.leadMs(Team.ab), 60000);
      expect(clocks.leadMs(Team.cd), -10000);
    });

    test('level clocks give no team a lead', () {
      const level = TableClocks.level(Duration(minutes: 3));
      expect(level.leadMs(Team.ab), 0);
      expect(level.leadMs(Team.cd), 0);
      expect(level, const TableClocks.level(Duration(minutes: 3)));
      expect(level == clocks, isFalse);
    });

    test('A + B is the engine\'s white team', () {
      expect(teamOption(Team.ab), 'white');
      expect(teamOption(Team.cd), 'black');
    });
  });

  group('a board\'s rows', () {
    JointLine line(int rank, List<JointAction> pv, {int? cp = 10}) =>
        (rank: rank, depth: 4, nodes: 100, cp: cp, mate: null, pv: pv);
    HivemindReport report(List<JointLine> lines) =>
        (lines: lines, nodes: 100, depth: 4);

    final three = report([
      line(1, const [(one: 'e2e4', two: 'd7d5'), (one: 'g1f3', two: null)]),
      line(2, const [(one: 'e2e4', two: 'g8f6')], cp: 5),
      line(3, const [(one: 'd2d4', two: 'd7d5')], cp: 1),
      line(4, const [(one: null, two: 'd7d5')], cp: -3),
    ]);

    test('are each distinct first move there, in rank order', () {
      final one = boardRows(three, BoardNumber.one);
      expect(one.map((row) => row.move), ['e2e4', 'd2d4', null]);
      expect(one.first.pv, ['e2e4', 'g1f3']);
      expect(one.map((row) => row.cp), [10, 1, -3]);
      final two = boardRows(three, BoardNumber.two);
      expect(two.map((row) => row.move), ['d7d5', 'g8f6']);
    });

    test('are no more than asked for', () {
      expect(boardRows(three, BoardNumber.one, count: 2), hasLength(2));
    });

    test('lead with what bestmove chose, whatever was ranked first', () {
      final rows = boardRows(
        three,
        BoardNumber.one,
        decision: (one: 'd2d4', two: 'd7d5'),
      );
      expect(rows.map((row) => row.move), ['d2d4', 'e2e4', null]);
      // A choice no line holds leaves the rank order alone.
      final same = boardRows(
        three,
        BoardNumber.one,
        decision: (one: 'h2h4', two: null),
      );
      expect(same.first.move, 'e2e4');
    });

    test('an arrow thins by the chance its row gives up', () {
      expect(rowShifts([0.6, 0.55, null, 0.1]), [
        0,
        closeTo(0.05, 1e-9),
        1,
        closeTo(0.5, 1e-9),
      ]);
      expect(rowShifts([null, 0.4]), [0, 0]);
      expect(rowShifts([]), isEmpty);
    });
  });
}
