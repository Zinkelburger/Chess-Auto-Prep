import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../chess/bughouse/hivemind.dart';
import '../../chess/bughouse/hivemind_options.dart';
import '../../chess/bughouse/table.dart';
import '../../diagnostics/log.dart';
import '../../engines/hivemind_engine.dart';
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
    this.backend,
    this.note,
    this.over = false,
  });

  final TablePosition position;
  final LabBoards boards;
  final Map<BoardNumber, List<EngineRow>> rows;

  /// A + B's chance: the first line's of each search, and with two teams
  /// on move, their mean (a mate either proves is the score).
  final TableScore score;

  /// The size of the searches the rows come from, together; null before
  /// there are rows.
  final int? nodes;
  final bool thinking;

  /// How much of the thinking time has gone, 0 to 1; null while the engine
  /// is still starting.
  final double? progress;

  /// What the engine runs on, in a word or two: `CPU`, `NVIDIA GPU`.
  final String? backend;

  /// What the engine is doing while it has nothing to show: building its
  /// TensorRT engine on a first GPU start.
  final String? note;

  /// Whether the engine holds the game over: a board is mated or drawn.
  final bool over;
}

/// The engine is on but could not answer; it stays off until switched on
/// again. [offerCpu] when the built-in CPU build is the way on.
final class LinesStopped extends LabLines {
  const LinesStopped(this.reason, {this.offerCpu = false});

  /// A sentence for the user.
  final String reason;
  final bool offerCpu;
}

/// One of a board's rows: the move as UCI — null when the team would rather
/// wait there — A + B's score for its line, that board's moves along the
/// line, the table it was searched on, and how far it falls behind the
/// board's first row, 0 to 1, for the width of its arrow.
typedef EngineRow = ({
  String? move,
  TableScore score,
  List<String> pv,
  TablePosition table,
  double shift,
});

/// Rows shown per board.
const labLineCount = 3;

/// Hivemind 3 over the table on screen while its switch is on.
///
/// Hivemind searches for a team, on both boards at once. Two boards: each
/// team with a player on move is searched, and its rows go to the boards
/// where it is on move; with both players to move on one team, one search
/// serves both boards. One board: the team on move on board 1 is searched,
/// with board 2 as the table has it, and board 1's half of each line is
/// shown. Hivemind has no sound one-board mode: its crazyhouse variant
/// plays by crazyhouse's capture rules on a fixed partner board.
///
/// The four clocks are sent when two boards show all of them; otherwise the
/// clocks are level. The searches of one analysis share the thinking time
/// the settings give on one
/// engine process, one after the other, shown as they report; then the
/// analysis rests until the table changes. A new position, board count or
/// switch makes whatever the engine was doing stale: its search is cut
/// short and its answer dropped. Finished searches are remembered for the
/// session. The engine is quit when the mode is left, and when the
/// settings come to name another engine: that one is started and asked
/// about the table on screen, and what the other found is forgotten.
final class LabEngine extends ChangeNotifier {
  LabEngine({
    required this.lab,
    required this._startEngine,
    required this.options,
    this.settingsChanged,
    this.onUseCpu,
  }) : _running = options() {
    lab.addListener(_labChanged);
    settingsChanged?.addListener(_settingsChanged);
  }

  final BughouseLab lab;

  /// Starts one engine process; the start's notes on the way, as a GPU
  /// build's first start building its TensorRT engine, go to the callback.
  /// A start under way when `abandoned` completes may end there and then.
  final Future<HivemindStart> Function(
    void Function(String note) preparing,
    Future<void> abandoned,
  )
  _startEngine;

  /// How Hivemind runs, as the settings say now; [settingsChanged] tells
  /// when that may have changed.
  final HivemindOptions Function() options;
  final Listenable? settingsChanged;

  /// The options the engine was last started under.
  HivemindOptions _running;

  /// Switches the settings to the built-in CPU build; null where there is
  /// no such switch.
  final VoidCallback? onUseCpu;

  LabLines _lines = const LinesOff();
  bool _on = false;
  bool _open = false;
  bool _disposed = false;

  /// What the lines were last asked for; a hover or a flip changes nothing.
  _Asked? _asked;

