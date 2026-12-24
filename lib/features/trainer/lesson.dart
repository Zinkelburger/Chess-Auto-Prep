import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../chess/pgn/board_shapes.dart';
import '../../chess/pgn/game_tree.dart' show MoveNode;
import '../../chess/training/drill.dart';
import '../../chess/training/schedule.dart';
import '../../chess/training/sitting.dart';
import '../../chess/training/sitting_moves.dart';
import '../../chess/training/training_line.dart';
import '../../chess/training/training_options.dart';
import '../../storage/training_progress.dart';
import '../../workspace/board/board_badge.dart';
import '../../workspace/board/board_claim.dart';
import 'progress.dart';
import 'recap.dart';

/// What a sitting was started for: the lines never trained, the lines due,
/// or one line the user picked.
enum SittingKind { learn, review, line }

/// How long each timed moment of a drill stays on the board, unless the user
/// goes on before that. The reply to a right answer comes after
/// [TrainingOptions.replyMillis]; what there is to read stays longer.
const missedDelay = Duration(milliseconds: 700);
const elsewhereDelay = Duration(milliseconds: 700);
const theirMoveDelay = Duration(milliseconds: 600);
const replayDelay = Duration(milliseconds: 500);

/// How long a piece takes to its square in a lesson: long enough to follow.
const lessonSlide = Duration(milliseconds: 200);

/// How long a move that plays itself is seen: as long as the board takes to
/// slide the piece.
const passingDelay = Duration(milliseconds: 120);

/// How long a graded line stays on the board, whole, before the next one:
/// longer when it says what was missed.
const finishedPause = Duration(milliseconds: 1000);
const missedPause = Duration(milliseconds: 2000);

/// Where a sitting is.
sealed class LessonState {
  const LessonState();
}

/// A line is being drilled; [Lesson.drill] says what it waits for.
final class Drilling extends LessonState {
  const Drilling();
}

/// A reviewed line is done and waits for the user's rating. [clean] is
/// whether it went without a mistake; [graded] is what its mistakes earn,
/// which Space accepts.
final class AwaitingRating extends LessonState {
  const AwaitingRating({required this.clean});

  final bool clean;

  Rating get graded => gradeOf(clean: clean);
}

final class SavingLine extends LessonState {
  const SavingLine();
}

/// The rating could not be written; [retry] tries the same one again.
final class LineNotSaved extends LessonState {
  const LineNotSaved(this.failure, this.rating, {required this.clean});

  final ProgressWrite failure;
  final Rating rating;
  final bool clean;
}

/// Every line of the sitting is done.
final class SittingOver extends LessonState {
  const SittingOver();
}

/// One sitting: the lines it was started with, drilled one after another,
/// each rated and written before the next begins.
///
/// The set is fixed when the sitting starts, so finishing a line cannot pull
/// new ones in behind it; what a line of it asks is what its file gives
/// ([follow]). A line rated Again is due now, so it goes to the back of the
/// sitting and comes round once more. Every line is graded from its mistakes —
/// Good when the quiz went clean, Again when not — unless the user rates
/// reviews themselves ([TrainingOptions.rateReviews]); a line never trained is
/// walked through before its quiz.
///
/// A graded line is graded as soon as nothing more will be asked of it. What
/// still plays itself, a correction of the last move, and the finished line
/// standing on the board are only shown: skipping them, going on, pausing or
/// leaving loses nothing.
///
/// A move already answered right in this sitting plays itself in the lines
/// that share it ([SittingMoves]); a sitting of one picked line asks all of
/// it. A move another line of the repertoire plays is never a mistake: it is
/// taken back, counts for nothing, and this line's is asked for again.
/// [lines] is never empty: the trainer starts no sitting with nothing in it.
class Lesson extends ChangeNotifier {
  Lesson({
    required SittingKind kind,
    required List<TrainingLine> lines,
    required TrainingProgress progress,
    List<TrainingLine>? scope,
    TrainingOptions options = TrainingOptions.defaults,
  }) : this._over(
         kind,
         lines,
         progress,
         options,
         SittingMoves(
           scope: scope ?? lines,
           learned: (scope ?? lines).where((l) => _isKnown(progress, l)),
         ),
         _keyed(scope ?? lines),
       );

