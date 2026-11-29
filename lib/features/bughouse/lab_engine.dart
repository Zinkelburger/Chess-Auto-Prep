import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../chess/bughouse/hypebeast.dart';
import '../../chess/bughouse/table.dart';
import '../../diagnostics/log.dart';
import '../../engines/hypebeast_engine.dart';
import '../../workspace/latest.dart';
import 'bughouse_lab.dart';

/// What the engine switch shows.
sealed class LabLines {
  const LabLines();
}

final class LinesOff extends LabLines {
  const LinesOff();
}

/// On, over [position] as [boards] shows it: each board's rows for the
/// player on move there as the engine has them now — none before its first
/// report — the score, and whether the engine is still searching.
final class LinesOn extends LabLines {
  const LinesOn({
    required this.position,
    required this.boards,
    this.rows = const {},
    this.score = const TableScore(),
    this.nodes,
    this.thinking = true,
    this.progress,
    this.values = const {},
    this.measuring = false,
  });

  final TablePosition position;
  final LabBoards boards;
  final Map<BoardNumber, List<EngineRow>> rows;

  /// A + B's score: with one board, its first row's; with two, what each
  /// board stands at added (a mate on either is the score) — its first
  /// row's score, or its main search's when that row has none — and one
  /// board's alone until the other has one.
  final TableScore score;

  /// The size of the searches the rows come from, both boards' together;
  /// null before there are rows.
  final int? nodes;
  final bool thinking;

  /// How much of the search time has gone, 0 to 1; null while the engine
  /// is still starting.
  final double? progress;

  /// What one more piece in hand is worth on each board shown, as far as
  /// it is known: from the other board's search as it comes, then measured
  /// on the board once the analysis rests, the deeper kept.
  final Map<BoardNumber, PieceValues> values;

  /// Whether more values are still to come for a board shown.
  final bool measuring;
}

/// The engine is on but could not answer; it stays off until switched on
/// again.
final class LinesStopped extends LabLines {
  const LinesStopped(this.reason);

  /// A sentence for the user.
  final String reason;
}

/// One of a board's rows: the move as UCI — null when the player would
/// rather sit there, with the engine's [reason] for it (`hold_mated`, …;
/// null on a move's row) — A + B's score for it (empty when the engine did
/// not score it), that board's line from [table], the table it was
/// searched on, and how far it falls behind the board's first row, 0 to 1,
/// for the width of its arrow (1 for a row without a score).
typedef EngineRow = ({
  String? move,
  String? reason,
  TableScore score,
  List<String> pv,
  TablePosition table,
  double shift,
});

/// How long each search runs before it rests until the table changes: the
/// website's default.
const labSearchTime = Duration(seconds: 10);

/// How long one more piece in hand is measured on a board once the
/// analysis rests.
const labValuesTime = Duration(seconds: 3);

/// Rows shown per board.
const labLineCount = 3;

/// HypeBeast over the table on screen while its switch is on.
///
/// One board: board 1 is searched for its side to move, on its own, with
/// [labLineCount] lines; the partner board is passed as the table has it.
/// Two boards: each board with a legal move is searched for its side to
/// move, on its own engine process, with the coordinator looking across to
/// the partner board. The game that led to the table is sent with it, so
/// the engine knows a position that came up before, and so are the four
/// clocks when the table on screen shows all of them, so the engine may
/// sit. A process that was given clocks is replaced before a search
/// without them: the engine cannot be told to forget its clocks.
///
/// Each search runs for [labSearchTime], shown as it reports, and rests
/// until the table changes. Then what one more piece in hand is worth is
/// measured on each board shown for [labValuesTime] (one process per
/// board), the deeper of that table and the one the other board's search
/// printed kept; tables are remembered with their searches. The engine processes share the machine's cores
/// but one. A new position, board count or switch makes whatever the
/// engines were doing stale: their searches are cut short and their
/// answers dropped. Finished searches are remembered for the session. The
/// engines are quit when the mode is left and started again on return.
final class LabEngine extends ChangeNotifier {
  LabEngine({
    required this.lab,
    required this._startEngine,
    required this.cores,
    this.searchTime = labSearchTime,
    this.valuesTime = labValuesTime,
  }) {
    lab.addListener(_labChanged);
  }

  final BughouseLab lab;
  final Future<HypeBeastStart> Function() _startEngine;

  /// The cores the app's engines may use; one is left for the app.
  final int cores;
  final Duration searchTime;
  final Duration valuesTime;

  LabLines _lines = const LinesOff();
  bool _on = false;
  bool _open = false;
  bool _disposed = false;