  /// The engine's runs: everything that makes its work stale overtakes
  /// the one under way.
  final _runs = Latest();

  Hivemind? _engine;

  /// The start under way, which everyone who needs the engine waits for: the
  /// engine once it is [_engine], null when it did not start or was
  /// overtaken. Dropping it cancels its ticket in [_starts] and completes
  /// `abandoned`.
  ({Future<Hivemind?> engine, Completer<void> abandoned})? _starting;
  final _starts = Latest();

  /// What the engine is on, which its next search waits for, and which the
  /// next engine's start waits for once this one was quit.
  Future<void> _busy = Future.value();

  /// What the starting engine last said about itself.
  String? _note;

  final _searches = <_SearchKey, _Found>{};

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

  /// The mode is off screen: the engine is quit; one still starting is kept
  /// for a return before it arrives, and is quit then if there was none. What
  /// was found stays, and the switch stays as it was for the return.
  void close() {
    _open = false;
    _cancelRuns();
    if (_starting == null) _quit();
  }

  void _settingsChanged() {
    final now = options();
    final same = now.sameEngine(_running);
    _running = now;
    if (!same) {
      // Another engine is asked afresh: its answer, or why it cannot give
      // one, is what choosing it was for.
      _searches.clear();
      restart();
    } else {
      // A new thinking time is a new question.
      _labChanged();
    }
  }

  /// The engine running is quit and the next search starts one. What was
  /// found stays.
  void restart() {
    _cancelRuns();
    _quit();
    _asked = null;
    _labChanged();
  }

  /// Runs on the built-in CPU build from now on, and switches on.
  void useCpu() {
    onUseCpu?.call();
    if (!_on) toggle();
  }