  Lesson._over(
    SittingKind kind,
    List<TrainingLine> lines,
    TrainingProgress progress,
    TrainingOptions options,
    SittingMoves moves,
    Map<LineKey, TrainingLine> scope,
  ) : this._(
        kind,
        lines.sublist(1),
        progress,
        options,
        moves,
        scope,
        _begun(lines.first, kind, progress, options, moves),
      );

  Lesson._(
    this.kind,
    this._left,
    this._progress,
    this.options,
    this._moves,
    this._scope,
    ({bool learning, Drill drill}) first,
  ) : _learning = first.learning,
      _drill = first.drill {
    _arm();
  }

  final SittingKind kind;
  final TrainingOptions options;
  final TrainingProgress _progress;
  final List<TrainingLine> _left;

  /// What the sitting has covered, and what the repertoire around it plays.
  final SittingMoves _moves;

  /// The lines of the repertoire as its files give them now.
  Map<LineKey, TrainingLine> _scope;
  Drill _drill;

  /// Whether the line on the board began as one never trained, and so is
  /// walked through first and rated for the user.
  bool _learning;

  /// What the sitting has come to so far.
  final recap = SittingRecap();
  LessonState _state = const Drilling();

  /// How long the piece last moved takes to its square. Nothing slides when
  /// another line comes up or this one jumps to another place in it.
  Duration _slide = Duration.zero;

  /// The missed move the recap has on the board.
  MissedMove? _looking;
  MissedMove? get looking => _looking;

  /// An answer the log did not take, until the next one it does.
  ProgressWrite? _unlogged;

  /// The last exclusion that did not save, until the next one that does.
  ProgressWrite? _notExcluded;
  Timer? _timer;

  /// The grade the line on the board has been given, before anything of it
  /// is written: started again, it can only fall.
  Rating? _given;

  /// Whether that grade is on its way to the files, and which line of the
  /// sitting it is for: a write that ends after another line came up says
  /// nothing about that one.
  bool _writing = false;
  int _round = 0;
  bool _disposed = false;
  bool _suspended = false, _advanceOnResume = false;
  bool get suspended => _suspended;

  void suspend() {
    if (_disposed || _suspended) return;
    _suspended = true;
    _timer?.cancel();
    notifyListeners();
  }

  void resume() {
    if (_disposed || !_suspended) return;
    _suspended = false;
    if (_advanceOnResume) {
      _advanceOnResume = false;
      _nextLine();
    } else if (_state is Drilling && _isGraded && !_drill.takesMoves) {
      _goOn();
    } else {
      _arm();
    }
    notifyListeners();
  }

  /// Takes in [scope], the lines as their files give them now. A line that
  /// asks the same goes on where it was, under what is noted in it now; one
  /// whose moves changed starts again, keeping only the misses in the moves it
  /// still has; one that is gone is not asked. What was answered in other
  /// lines stays answered, and no move of [scope] is a mistake.
  void follow(Iterable<TrainingLine> scope) {
    if (_disposed || _state is SittingOver) return;
    final now = _keyed(scope);
    _scope = now;
    _moves.follow(
      scope: scope,
      learned: scope.where((l) => _isKnown(_progress, l)),
      now: (line) => now[line.key],
    );
    final left = [for (final line in _left) ?now[line.key]];
    _left
      ..clear()
      ..addAll(left.where((line) => line.yourMoves > 0));
    _followLine(now[line.key]);
    notifyListeners();
  }

  void _followLine(TrainingLine? now) {
    final was = line;
    if (now != null && now.asksAs(was)) {
      _drill = _drill.over(now);
      return;
    }
    // Answered to the end before it changed: its grade stands, and the line
    // it was given for stays up until the user goes on.
    if (_state is SavingLine || _state is LineNotSaved || _isGraded) return;
    if (now == null || now.yourMoves == 0) return _nextLine();
    final kept = now.sharedWith(was);
    _begin(
      now,
      missedBefore: {
        for (final ply in {..._drill.missedBefore, ..._drill.missed})
          if (ply < kept && now.isYours(ply)) ply,
      },
    );
  }

  /// The files of the lines went where [after] says: the same lines, under
  /// the paths they have now.
  void relocated(String Function(String path) after) {
    if (_disposed) return;
    TrainingLine there(TrainingLine line) => line.under(after(line.key.source));
    final scope = [for (final line in _scope.values) there(line)];
    _moves.follow(
      scope: scope,
      learned: scope.where((l) => _isKnown(_progress, l)),
      now: there,
    );
    _scope = _keyed(scope);
    recap.relocated((key) => (source: after(key.source), id: key.id));
    _left.setAll(0, [for (final line in _left) there(line)]);
    _drill = _drill.over(there(line));
    notifyListeners();
  }