  /// What the lines were last asked for; a hover or a flip changes nothing.
  _Asked? _asked;

  /// The engine's runs: everything that makes its work stale overtakes
  /// the one under way.
  final _runs = Latest();

  /// The engine processes, one per board searched at once.
  final _engines = <HypeBeast?>[null, null];
  final _starting = <Future<HypeBeastStart>?>[null, null];

  /// The search each engine is on, which its next one waits for.
  final _busy = <Future<void>>[Future.value(), Future.value()];

  final _searches = <_SearchKey, _Found>{};

  /// Tables measured on a board, by the search they belong to; null when
  /// the engine gave none.
  final _tables = <_TableKey, PieceValues?>{};

  /// Moves the progress line on while a search runs.
  Timer? _ticker;

  LabLines get lines => _lines;

  /// Whether the engine switch is on.
  bool get on => _on;

  /// The mode is on screen. Picking it again while it is changes nothing.
  void open() {
    if (_open) return;
    _open = true;
    _asked = null;
    _labChanged();
  }

  /// The mode is off screen: the engine is quit. What was found stays, and
  /// the switch stays as it was for the return.
  void close() {
    _open = false;
    _cancelRuns();
    _quitAll();
  }

  void _quitAll() {
    for (final (seat, engine) in _engines.indexed) {
      _engines[seat] = null;
      if (engine != null) _busy[seat] = engine.quit();
    }
  }

  void _stopAll() {
    for (final engine in _engines) {
      engine?.stop();
    }
  }

  void _cancelRuns() {
    _runs.cancel();
    _ticker?.cancel();
    _ticker = null;
  }

  /// The engine switch: on, the engine runs over the table on screen; off,
  /// whatever it was doing is cut short.
  void toggle() {
    _on = !_on;
    _asked = null;
    if (_on) {
      _labChanged();
    } else {
      _cancelRuns();
      _stopAll();
      _set(const LinesOff());
    }
  }

  void _labChanged() {
    if (!_on || !_open) return;
    final asked = (lab.position, lab.boards, _clocks());
    if (asked == _asked) return;
    _asked = asked;
    _cancelRuns();
    final run = _runs.begin();
    _stopAll();
    _set(LinesOn(position: lab.position, boards: lab.boards));
    unawaited(_analyse(run, asked));
  }

  /// The four clocks the boards show, for the engine to sit by: with two
  /// boards, when every seat has one.
  TableClocks? _clocks() {
    if (lab.single) return null;
    final [a, b, c, d] = [for (final seat in Seat.values) lab.timeLeft(seat)];
    if (a == null || b == null || c == null || d == null) return null;
    return TableClocks(a: a, b: b, c: c, d: d);
  }

