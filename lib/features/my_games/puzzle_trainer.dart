import 'dart:async';

import 'package:dartchess/dartchess.dart' show Move;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/pgn/chapter_edits.dart' show playedAlready;
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/tree_edit.dart' show moveNode;
import '../../chess/pv_text.dart';
import '../../chess/tactics/puzzle.dart';
import '../../chess/tactics/puzzle_edits.dart';
import '../../chess/tactics/puzzle_run.dart';
import '../../engines/alternative_answer.dart';
import '../../engines/engine_supervisor.dart';
import '../../storage/chapter_files.dart';
import '../../storage/settings_store.dart';
import '../../workspace/analysis/engine_analysis.dart';
import '../../workspace/board/board_claim.dart';
import '../../workspace/document/document_session.dart';
import 'puzzle_state.dart';
import 'tactics_set.dart';

/// Puts a game of the set on the board, through the window's door for
/// documents, and answers whether it got there.
typedef OpenPuzzle = Future<bool> Function(ChapterRef set, int game);

/// How long the opponent's reply waits after a right move, so the move just
/// made is seen before the answer to it.
const replyDelay = Duration(milliseconds: 600);

/// How long a solved puzzle stays up before the next one, with auto-advance.
const advanceDelay = Duration(seconds: 3);

/// A sitting of puzzles over the workspace: the run, the puzzle on the
/// board, and what the user does to it.
///
/// A puzzle is a game of the set with the workspace showing only the moves
/// found so far ([DocumentSession.showOnlyTo]). The board's moves come here
/// instead of into the document; a right one moves the cursor along the
/// answer and the opponent's reply follows, a wrong one is said and left
/// off the board. The first attempt at each puzzle is written back into
/// its game's headers, in the set format's order.
///
/// Whatever game of the set comes onto the board while a run is going —
/// from the list, the next button, the arrow keys — is the puzzle; another
/// document ends the puzzle on the board but not the run. Once the puzzle
/// has been put down ([putDown]: something else has the board), a game of
/// the set arriving is just a game until a puzzle is asked for again. A
/// puzzle put down comes back as it was left: the moves found, the words
/// about the last one, the clock.
///
/// The puzzles of one game can be played in a sitting of their own
/// ([startGame]). A sitting already under way waits aside with its results
/// and is there to go on with once the game's is over.
final class PuzzleTrainer extends ChangeNotifier {
  PuzzleTrainer({
    required this._set,
    required DocumentSession session,
    required this._analysis,
    required this._settings,
    required this._open,
    this.alternativeEngine,
    this._now = DateTime.now,
  }) : _session = session,
       _showing = (source: session.source, game: session.game) {
    _session.addListener(_documentChanged);
    _session.anyChange.addListener(_positionChanged);
    _analysis.addListener(_analysisChanged);
  }

  final TacticsSet _set;
  final DocumentSession _session;
  final EngineAnalysis _analysis;
  final SettingsStore _settings;
  final OpenPuzzle _open;
  final DateTime Function() _now;
  final Future<EngineStart> Function()? alternativeEngine;
  final board = ValueNotifier<BoardClaim?>(null);
  AlternativeAnswer? _alternative;

  /// Where the alternative answer is being checked: the set game and the
  /// expected move's position. A save of the set that keeps both, as a My
  /// games review adding puzzles does, does not cancel the check.
  ({ChapterRef? source, int? game, Fen expected})? _checking;
  PvMove? _alternativeMove;

  PuzzleRun? _run;
  PuzzleUp? _up;

  /// The puzzle put down before it was done with, to come back as it was.
  _Left? _left;

  /// The sittings under way when a game's own was started, latest last.
  final _aside = <({PuzzleRun run, _Left? left})>[];
  Timer? _replyTimer;
  Timer? _advanceTimer;
  PuzzleUp? _replyDue;
  PuzzleUp? _advanceDue;
  bool _suspended = false;

  /// Set by [putDown] and cleared by the next puzzle asked for, so walking
  /// the set's games in another mode does not put puzzles up behind it.
  bool _parked = false;
  bool _disposed = false;

  /// The document and game the session had on the board when last heard,
  /// so an edit, a flip or an answer hidden is not taken for a game coming.
  ({ChapterRef? source, int? game}) _showing;

  /// The sitting under way, or null.
  PuzzleRun? get run => _run;