  static Map<LineKey, TrainingLine> _keyed(Iterable<TrainingLine> lines) {
    final keyed = <LineKey, TrainingLine>{};
    for (final line in lines) {
      keyed.putIfAbsent(line.key, () => line);
    }
    return keyed;
  }

  TrainingLine get line => _drill.line;
  Drill get drill => _drill;
  LessonState get state => _state;

  /// The lines of the sitting after this one.
  int get left => _left.length;

  bool get learning => _learning;

  /// The line's row as it stands, for what each rating would schedule.
  Review get review => _progress.reviewOf(line);
  DateTime get now => _progress.now;

  ProgressWrite? get unlogged => _unlogged;

  /// Why the last line excluded from the lesson is still in training.
  ProgressWrite? get notExcluded => _notExcluded;

  /// When the line just graded comes back, once its grade is saved.
  DateTime? get comesBack =>
      _isGraded && _given != null && !_writing ? review.due : null;

  /// The board while the sitting holds it: the drill's position, from the
  /// line's side, taking a move only while one is waited for, with the verdict
  /// on the move just played and the help given with the next. Once the
  /// sitting is over, the end of its last line, or the missed move looked at.
  BoardClaim get claim {
    if (_looking case final missed? when _state is SittingOver) {
      return _claimOn(missed);
    }
    final stage = _drill.stage;
    return BoardClaim(
      fen: _drill.fen,
      orientation: line.side,
      lastMove: _drill.lastMove,
      onMove: !_suspended && _state is Drilling && _drill.takesMoves
          ? play
          : null,
      slide: _slide,
      badge: switch (stage) {
        Missed(:final tried) => _badge(tried, BadgeMark.wrong),
        Answered() when line.isYours(_drill.ply) => _badge(
          _drill.move,
          BadgeMark.right,
        ),
        _ => null,
      },
      shapes: switch (stage) {
        Correcting() => _arrow(_drill.move),
        Asking(hinted: true) => [
          if (squaresOf(_drill.move) case (:final from, to: _))
            BoardShape.circle(from, ShapeColour.green),
        ],
        _ => const [],
      },
    );
  }

  static BoardClaim _claimOn(MissedMove missed) {
    final (:line, :ply, played: _) = missed;
    return BoardClaim(
      fen: line.fenBefore(ply),
      orientation: line.side,
      lastMove: ply == 0 ? null : line.moves[ply - 1].uci,
      onMove: null,
      slide: Duration.zero,
      shapes: _arrow(line.moves[ply]),
    );
  }

  static BoardBadge? _badge(MoveNode move, BadgeMark mark) =>
      switch (squaresOf(move)) {
        (from: _, :final to) => BoardBadge(to, mark),
        null => null,
      };

  static List<BoardShape> _arrow(MoveNode move) => [
    if (squaresOf(move) case (:final from, :final to))
      BoardShape(from, to, ShapeColour.green),
  ];

  /// Puts [missed] on the board once the sitting is over; null when the board
  /// has gone back to the document.
  void look(MissedMove? missed) {
    if (_disposed || _state is! SittingOver) return;
    _looking = missed;
    notifyListeners();
  }

  /// The user's move on the board.
  void play(String uci) {
    if (_disposed || _suspended) return;
    if (_state is! Drilling) return;
    if (_drill.playedElsewhere(uci, _moves.plays) case final drill?) {
      return _changed(drill);
    }
    final answered = _drill.answer(uci);
    if (answered == null) return;
    final (drill, answer) = answered;
    if (answer == null) return _changed(drill);
    _moves.answered(line, answer);
    // The quiz is what counts: a replayed miss is not a second one.
    if (drill.stage case Missed(:final tried) when drill.pass == Pass.quiz) {
      recap.missed(line, answer.ply, tried);
    }
    _changed(drill);
    unawaited(_log(line, answer));
  }