  Future<void> _analyse(Ticket ticket, _Asked asked) async {
    final (position, boards, clocks) = asked;
    bool wanted() => _on && _open && ticket.current;
    final questions = boards == LabBoards.one
        ? _oneBoard(position)
        : _twoBoards(position, clocks);
    if (questions.isEmpty) {
      _set(LinesOn(position: position, boards: boards, thinking: false));
      return;
    }
    final threads = math.max(1, (cores - 1) ~/ questions.length);
    final run = _Run(position, boards, questions);
    void show() {
      if (!wanted()) return;
      if (!run.thinking) {
        _ticker?.cancel();
        _ticker = null;
      }
      _set(_linesOf(run));
    }

    final searching = <_Question>[];
    for (final question in questions) {
      if (_searches[_key(question, boards)] case final known?) {
        run.found[question.board] = known;
      } else {
        searching.add(question);
      }
    }
    final toMeasure = <BoardNumber>[];
    for (final board in _shown(boards)) {
      if (position.legalMoves(board).isEmpty) continue;
      final key = _tableKey(position, boards, board, clocks);
      if (_tables.containsKey(key)) {
        run.measured[board] = _tables[key];
      } else {
        toMeasure.add(board);
      }
    }
    // Values are measured once the analysis rests, so they never delay it.
    run.measuring = toMeasure.isNotEmpty;
    show();
    if (searching.isNotEmpty) {
      _ticker = Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => show(),
      );
      await Future.wait([
        for (final (seat, question) in searching.indexed)
          _stream(seat, question, threads, wanted, run.clock, (f) {
            run.found[question.board] = f;
            if (f.done) _remember(_key(question, boards), f);
            show();
          }),
      ]);
    }
    if (!wanted() || toMeasure.isEmpty) return;
    await _measureAll(run, toMeasure, clocks, wanted, show);
    if (!wanted()) return;
    run.measuring = false;
    show();
  }

  /// What [run] shows now.
  LinesOn _linesOf(_Run run) {
    final _Run(:position, :boards, :questions, :found, :clock) = run;
    final thinking = run.thinking;
    final rows = {
      for (final question in questions)
        if (found[question.board] case final f?)
          question.board: _rows(position, question, f),
    };
    return LinesOn(
      position: position,
      boards: boards,
      rows: rows,
      score: TableScore.sum([
        for (final question in questions)
          if (found[question.board] case final f?)
            ?_standing(position, question, f, rows[question.board]!),
      ]),
      nodes: found.isEmpty
          ? null
          : found.values.fold<int>(0, (sum, f) => sum + f.report.nodes),
      thinking: thinking,
      progress: !thinking
          ? 1.0
          : clock.isRunning
          ? (clock.elapsedMilliseconds / searchTime.inMilliseconds).clamp(
              0.0,
              1.0,
            )
          : null,
      values: {
        for (final board in _shown(boards))
          board: ?_tableFor(board, found, run.measured),
      },
      measuring: run.measuring,
    );
  }

  /// [boards] of [run]'s table measured for [valuesTime], each on its own
  /// process, every deeper table shown and the finished ones remembered.
  Future<void> _measureAll(
    _Run run,
    List<BoardNumber> boards,
    TableClocks? clocks,
    bool Function() wanted,
    void Function() show,
  ) => Future.wait([
    for (final (seat, board) in boards.indexed)
      _measure(
        seat,
        board,
        (
          position: run.position,
          played: _played(run.position),
          board: board,
          lines: 1,
          coordination: false,
          clocks: null,
          threads: math.max(1, (cores - 1) ~/ boards.length),
          budget: TimeBudget(valuesTime),
        ),
        wanted,
        (values) {
          run.measured[board] = PieceValues.deeper(run.measured[board], values);
          show();
        },
        () => _rememberTable(
          _tableKey(run.position, run.boards, board, clocks),
          run.measured[board],
        ),
      ),
  ]);

  /// The boards on screen.
  static List<BoardNumber> _shown(LabBoards boards) =>
      boards == LabBoards.one ? const [BoardNumber.one] : BoardNumber.values;

  /// The table to show for [board]: of the one the other board's search
  /// printed and the one measured on [board] itself, the deeper.
  static PieceValues? _tableFor(
    BoardNumber board,
    Map<BoardNumber, _Found> found,
    Map<BoardNumber, PieceValues?> measured,
  ) {
    PieceValues? table = measured[board];
    for (final f in found.values) {
      if (f.report.values case final partner? when partner.board == board) {
        table = PieceValues.deeper(table, partner);
      }
    }
    return table;
  }

  /// What one more piece in hand is worth on [board], measured there by
  /// engine [seat], one board per process: each deeper table handed to
  /// [update], and [done] called once the measure finished for the table
  /// still shown.
  /// An engine that will not start, or fails, leaves the table as it was;
  /// the lines are not touched.
  Future<void> _measure(
    int seat,
    BoardNumber board,
    HypeBeastQuestion question,
    bool Function() wanted,
    void Function(PieceValues? values) update,
    void Function() done,
  ) async {
    // Any process will do: measuring needs no clocks.
    final start = await _acquire(seat, clocked: true);
    if (!wanted()) return;
    final HypeBeast engine;
    switch (start) {
      case HypeBeastStarted(engine: final started):
        engine = started;
      case HypeBeastStartFailed(:final reason):
        log.w('measure piece values on ${board.label}', reason);
        return;
      case null:
        return;
    }
    await _busy[seat];
    if (!wanted()) return;
    final measuring = engine.measure(
      question,
      onReport: (report) {
        if (wanted() && report.values?.board == board) update(report.values);
      },
    );
    _busy[seat] = measuring.then((_) {}, onError: (Object _) {});
    final answer = await measuring;
    if (!wanted()) return;
    switch (answer) {
      case HypeBeastSearched(:final report):
        if (report.values case final values? when values.board == board) {
          update(values);
        }
        done();
      case HypeBeastFailed(:final reason):
        log.w('measure piece values on ${board.label}', reason);
    }
  }

  /// [question] searched on engine [seat], every report handed to
  /// [update]; the finished search last.
  Future<void> _stream(
    int seat,
    _Question question,
    int threads,
    bool Function() wanted,
    Stopwatch clock,
    void Function(_Found found) update,
  ) async {
    final start = await _acquire(seat, clocked: question.clocks != null);
    if (!wanted()) return;
    final HypeBeast engine;
    switch (start) {
      case HypeBeastStarted(engine: final started):
        engine = started;
      case HypeBeastStartFailed(:final reason):
        _stopped(reason);
        return;
      case null:
        return;
    }
    await _busy[seat];
    if (!wanted()) return;
    if (!clock.isRunning) clock.start();
    final searching = engine.search(
      _toAsk(question, threads),
      onReport: (report) {
        if (wanted()) update((report: report, decision: null, done: false));
      },
    );
    _busy[seat] = searching.then((_) {}, onError: (Object _) {});
    final answer = await searching;
    if (!wanted()) return;
    switch (answer) {
      case HypeBeastFailed(:final reason):
        _stopped('Analysis failed: $reason');
      case HypeBeastSearched(:final report, :final decision):
        update((report: report, decision: decision, done: true));
    }
  }

  /// Board 1 for its side to move, alone, with every line shown.
  List<_Question> _oneBoard(TablePosition position) => [
    if (position.legalMoves(BoardNumber.one).isNotEmpty)
      (
        table: position,
        played: _played(position),
        board: BoardNumber.one,
        coordinated: false,
        clocks: null,
      ),
  ];

  /// Each board with a move to make, for its side to move, coordinated,
  /// with the table's [clocks] when it has all four.
  List<_Question> _twoBoards(TablePosition position, TableClocks? clocks) => [
    for (final board in BoardNumber.values)
      if (position.legalMoves(board).isNotEmpty)
        (
          table: position,
          played: _played(position),
          board: board,
          coordinated: true,
          clocks: clocks,
        ),
  ];

  /// The game that led to [position], when it is the table on screen and
  /// moves alone led to it: the engine then sees a repeated position as one.
  ({TablePosition root, List<String> moves})? _played(TablePosition position) {
    final moves = position == lab.position ? lab.line.engineMoves : null;
    return moves == null ? null : (root: lab.line.root, moves: moves);
  }

  HypeBeastQuestion _toAsk(_Question question, int threads) => (
    position: question.table,
    played: question.played,
    board: question.board,
    lines: question.coordinated ? 1 : labLineCount,
    coordination: question.coordinated,
    clocks: question.clocks,
    threads: threads,
    budget: TimeBudget(searchTime),
  );

  void _remember(_SearchKey key, _Found found) {
    if (_searches.length > _rememberedSearches) _searches.clear();
    _searches[key] = found;
  }

  void _rememberTable(_TableKey key, PieceValues? values) {
    if (_tables.length > _rememberedSearches) _tables.clear();
    _tables[key] = values;
  }

  /// The table measured on [board], remembered alongside the searches of
  /// the same table, board count and clocks.
  _TableKey _tableKey(
    TablePosition position,
    LabBoards boards,
    BoardNumber board,
    TableClocks? clocks,
  ) => (
    position.dualFen,
    _played(position)?.moves.join(' '),
    boards,
    board,
    clocks?.option,
  );

  static _SearchKey _key(_Question question, LabBoards boards) => (
    question.table.dualFen,
    // The same table reached another way is another search.
    question.played?.moves.join(' '),
    boards,
    question.board,
    question.clocks?.option,
  );

  /// [found]'s rows for [question]'s board, A + B's side.
  List<EngineRow> _rows(
    TablePosition position,
    _Question question,
    _Found found,
  ) {
    final rows = seatRows(
      found.report,
      coordinated: question.coordinated,
      decision: found.done ? found.decision : null,
      count: labLineCount,
    );
    final team = position.mover(question.board).team;
    final shifts = rowShifts(rows);
    return [
      for (final (i, row) in rows.indexed)
        (
          move: row.move,
          reason: row.move == null ? found.report.reason : null,
          score: TableScore.forSeat(
            cp: row.cp,
            mate: row.mate,
            team: team,
            clipped: row.clipped,
          ),
          pv: row.pv,
          table: question.table,
          shift: shifts[i],
        ),
    ];
  }

  /// What [question]'s board adds to the table's score, A + B's side: its
  /// first row's score, or — when that row has none (a sit, or a move the
  /// coordinator chose without scoring it) — the score of the engine's
  /// main search there. Null while the board has neither.
  TableScore? _standing(
    TablePosition position,
    _Question question,
    _Found found,
    List<EngineRow> rows,
  ) {
    final first = rows.firstOrNull?.score;
    if (first != null && !first.isEmpty) return first;
    final main = found.report.mainScore;
    if (main == null) return null;
    return TableScore.forSeat(
      cp: main.cp,
      mate: main.mate,
      team: position.mover(question.board).team,
    );
  }

  /// The rows on screen for [board], when they are for the table shown.
  List<EngineRow> rowsOn(BoardNumber board) => switch (_lines) {
    LinesOn(:final position, :final boards, :final rows)
        when position == lab.position && boards == lab.boards =>
      rows[board] ?? const [],
    _ => const [],
  };

  /// What one more piece in hand is worth on [board] for the table shown,
  /// as far as it is known, and whether a table is still to come.
  ({PieceValues? values, bool awaiting}) valuesOn(BoardNumber board) =>
      switch (_lines) {
        LinesOn(
          :final position,
          :final boards,
          :final values,
          :final thinking,
          :final measuring,
        )
            when position == lab.position && boards == lab.boards =>
          (
            values: values[board],
            awaiting: values[board] == null && (thinking || measuring),
          ),
        LinesOn() => (values: null, awaiting: true),
        _ => (values: null, awaiting: false),
      };

  /// The first row's move on [board] played there; nothing when it would
  /// sit or has not reported.
  void playBest(BoardNumber board) {
    if (rowsOn(board).firstOrNull?.move case final uci?) lab.play(board, uci);
  }

  /// Engine [seat], started the first time it is needed and again after
  /// it went away, or why it did not start; null when nobody is asking any
  /// more. One that was given clocks is quit and another started for a
  /// search without them ([clocked] false), since it cannot forget them. A
  /// start that throws is a start that failed, and the next one tries
  /// again.
  Future<HypeBeastStart?> _acquire(int seat, {required bool clocked}) async {
    final running = _engines[seat];
    if (running != null && running.clocked && !clocked) {
      _engines[seat] = null;
      _busy[seat] = running.quit();
    } else if (running != null) {
      return HypeBeastStarted(running);
    }
    final starting = _starting[seat] ??= _startEngine();
    HypeBeastStart start;
    try {
      start = await starting;
    } on Object catch (error, stack) {
      log.e('start the bughouse engine', '$error\n$stack');
      start = const HypeBeastStartFailed('The bughouse engine did not start.');
    } finally {
      if (identical(_starting[seat], starting)) _starting[seat] = null;
    }
    switch (start) {
      case HypeBeastStartFailed():
        return start;
      case HypeBeastStarted(:final engine):
        // Left or gone while it started: nobody is asking any more.
        if (_disposed || !_open) {
          unawaited(engine.quit());
          return null;
        }
        // Two waiting on one start share its engine.
        if (_engines[seat] case final other?) return HypeBeastStarted(other);
        _engines[seat] = engine;
        unawaited(engine.exited.then((_) => _lost(seat, engine)));
        return start;
    }
  }

  /// Lets go of an engine that went away, so the next search starts one.
  void _lost(int seat, HypeBeast engine) {
    if (identical(_engines[seat], engine)) _engines[seat] = null;
  }

  /// An engine could not answer: the switch goes off and says why.
  void _stopped(String reason) {
    _on = false;
    _cancelRuns();
    _quitAll();
    _set(LinesStopped(reason));
  }

  void _set(LabLines lines) {
    if (_disposed) return;
    _lines = lines;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _runs.close();
    _ticker?.cancel();
    lab.removeListener(_labChanged);
    if (_engines.any((engine) => engine != null)) {
      log.i('quit the bughouse engine');
    }
    _quitAll();
    super.dispose();
  }
}