  /// The puzzle on the board, or null when none is.
  PuzzleUp? get up => _up;

  /// What the last run came to, until the user closes it or goes on with
  /// another puzzle; null otherwise.
  Recap? get recap => _up == null ? _finished : null;
  Recap? _finished;

  bool get autoAdvance => _settings.value.autoAdvance;

  /// Keeps [on] in the settings, for this sitting and the next launch. The
  /// pane listens here, not to the settings, so this says it changed.
  void setAutoAdvance(bool on) {
    if (!on) {
      _advanceTimer?.cancel();
      _advanceTimer = null;
      _advanceDue = null;
    }
    if (on == autoAdvance) return;
    unawaited(_settings.update(_settings.value.copyWith(autoAdvance: on)));
    notifyListeners();
  }

  /// Pauses delayed work while shutdown drains accepted writes. The current
  /// puzzle, answer frontier and run stay intact if the close is cancelled.
  void suspend() {
    if (_disposed || _suspended) return;
    _suspended = true;
    _stopTimers();
    _cancelAlternative();
    notifyListeners();
  }

  /// Restarts a pending delay only for the exact puzzle state it belonged to.
  /// The full delay runs again, so cancelling close never jumps immediately.
  void resume() {
    if (_disposed || !_suspended) return;
    _suspended = false;
    _armReply();
    _armAdvance();
  }

  /// Starts a run over the filtered queue, from [first] when given.
  Future<void> start({Puzzle? first}) async {
    if (_disposed || _suspended) return;
    final queue = [for (final puzzle in _set.queue) puzzle.fen];
    if (first != null) {
      queue
        ..remove(first.fen)
        ..insert(0, first.fen);
    }
    if (queue.isEmpty) return;
    await _begin(PuzzleRun(queue: queue));
  }

  /// Starts a sitting of just the puzzles of the user's game [gameId], in
  /// the order they were played, or goes on with the one under way. Another
  /// sitting waits aside until this one is over.
  Future<void> startGame(String gameId) async {
    if (_disposed || _suspended) return;
    final queue = [for (final puzzle in _set.ofGame(gameId)) puzzle.fen];
    if (queue.isEmpty) return;
    if (listEquals(_run?.queue, queue)) return continueSession();
    await _beginOver(PuzzleRun(queue: queue));
  }

  /// Puts [puzzle] up now, in the run under way or in a new one from it.
  Future<void> show(Puzzle puzzle) async {
    if (_disposed || _suspended) return;
    if (_run == null) return start(first: puzzle);
    await _bringUp(puzzle.fen);
  }

  /// The puzzles are in front of the user again: the sitting that was put
  /// down goes on where it was, unless a recap is being read.
  void comeBack() {
    if (_disposed || _up != null || recap != null) return;
    _parked = false;
    unawaited(continueSession());
  }

  /// The set is on its way to the board, whose puzzle takes the sitting up
  /// again as it arrives.
  void expect() {
    if (recap == null) _parked = false;
  }

  /// Returns to a parked session without discarding its results.
  Future<void> continueSession() async {
    if (_disposed || _suspended || _run == null || _up != null) return;
    final run = _run!;
    final available = {for (final puzzle in _set.puzzles) puzzle.fen};
    final wanted = _left?.up.puzzle.fen ?? run.seen.lastOrNull;
    final next = available.contains(wanted)
        ? wanted
        : run.queue.where(available.contains).firstOrNull;
    if (next == null) return end();
    await _bringUp(next);
  }

  /// The failed and skipped puzzles of the last run that can be played
  /// again: one deleted since is not among them.
  List<Fen> get retry {
    final again = _finished?.retry ?? const <Fen>[];
    if (_set.state is! SetReady) return again;
    final held = {for (final puzzle in _set.puzzles) puzzle.fen};
    return [...again.where(held.contains)];
  }

  /// Plays [retry]; with none left the recap is put away.
  Future<void> retryMistakes() async {
    if (_disposed || _suspended) return;
    final again = retry;
    if (again.isEmpty) return closeRecap();
    await _beginOver(PuzzleRun(queue: again));
  }

  /// Puts the recap away.
  void closeRecap() {
    _finished = null;
    notifyListeners();
  }