  /// Help with the move asked for: the piece to move, then the move. In a quiz
  /// the line counts as missed, for the move was not remembered.
  void hint() {
    if (_disposed || _suspended || _state is! Drilling) return;
    final hinted = _drill.hint();
    if (hinted == null) return;
    if (_drill.pass == Pass.quiz) {
      _moves.missed(line, _drill.shown);
      recap.missed(line, _drill.shown, null);
    }
    _changed(hinted);
  }

  /// Goes on from what is being shown, whether or not it would go on by
  /// itself: to the next move, or from a finished line to the next line.
  void next() {
    if (_disposed || _suspended || _state is! Drilling) return;
    if (_drill.stage is Asking) return;
    if (_drill.stage is! Finished) return _changed(_drill.next());
    _goOn();
    notifyListeners();
  }

  /// Space: goes on as [next] does, or takes the grade the line's
  /// mistakes earned when a rating is asked for.
  void proceed() {
    if (_disposed || _suspended) return;
    if (_state case AwaitingRating(:final graded)) return rate(graded);
    next();
  }

  /// The user's rating of the line just reviewed.
  void rate(Rating rating) {
    if (_disposed || _suspended) return;
    if (_state case AwaitingRating(:final clean)) {
      unawaited(_save(rating, clean: clean));
    }
  }

  /// The rating that could not be written, again.
  void retry() {
    if (_disposed || _suspended) return;
    if (_state case LineNotSaved(:final rating, :final clean)) {
      unawaited(_save(rating, clean: clean, again: true));
    }
  }

  /// Drops the line from the sitting, unrated and unwritten. One already
  /// graded only gives way to the next.
  void skip() {
    if (_disposed || _suspended) return;
    if (_state is SavingLine || _state is SittingOver) return;
    _state is Drilling && _isGraded ? _goOn() : _nextLine();
    notifyListeners();
  }

  /// Takes the line out of training — it keeps its history and stays out
  /// of every queue until included again — and goes on without it, unrated.
  /// The sitting goes on at once; a write that fails is said on the lesson.
  Future<void> exclude() async {
    if (_disposed || _suspended) return;
    if (_state is SavingLine || _state is SittingOver) return;
    final line = this.line;
    _left.removeWhere((later) => later.key == line.key);
    _nextLine();
    notifyListeners();
    final result = await _progress.setExcluded(line, excluded: true);
    if (_disposed) return;
    final failed = result is ProgressWritten ? null : result;
    if (failed == _notExcluded) return;
    _notExcluded = failed;
    notifyListeners();
  }

  /// The line again from its start, as it began: walkthrough and all if it is
  /// still new, with what was just missed shown again. What was missed stays
  /// missed: a clean run right after it does not make the line known.
  void restart() {
    if (_disposed || _suspended) return;
    if (_state is SavingLine || _state is SittingOver) return;
    _state = const Drilling();
    _changed(
      Drill.start(
        line,
        learn: _learning,
        plan: _drill.plan.teachingAlso(_drill.missed),
        replayMistakes: options.replayMistakes,
        missedBefore: {..._drill.missedBefore, ..._drill.missed},
      ),
    );
  }

  /// From the graded line on the board to the next, once its grade is saved.
  void _goOn() {
    _timer?.cancel();
    _writing ? _state = const SavingLine() : _nextLine();
  }

  void _nextLine() {
    _timer?.cancel();
    _round++;
    _given = null;
    _writing = false;
    // One paused from the outline since the sitting started is not asked.
    _left.removeWhere((line) => _progress.status(line) == LineStatus.excluded);
    if (_left.isEmpty) {
      _state = const SittingOver();
      return;
    }
    _begin(_left.removeAt(0));
  }

  void _begin(TrainingLine line, {Set<int> missedBefore = const {}}) {
    final next = _begun(line, kind, _progress, options, _moves, missedBefore);
    _learning = next.learning;
    _drill = next.drill;
    _slide = Duration.zero;
    _state = const Drilling();
    _arm();
  }

  /// The drill of [line] as it comes up, and whether it is still new.
  static ({bool learning, Drill drill}) _begun(
    TrainingLine line,
    SittingKind kind,
    TrainingProgress progress,
    TrainingOptions options,
    SittingMoves moves, [
    Set<int> missedBefore = const {},
  ]) {
    final learning = progress.status(line) == LineStatus.untrained;
    return (
      learning: learning,
      drill: Drill.start(
        line,
        learn: learning,
        plan: kind == SittingKind.line ? DrillPlan.whole : moves.planFor(line),
        replayMistakes: options.replayMistakes,
        missedBefore: missedBefore,
      ),
    );
  }