/// Searches kept for the session before the memory starts over.
const _rememberedSearches = 4000;

/// A search: the table, the moves that led to it, the board count, the
/// board, and the clocks sent with it.
typedef _SearchKey = (String, String?, LabBoards, BoardNumber, String?);

/// A table measured on a board, keyed as the search on it is.
typedef _TableKey = _SearchKey;

/// What the engine is asked about: the table, how many boards, and the
/// four clocks when there are all four.
typedef _Asked = (TablePosition, LabBoards, TableClocks?);

/// One analysis of a table: its searches as far as they have gone, the
/// piece values measured on its boards (null: measured, and the engine gave
/// none), whether more are to come, and the time since the first search
/// went out.
final class _Run {
  _Run(this.position, this.boards, this.questions);

  final TablePosition position;
  final LabBoards boards;
  final List<_Question> questions;
  final found = <BoardNumber, _Found>{};
  final measured = <BoardNumber, PieceValues?>{};
  bool measuring = false;

  /// Started by the first search sent, not by the engine's install.
  final clock = Stopwatch();

  bool get thinking =>
      found.values.where((f) => f.done).length < questions.length;
}

/// What a board's search has shown, its decision, and whether it ended.
typedef _Found = ({SeatReport report, SeatDecision? decision, bool done});

/// One board's search.
typedef _Question = ({
  TablePosition table,
  ({TablePosition root, List<String> moves})? played,
  BoardNumber board,
  bool coordinated,
  TableClocks? clocks,
});