  /// Ends the run and shows what it came to. A sitting this one was started
  /// over is the one under way again, put down as it was left.
  void end() {
    final run = _run;
    if (run == null) return;
    _cancelTimers();
    _finished = run.recap;
    final before = _aside.isEmpty ? null : _aside.removeLast();
    _run = before?.run;
    _left = before?.left;
    if (before != null) _parked = true;
    if (_up != null) {
      _up = null;
      _session.showOnlyTo(null);
    }
    notifyListeners();
  }

  /// Takes the puzzle off the board and keeps the run: something else has
  /// the board now, and nothing played on it is judged. [continueSession]
  /// puts the puzzle back as it is now; one clicked in the list comes up in
  /// the same run.
  void putDown() {
    _parked = true;
    if (_up == null) return;
    _setDown();
    _session.showOnlyTo(null);
    notifyListeners();
  }

  /// Notes the puzzle up as it stands and takes it down.
  void _setDown() {
    final up = _up;
    if (up == null) return;
    final alternative = up.finished ? _alternativeMove : null;
    // First, so a check under way is noted as called off.
    _cancelTimers();
    _left = (
      up: _up!,
      cursor: _set.isOpen && _session.game == up.puzzle.index
          ? _session.cursor.value
          : up.frontier,
      alternative: alternative,
      at: _now(),
    );
    _up = null;
  }

  /// A move made on the board. On a puzzle it is judged; anywhere else it
  /// goes into the document as usual.
  void play(String uci) {
    if (_disposed || _suspended) return;
    final up = _up;
    if (up == null || !_set.isOpen) return _session.playMove(uci);
    if (up.waiting) return;
    final reached = playedAlready(
      _session.chapter!,
      at: _session.cursor.value,
      uci: uci,
    );
    if (up.finished) {
      // Once found or shown, the answer can be walked on the board; nothing
      // else is played into the set.
      if (reached != null) _session.cursor.goTo(reached);
      return;
    }
    if (_session.cursor.value != up.frontier) return;
    if (reached == up.frontier.mainChild) return _found(up);
    final candidate = pvMoves(_session.cursor.fen, [uci]).firstOrNull;
    if (candidate == null) return;
    if (_settings.value.acceptAlternativeAnswers) {
      unawaited(_checkAlternative(up, candidate));
      return;
    }
    _missed(up, uci);
  }

  Future<void> _checkAlternative(PuzzleUp up, PvMove move) async {
    final expected = _session.tree?.nodeAt(up.frontier.mainChild);
    final launch = alternativeEngine;
    if (expected == null || launch == null) {
      _up = up.copyWith(
        feedback: const AnswerNotChecked('No engine available.'),
      );
      notifyListeners();
      return;
    }
    final check = AlternativeAnswer(launch);
    _alternative = check;
    _checking = (
      source: _session.source,
      game: _session.game,
      expected: expected.fen,
    );
    _alternativeMove = move;
    _showAlternative(move);
    final checking = up.copyWith(
      feedback: const CheckingAnswer(),
      waiting: true,
    );
    _up = checking;
    notifyListeners();
    final verdict = await check.compare(
      expected: expected.fen,
      played: move.after,
    );
    if (_disposed ||
        _suspended ||
        !identical(_alternative, check) ||
        !identical(_up, checking)) {
      return;
    }
    _alternative = null;
    _checking = null;
    board.value = null;
    switch (verdict) {
      case AlternativeScored(accepted: true):
        _solved(up, feedback: AlternativeSolved(move.san));
        _showAlternative(move);
      case AlternativeScored(accepted: false):
        _alternativeMove = null;
        _missed(up.copyWith(waiting: false), move.uci);
      case AlternativeUnavailable(:final reason):
        _alternativeMove = null;
        _up = up.copyWith(feedback: AnswerNotChecked(reason), waiting: false);
        notifyListeners();
    }
  }

  void _showAlternative(PvMove move) {
    board.value = BoardClaim(
      fen: move.after,
      orientation: _session.orientation,
      onMove: null,
      lastMove: move.uci,
    );
  }

  /// Analyze the accepted move without adding it to the stored answer.
  void inspectAlternative() {
    final move = _alternativeMove;
    final up = _up;
    if (move == null || up == null || !up.finished) return;
    _alternativeMove = null;
    board.value = null;
    _session.cursor.showCommentLine(up.frontier, [move], 0);
  }

  // The E shortcut and Actions menu must inspect the same position as Analyze.
  void _analysisChanged() {
    if (!_disposed && _analysis.enabled) inspectAlternative();
  }