  /// Lets go of the engine: one running is quit now, one still starting is
  /// stopped, or quit as it arrives. The next one starts after that.
  void _quit() {
    if (_starting case (:final engine, :final abandoned)?) {
      _busy = engine;
      abandoned.complete();
    }
    if (_engine case final engine?) _busy = engine.quit();
    _starts.cancel();
    _starting = null;
    _engine = null;
    _note = null;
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
      _engine?.stop();
      _set(const LinesOff());
    }
  }

  void _labChanged() {
    if (!_on || !_open) return;
    final asked = (lab.position, lab.boards, _clocks(), options().thinkTime);
    if (asked == _asked) return;
    _asked = asked;
    _cancelRuns();
    final run = _runs.begin();
    _engine?.stop();
    _set(LinesOn(position: lab.position, boards: lab.boards, note: _note));
    unawaited(_analyse(run, asked));
  }

  /// The four clocks the boards show: with two boards, when every seat has
  /// one.
  TableClocks? _clocks() {
    if (lab.single) return null;
    final [a, b, c, d] = [for (final seat in Seat.values) lab.timeLeft(seat)];
    if (a == null || b == null || c == null || d == null) return null;
    return TableClocks(a: a, b: b, c: c, d: d);
  }

  Future<void> _analyse(Ticket ticket, _Asked asked) async {
    final (position, boards, clocks, time) = asked;
    bool wanted() => _on && _open && ticket.current;
    final questions = _questions(position, boards);
    final run = _Run(position, boards, questions, time);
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
      final known = _searches[_key(position, question.team, clocks, time)];
      if (known != null) {
        run.found[question.team] = known;
      } else {
        searching.add(question);
      }
    }
    show();
    if (searching.isEmpty) return;
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) => show());
    final each = time ~/ searching.length;
    for (final question in searching) {
      final ok = await _stream(
        position,
        question,
        clocks,
        each,
        wanted,
        run.clock,
        (f) {
          run.found[question.team] = f;
          if (f.done) _remember(_key(position, question.team, clocks, time), f);
          show();
        },
      );
      if (!ok || !wanted()) return;
    }
  }

  /// The teams to search and the boards each one's rows go to.
  static List<_Question> _questions(TablePosition position, LabBoards boards) {
    if (boards == LabBoards.one) {
      return [
        (
          team: position.mover(BoardNumber.one).team,
          boards: const [BoardNumber.one],
        ),
      ];
    }
    return [
      for (final team in Team.values)
        if (position.hasMove(team))
          (
            team: team,
            boards: [
              for (final board in BoardNumber.values)
                if (position.mover(board).team == team) board,
            ],
          ),
    ];
  }

  /// What [run] shows now.
  LinesOn _linesOf(_Run run) {
    final _Run(:position, :boards, :questions, :found, :clock) = run;
    final thinking = run.thinking;
    final rows = <BoardNumber, List<EngineRow>>{};
    final firsts = <TableScore>[];
    for (final question in questions) {
      final f = found[question.team];
      if (f == null) continue;
      for (final board in question.boards) {
        rows[board] = _rows(position, question.team, board, f);
      }
      if (f.report.lines.firstOrNull case final line?) {
        firsts.add(
          TableScore.forTeam(cp: line.cp, mate: line.mate, team: question.team),
        );
      }
    }
    final over = found.values.any((f) => f.best is JointOver);
    return LinesOn(
      position: position,
      boards: boards,
      rows: over ? const {} : rows,
      score: over ? const TableScore() : TableScore.combined(firsts),
      nodes: found.isEmpty
          ? null
          : found.values.fold<int>(0, (sum, f) => sum + f.report.nodes),
      thinking: thinking && !over,
      progress: !thinking || over
          ? 1.0
          : clock.isRunning
          ? (clock.elapsedMilliseconds / run.time.inMilliseconds).clamp(
              0.0,
              1.0,
            )
          : null,
      backend: _engine == null ? null : backendWord(_engine!.backend),
      note: clock.isRunning ? null : _note,
      over: over,
    );
  }

  /// [found]'s rows for [board], whose player on move is of [team].
  static List<EngineRow> _rows(
    TablePosition position,
    Team team,
    BoardNumber board,
    _Found found,
  ) {
    final decision = switch (found.best) {
      JointPlay(:final action) => action,
      _ => null,
    };
    final rows = boardRows(found.report, board, decision: decision);
    final scores = [
      for (final row in rows)
        TableScore.forTeam(cp: row.cp, mate: row.mate, team: team),
    ];
    final shifts = rowShifts([for (final s in scores) s.chanceFor(team)]);
    return [
      for (final (i, row) in rows.indexed)
        (
          move: row.move,
          score: scores[i],
          pv: row.pv,
          table: position,
          shift: shifts[i],
        ),
    ];
  }

  /// [question] on [position] searched for [time], every report handed to [update]; the
  /// finished search last. False when the engine could not answer.
  Future<bool> _stream(
    TablePosition position,
    _Question question,
    TableClocks? clocks,
    Duration time,
    bool Function() wanted,
    Stopwatch clock,
    void Function(_Found found) update,
  ) async {
    final engine = await _acquire();
    if (engine == null || !wanted()) return false;
    await _busy;
    if (!wanted()) return false;
    if (!clock.isRunning) clock.start();
    final searching = engine.search(
      (
        position: position,
        team: question.team,
        clocks: clocks ?? const TableClocks.level(Duration.zero),
        time: time,
      ),
      onReport: (report) {
        if (wanted()) update((report: report, best: null, done: false));
      },
    );
    _busy = searching.then((_) {}, onError: (Object _) {});
    final answer = await searching;
    if (!wanted()) return false;
    switch (answer) {
      case HivemindFailed(:final reason):
        _stopped('Analysis failed: $reason');
        return false;
      case HivemindSearched(:final report, :final best):
        update((report: report, best: best, done: true));
        return true;
    }
  }

  void _remember(_SearchKey key, _Found found) {
    if (_searches.length > _rememberedSearches) _searches.clear();
    _searches[key] = found;
  }

  static _SearchKey _key(
    TablePosition position,
    Team team,
    TableClocks? clocks,
    Duration time,
  ) => (position.dualFen, team, clocks?.toString(), time);

  /// The rows on screen for [board], when they are for the table shown.
  List<EngineRow> rowsOn(BoardNumber board) => switch (_lines) {
    LinesOn(:final position, :final boards, :final rows)
        when position == lab.position && boards == lab.boards =>
      rows[board] ?? const [],
    _ => const [],
  };

  /// The first row's move on [board] played there; nothing when it would
  /// wait or has not reported.
  void playBest(BoardNumber board) {
    if (rowsOn(board).firstOrNull?.move case final uci?) lab.play(board, uci);
  }

  /// The engine, started the first time it is needed and again after it
  /// went away; null when it did not start — the switch then says why — or
  /// nobody is asking any more.
  Future<Hivemind?> _acquire() async {
    if (_engine case final engine?) return engine;
    if (_starting == null) {
      final abandoned = Completer<void>();
      _starting = (
        engine: _start(_starts.begin(), abandoned.future),
        abandoned: abandoned,
      );
    }
    return _starting!.engine;
  }

  /// Starts an engine and takes it on as [_engine], unless it was let go of
  /// meanwhile: then it is quit, and only once it has gone is this over. A
  /// start that throws is a start that failed, and the next one tries again.
  Future<Hivemind?> _start(Ticket ticket, Future<void> abandoned) async {
    // One process at a time: an engine that is quitting has gone before
    // the next starts, as two on one GPU may not both fit.
    await _busy.then((_) {}, onError: (Object _) {});
    if (ticket.overtaken) return null;
    HivemindStart start;
    try {
      start = await _startEngine((note) {
        if (ticket.current) _preparing(note);
      }, abandoned);
    } on Object catch (error, stack) {
      log.e('start Hivemind', '$error\n$stack');
      start = const HivemindStartFailed('Hivemind did not start.');
    }
    if (ticket.overtaken) {
      if (start case HivemindStarted(:final engine)) await engine.quit();
      return null;
    }
    _starting = null;
    _note = null;
    switch (start) {
      case HivemindStartFailed(:final reason, :final offerCpu):
        if (_on && _open) _stopped(reason, offerCpu: offerCpu);
        return null;
      case HivemindStarted(:final engine):
        _engine = engine;
        unawaited(engine.exited.then((_) => _lost(engine)));
        if (_open) return engine;
        // Left while it started, and not come back to.
        _quit();
        return null;
    }
  }

  void _preparing(String note) {
    _note = note;
    if (_lines case final LinesOn lines when lines.nodes == null) {
      _set(LinesOn(position: lines.position, boards: lines.boards, note: note));
    }
  }

  /// Lets go of an engine that went away, so the next search starts one.
  void _lost(Hivemind engine) {
    if (identical(_engine, engine)) _engine = null;
  }

  /// The engine could not answer: the switch goes off and says why.
  void _stopped(String reason, {bool offerCpu = false}) {
    _on = false;
    _cancelRuns();
    _quit();
    _set(LinesStopped(reason, offerCpu: offerCpu));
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
    settingsChanged?.removeListener(_settingsChanged);
    if (_engine != null) log.i('quit Hivemind');
    _quit();
    super.dispose();
  }
}