  void _changed(Drill drill) {
    _slide = _slideTo(drill);
    _drill = drill;
    if (options.rateReviews) {
      if (drill.stage case Finished(:final clean)) {
        _state = AwaitingRating(clean: clean);
      }
    } else if (drill.settled case final clean?) {
      _grade(clean: clean);
    }
    _arm();
    notifyListeners();
  }

  Duration _slideTo(Drill drill) {
    if (drill.stage is Passing) return passingDelay;
    final jump = (drill.shown - _drill.shown).abs() > 2;
    return jump || drill.pass != _drill.pass ? Duration.zero : lessonSlide;
  }

  /// Whether the line on the board has been graded and is only being shown.
  bool get _isGraded => !options.rateReviews && _drill.settled != null;

  /// Grades the line from its mistakes, now that nothing more is asked of it.
  /// A line started again after that is not graded twice unless it went worse.
  void _grade({required bool clean}) {
    final rating = gradeOf(clean: clean);
    if (_given case final given? when given.index <= rating.index) return;
    _given = rating;
    unawaited(_save(rating, clean: clean));
  }

  void _arm() {
    _timer?.cancel();
    if (_disposed || _suspended || _state is! Drilling) return;
    final wait = switch (_drill.stage) {
      Finished(:final clean) => clean ? finishedPause : missedPause,
      Missed() => missedDelay,
      Elsewhere() => elsewhereDelay,
      Passing() => passingDelay,
      Corrected() || Answered() when _drill.pass == Pass.replay => replayDelay,
      Answered() when !line.isYours(_drill.ply) => theirMoveDelay,
      Corrected() || Answered() => Duration(milliseconds: options.replyMillis),
      Asking() || Showing() || Correcting() => null,
    };
    if (wait == null) return;
    _timer = Timer(wait, () {
      if (_disposed || _suspended) return;
      if (_drill.stage is! Finished) return _changed(_drill.tick());
      _goOn();
      notifyListeners();
    });
  }

  Future<void> _log(TrainingLine line, DrillAnswer answer) async {
    final result = await _progress.answered(line, answer);
    if (_disposed) return;
    final unlogged = result is ProgressWritten ? null : result;
    if (unlogged == _unlogged) return;
    _unlogged = unlogged;
    notifyListeners();
  }

  /// Writes the line's rating; [again] writes the rows the last try worked
  /// out, which may be partly on disk already. A grade goes out while the end
  /// of its line is still on the board; a rating the user gave, or tries
  /// again, is waited for.
  Future<void> _save(
    Rating rating, {
    required bool clean,
    bool again = false,
  }) async {
    final round = _round;
    final drill = _drill;
    _writing = true;
    if (_state is! Drilling) {
      _state = const SavingLine();
      notifyListeners();
    }
    final result = again
        ? await _progress.retry(line)
        : await _progress.finished(line, rating, clean: clean);
    if (_disposed) return;
    final here = round == _round;
    if (result is ProgressWritten) {
      final asksAsIs = here && line.asksAs(drill.line);
      _kept(asksAsIs ? drill.over(line) : drill, rating, clean: clean);
      if (here) _writing = false;
      if (here && _state is SavingLine) {
        _suspended ? _advanceOnResume = true : _nextLine();
      }
    } else if (here) {
      _writing = false;
      _given = null;
      // The whole line, for as long as it takes to try again.
      _drill = _drill.played;
      _timer?.cancel();
      _state = LineNotSaved(result, rating, clean: clean);
    }
    notifyListeners();
  }

  /// The line of [drill] is rated: it counts, and after Again it is due now,
  /// so it comes round once more.
  void _kept(Drill drill, Rating rating, {required bool clean}) {
    final key = drill.line.key;
    recap.done(key, clean: clean);
    _moves.rated(drill, rating);
    if (rating != Rating.again || kind == SittingKind.line) return;
    final now = _scope[key];
    if (now == null || _left.any((later) => later.key == key)) return;
    _left.add(now);
  }

  /// Whether [line] was learned and not forgotten at its last review.
  static bool _isKnown(TrainingProgress progress, TrainingLine line) {
    final review = progress.reviewOf(line);
    return !line.modelGame &&
        !review.untrained &&
        review.lastRating != Rating.again.name;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