  void _positionChanged() {
    if (_disposed || board.value == null) return;
    final up = _up;
    if (up == null ||
        _session.cursor.value != up.frontier ||
        (_alternative != null && !_stillChecking(up))) {
      _cancelAlternative();
      notifyListeners();
    }
  }

  bool _stillChecking(PuzzleUp up) {
    final checking = _checking;
    return checking != null &&
        _session.source == checking.source &&
        _session.game == checking.game &&
        _session.tree?.nodeAt(up.frontier.mainChild)?.fen == checking.expected;
  }

  void _cancelAlternative() {
    final check = _alternative;
    _alternative = null;
    _checking = null;
    _alternativeMove = null;
    board.value = null;
    if (check == null) return;
    unawaited(check.cancel());
    if (_up?.feedback is CheckingAnswer) {
      _up = _up!.copyWith(
        waiting: false,
        feedback: const AnswerNotChecked('Check cancelled. Try again.'),
      );
    }
  }

  void _found(PuzzleUp up) {
    final path = up.frontier.mainChild;
    _session.showOnlyTo(path);
    _session.cursor.goTo(path);
    final next = up.advanced(path);
    if (next.found >= next.puzzle.answer.length) return _solved(next);
    _up = next.copyWith(
      feedback: Correct(next.userMovesFound, next.puzzle.movesToFind),
      waiting: true,
    );
    _replyDue = _up;
    _armReply();
    notifyListeners();
  }

  /// The opponent's move of the answer, then the solver's turn again — or
  /// the end, for an answer that finishes on the opponent's move.
  void _reply() {
    final up = _up;
    if (up == null || _disposed || _suspended) return;
    final path = up.frontier.mainChild;
    _session.showOnlyTo(path);
    _session.cursor.goTo(path);
    final next = up.advanced(path).copyWith(waiting: false);
    if (next.found >= next.puzzle.answer.length) return _solved(next);
    _up = next;
    notifyListeners();
  }

  void _solved(PuzzleUp up, {Feedback feedback = const Solved()}) {
    _up = up.copyWith(feedback: feedback, waiting: false, finished: true);
    _record(up, Outcome.solved);
    _session.showOnlyTo(null);
    if (autoAdvance) {
      _advanceDue = _up;
      _armAdvance();
    }
    notifyListeners();
  }

  void _missed(PuzzleUp up, String uci) {
    final move = Move.parse(uci);
    final san = move == null
        ? uci
        : moveNode(_session.cursor.fen, move)?.san ?? uci;
    _up = up.copyWith(feedback: Incorrect(san));
    _record(up, Outcome.failed);
    notifyListeners();
  }

  /// Shows the rest of the answer and steps to its next move. Nothing is
  /// written, then or when the puzzle is played again after a reset or a
  /// step back: a revealed puzzle counts as skipped.
  void showSolution() {
    if (_disposed || _suspended) return;
    final up = _up;
    if (up == null || up.finished) return;
    _cancelTimers();
    _run = _run?.revealedAt(up.puzzle.fen);
    final rest =
        _session.tree?.lineTo(_session.tree!.endOfLineFrom(up.frontier)) ??
        const [];
    _up = up.copyWith(
      feedback: Revealed([for (final node in rest.skip(up.found)) node.san]),
      waiting: false,
      finished: true,
    );
    _session.showOnlyTo(null);
    _session.cursor.goTo(up.frontier.mainChild);
    notifyListeners();
  }

  /// Back to the puzzle's position with the answer hidden again. The
  /// attempt already made still stands.
  void reset() {
    if (_disposed || _suspended) return;
    final up = _up;
    if (up == null) return;
    _cancelTimers();
    // The rating just given stays: up.puzzle still holds the file's old one.
    _up = PuzzleUp.start(
      up.puzzle,
      at: _now(),
      decided: up.decided,
    ).copyWith(stars: up.stars);
    _session.showOnlyTo(const NodePath.root());
    _session.cursor.goTo(const NodePath.root());
    notifyListeners();
  }

  /// The next puzzle of the run, or the recap after the last.
  Future<void> next() async {
    if (_disposed || _suspended) return;
    final run = _run;
    if (run == null) return;
    _cancelTimers();
    var following = run.after(_up?.puzzle.fen);
    // A puzzle deleted since the run began is passed over. Only a set that
    // was read can say a puzzle is gone: one that is loading or could not
    // be read has no puzzles, and would end the sitting.
    if (_set.state is SetReady) {
      while (following != null &&
          _set.puzzles.every((p) => p.fen != following)) {
        following = run.after(following);
      }
    }
    if (following == null) return end();
    await _bringUp(following);
  }