/// What the engine says it runs on, in a word or two for the status.
String backendWord(String backend) {
  final low = backend.toLowerCase();
  if (low.contains('tensorrt')) return 'NVIDIA GPU';
  if (low.contains('coreml') || low.contains('core ml')) return 'Core ML';
  if (low.contains('cpu')) return 'CPU';
  return backend;
}

/// Searches kept for the session before the memory starts over.
const _rememberedSearches = 4000;

/// A search: the table, the team, the clocks sent and the time given.
typedef _SearchKey = (String, Team, String?, Duration);

/// What the engine is asked about: the table, how many boards, the four
/// clocks when there are all four, and the thinking time.
typedef _Asked = (TablePosition, LabBoards, TableClocks?, Duration);

/// One analysis of a table: its searches as far as they have gone, and the
/// time since the first search went out.
final class _Run {
  _Run(this.position, this.boards, this.questions, this.time);

  final TablePosition position;
  final LabBoards boards;
  final List<_Question> questions;
  final Duration time;
  final found = <Team, _Found>{};

  /// Started by the first search sent, not by the engine's start.
  final clock = Stopwatch();

  bool get thinking =>
      found.values.where((f) => f.done).length < questions.length;
}

/// What a team's search has shown, its answer, and whether it ended.
typedef _Found = ({HivemindReport report, JointBest? best, bool done});

/// One search: the team, and the boards its rows go to.
typedef _Question = ({Team team, List<BoardNumber> boards});