  /// The puzzle shown before the one on the board in this run, or null.
  Fen? get _before {
    final run = _run;
    final current = _up?.puzzle.fen;
    if (run == null) return null;
    final at = current == null ? run.seen.length : run.seen.indexOf(current);
    return at > 0 ? run.seen[at - 1] : null;
  }

  bool get hasPrevious => _before != null;

  /// Back to the puzzle shown before this one. An attempt already made at
  /// it still stands, so trying it again writes nothing.
  Future<void> previous() async {
    if (_disposed || _suspended) return;
    final before = _before;
    if (before == null) return;
    _cancelTimers();
    await _bringUp(before);
  }

  /// Rates the puzzle on the board, 1 to 5; 0 takes the rating away. One
  /// star hides it from the queue from now on; a run never shows a puzzle
  /// twice, so the run under way is not changed.
  void rate(int stars) {
    if (_disposed || _suspended) return;
    final up = _up;
    if (up == null) return;
    _cancelTimers(keepAccepted: true);
    final refusal = _session.apply(
      (set) => ratePuzzle(
        set,
        index: up.puzzle.index,
        fen: up.puzzle.fen,
        stars: stars,
      ),
    );
    _up = up.copyWith(stars: stars, saveProblem: refusal);
    notifyListeners();
  }

  /// Begins [run] with the one under way, if any, kept for after it.
  Future<void> _beginOver(PuzzleRun run) {
    if (_run case final under?) {
      _setDown();
      _aside.add((run: under, left: _left));
    }
    return _begin(run);
  }

  Future<void> _begin(PuzzleRun run) async {
    _finished = null;
    _left = null;
    _run = run;
    notifyListeners();
    await _bringUp(run.queue.first);
  }

  /// Puts the puzzle at [fen] on the board: another game of the set when
  /// the set is open, through the window's door when it is not. The session
  /// says when it got there, and [_documentChanged] takes it from there.
  Future<void> _bringUp(Fen fen) async {
    if (_disposed || _suspended) return;
    _parked = false;
    final puzzle = _set.puzzles.where((p) => p.fen == fen).firstOrNull;
    if (puzzle == null) return;
    if (_set.isOpen && _session.game != null) {
      if (_session.game == puzzle.index) return _putUp(puzzle);
      return _session.showGame(puzzle.index);
    }
    await _open(_set.ref, puzzle.index);
  }

  /// The session changed. A game of the set arriving while a run is going
  /// is the puzzle; any other document, or a game of the set that is no
  /// puzzle, takes it away. So does another puzzle taking the place of the
  /// one up, as when that one is deleted: what is written is for the board.
  void _documentChanged() {
    final showing = (source: _session.source, game: _session.game);
    final puzzle = _puzzleShown(showing.game);
    final up = _up;
    final same = up != null && puzzle != null && _same(up.puzzle, puzzle);
    // A file read again shows its game whole: the answer goes back.
    if (same && !up.finished && _session.shownTo == null) {
      _session.showOnlyTo(up.frontier);
      _session.cursor.goTo(up.frontier);
    }
    if (showing == _showing && (up == null || same)) {
      return;
    }
    final sameSource = showing.source == _showing.source;
    _showing = showing;
    if (puzzle != null && _run != null && !_parked) {
      // The same puzzle at another index, as when an earlier one is
      // deleted: it keeps its progress, answer and engine.
      if (up != null && sameSource && same) {
        // A reply or an advance waiting on it stays due.
        final moved = up.copyWith(puzzle: puzzle);
        if (identical(_replyDue, up)) _replyDue = moved;
        if (identical(_advanceDue, up)) _advanceDue = moved;
        _up = moved;
        notifyListeners();
        return;
      }
      return _putUp(puzzle);
    }
    if (_up == null) return;
    // A mode switch can replace the document before putDown runs.
    _setDown();
    notifyListeners();
  }

  /// Whether [a] and [b] ask the same thing: another puzzle can be set at
  /// the same position, and the answer tells them apart.
  static bool _same(Puzzle a, Puzzle b) =>
      a.fen == b.fen && listEquals(a.answer, b.answer);

  /// The puzzle the session has at [game] of the set, or null.
  Puzzle? _puzzleShown(int? game) {
    final lines = _set.isOpen ? _session.chapter?.lines : null;
    if (game == null || lines == null || game >= lines.length) return null;
    return puzzleOf(lines[game], game);
  }

  void _putUp(Puzzle puzzle) {
    _cancelTimers();
    final left = switch (_left) {
      final left? when _same(left.up.puzzle, puzzle) => left,
      _ => null,
    };
    _left = null;
    _finished = null;
    final up = left == null
        ? PuzzleUp.start(
            puzzle,
            at: _now(),
            decided: _run?.outcomes[puzzle.fen],
          )
        : left.up.copyWith(
            puzzle: puzzle,
            // The time it was put down for is none of the solver's.
            startedAt: left.up.startedAt.add(_now().difference(left.at)),
          );
    _up = up;
    _run = _run?.shown(puzzle.fen);
    _session.showOnlyTo(up.finished ? null : up.frontier);
    if (left != null) _putBack(up, left);
    // The engine would read the answer out; the user turns it back on.
    if (!up.finished && _analysis.enabled) unawaited(_analysis.disable());
    notifyListeners();
  }

  /// The board, the reply still owed and the other answer accepted, as
  /// they were when [up] was put down. A solve seen before does not bring
  /// the next puzzle up: the user came back to this one.
  void _putBack(PuzzleUp up, _Left left) {
    _session.cursor.goTo(left.cursor);
    if (up.waiting) {
      _replyDue = up;
      _armReply();
    }
    if (left.alternative case final move?) {
      _alternativeMove = move;
      if (left.cursor == up.frontier) _showAlternative(move);
    }
  }

  /// Writes the first attempt at [up]'s puzzle into its game, and counts it
  /// in the run. A puzzle already decided, or whose answer was shown first,
  /// has had its attempt: nothing more is written.
  void _record(PuzzleUp up, Outcome outcome) {
    final run = _run;
    if (run == null || !run.counts(up.puzzle.fen)) return;
    final took = _now().difference(up.startedAt).inMilliseconds / 1000;
    _run = run.decided(up.puzzle.fen, outcome, took);
    final refusal = _session.apply(
      (set) => recordAttempt(
        set,
        index: up.puzzle.index,
        fen: up.puzzle.fen,
        solved: outcome == Outcome.solved,
        seconds: took,
        now: _now(),
      ),
    );
    _up = (_up ?? up).copyWith(decided: outcome, saveProblem: refusal);
  }

  void _armReply() {
    final target = _replyDue;
    if (_disposed || _suspended || target == null) return;
    if (!identical(_up, target)) {
      _replyDue = null;
      return;
    }
    _replyTimer = Timer(replyDelay, () {
      _replyTimer = null;
      // Read when it fires: the puzzle can have moved to another index.
      final due = _replyDue;
      _replyDue = null;
      if (!_disposed && !_suspended && due != null && identical(_up, due)) {
        _reply();
      }
    });
  }

  void _armAdvance() {
    final target = _advanceDue;
    if (_disposed || _suspended || target == null) return;
    if (!autoAdvance || !identical(_up, target)) {
      _advanceDue = null;
      return;
    }
    _advanceTimer = Timer(advanceDelay, () {
      _advanceTimer = null;
      final due = _advanceDue;
      _advanceDue = null;
      if (!_disposed &&
          !_suspended &&
          autoAdvance &&
          due != null &&
          identical(_up, due)) {
        unawaited(next());
      }
    });
  }

  void _cancelTimers({bool keepAccepted = false}) {
    if (!keepAccepted || _alternative != null) _cancelAlternative();
    _stopTimers();
    _replyDue = null;
    _advanceDue = null;
  }

  void _stopTimers() {
    _replyTimer?.cancel();
    _replyTimer = null;
    _advanceTimer?.cancel();
    _advanceTimer = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimers();
    _session.removeListener(_documentChanged);
    _session.anyChange.removeListener(_positionChanged);
    _analysis.removeListener(_analysisChanged);
    board.dispose();
    super.dispose();
  }
}

/// A puzzle put down: how far it was, the move the board was on, the other
/// answer that had been accepted, and when.
typedef _Left = ({
  PuzzleUp up,
  NodePath cursor,
  PvMove? alternative,
  DateTime at,
});
