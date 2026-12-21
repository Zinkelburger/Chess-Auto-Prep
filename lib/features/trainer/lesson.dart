import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../chess/training/drill.dart';
import '../../chess/training/schedule.dart';
import '../../chess/training/sitting.dart';
import '../../chess/training/sitting_moves.dart';
import '../../chess/training/training_line.dart';
import '../../chess/training/training_options.dart';
import '../../storage/training_progress.dart';
import '../../workspace/board/board_claim.dart';
import 'progress.dart';

/// What a sitting was started for: the lines never trained, the lines due,
/// or one line the user picked.
enum SittingKind { learn, review, line }

/// How long each timed moment of a drill stays on the board.
const correctionDelay = Duration(milliseconds: 1200);
const rewindDelay = Duration(milliseconds: 800);
const replayDelay = Duration(milliseconds: 500);

/// How long a move that plays itself is seen: as long as the board takes to
/// slide the piece.
const passingDelay = Duration(milliseconds: 120);

/// How long a graded line stays on the board, whole, before the next one.
const finishedPause = Duration(milliseconds: 1000);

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
/// new ones in behind it. A line rated Again is due now, so it goes to the
/// back of the sitting and comes round once more. Every line is graded from
/// its mistakes — Good when the quiz went clean, Again when not — unless
/// the user rates reviews themselves ([TrainingOptions.rateReviews]); a line
/// never trained is walked through before its quiz.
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
       );

  Lesson._over(
    SittingKind kind,
    List<TrainingLine> lines,
    TrainingProgress progress,
    TrainingOptions options,
    SittingMoves moves,
  ) : this._(
        kind,
        lines.sublist(1),
        progress,
        options,
        moves,
        _begun(lines.first, kind, progress, options, moves),
      );

  Lesson._(
    this.kind,
    this._left,
    this._progress,
    this.options,
    this._moves,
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
  Drill _drill;

  /// Whether the line on the board began as one never trained, and so is
  /// walked through first and rated for the user.
  bool _learning;

  /// The lines rated in this sitting, each once however often it came round.
  final Set<LineKey> _rated = {};
  LessonState _state = const Drilling();
  ({int lines, int right, int wrong}) _tally = (lines: 0, right: 0, wrong: 0);

  /// An answer the log did not take, until the next one it does.
  ProgressWrite? _unlogged;

  /// The last exclusion that did not save, until the next one that does.
  ProgressWrite? _notExcluded;
  Timer? _timer;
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
    } else {
      _arm();
    }
    notifyListeners();
  }

  TrainingLine get line => _drill.line;
  Drill get drill => _drill;
  LessonState get state => _state;

  /// The lines of the sitting after this one.
  int get left => _left.length;

  /// Lines finished, and the answers given in the quiz and the replays.
  ({int lines, int right, int wrong}) get tally => _tally;

  bool get learning => _learning;

  /// The line's row as it stands, for what each rating would schedule.
  Review get review => _progress.reviewOf(line);
  DateTime get now => _progress.now;

  ProgressWrite? get unlogged => _unlogged;

  /// Why the last line excluded from the lesson is still in training.
  ProgressWrite? get notExcluded => _notExcluded;

  /// The board while the sitting holds it: the drill's position, from the
  /// line's side, taking a move only while one is asked for.
  BoardClaim get claim => BoardClaim(
    fen: _drill.fen,
    orientation: line.side,
    lastMove: _drill.lastMove,
    onMove: !_suspended && _state is Drilling && _drill.stage is Asking
        ? play
        : null,
  );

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
    _moves.answered(line, answer);
    // The quiz is what counts: a replayed miss is not a second one.
    if (_drill.pass == Pass.quiz) {
      _tally = answer.correct
          ? (lines: _tally.lines, right: _tally.right + 1, wrong: _tally.wrong)
          : (lines: _tally.lines, right: _tally.right, wrong: _tally.wrong + 1);
    }
    _changed(drill);
    unawaited(_log(line, answer));
  }

  /// Goes on from a move being shown, or past moves playing themselves.
  void next() {
    if (_disposed || _suspended) return;
    if (_state is Drilling &&
        (_drill.stage is Showing || _drill.stage is Passing)) {
      _changed(_drill.next());
    }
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

  /// Drops the line from the sitting, unrated and unwritten.
  void skip() {
    if (_disposed || _suspended) return;
    if (_state is SavingLine || _state is SittingOver) return;
    _nextLine();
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
  /// still new, with what was just missed shown again.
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
      ),
    );
  }

  void _nextLine() {
    _timer?.cancel();
    // One paused from the outline since the sitting started is not asked.
    _left.removeWhere((line) => _progress.status(line) == LineStatus.excluded);
    if (_left.isEmpty) {
      _state = const SittingOver();
      return;
    }
    final next = _begun(_left.removeAt(0), kind, _progress, options, _moves);
    _learning = next.learning;
    _drill = next.drill;
    _state = const Drilling();
    _arm();
  }

  /// The drill of [line] as it comes up, and whether it is still new.
  static ({bool learning, Drill drill}) _begun(
    TrainingLine line,
    SittingKind kind,
    TrainingProgress progress,
    TrainingOptions options,
    SittingMoves moves,
  ) {
    final learning = progress.status(line) == LineStatus.untrained;
    return (
      learning: learning,
      drill: Drill.start(
        line,
        learn: learning,
        plan: kind == SittingKind.line ? DrillPlan.whole : moves.planFor(line),
        replayMistakes: options.replayMistakes,
      ),
    );
  }

  void _changed(Drill drill) {
    _drill = drill;
    if (drill.stage case Finished(:final clean) when !_graded) {
      _state = AwaitingRating(clean: clean);
    }
    _arm();
    notifyListeners();
  }

  void _arm() {
    _timer?.cancel();
    if (_disposed || _suspended) return;
    final wait = switch (_drill.stage) {
      Finished() => _graded && _state is Drilling ? finishedPause : null,
      Missed() || Elsewhere() => correctionDelay,
      Passing() => passingDelay,
      Corrected() when _drill.pass == Pass.walkthrough => rewindDelay,
      Answered() when _drill.pass == Pass.replay => replayDelay,
      Corrected() || Answered() => Duration(milliseconds: options.replyMillis),
      _ => null,
    };
    if (wait == null) return;
    _timer = Timer(wait, () {
      if (_disposed || _suspended) return;
      if (_drill.stage case Finished(:final clean)) {
        unawaited(_save(gradeOf(clean: clean), clean: clean));
      } else {
        _changed(_drill.tick());
      }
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
  /// out, which may be partly on disk already.
  Future<void> _save(
    Rating rating, {
    required bool clean,
    bool again = false,
  }) async {
    final line = this.line;
    _state = const SavingLine();
    notifyListeners();
    final result = again
        ? await _progress.retry(line)
        : await _progress.finished(line, rating, clean: clean);
    if (_disposed) return;
    if (result is! ProgressWritten) {
      _state = LineNotSaved(result, rating, clean: clean);
      notifyListeners();
      return;
    }
    _rated.add(line.key);
    _moves.rated(_drill, rating);
    _tally = (lines: _rated.length, right: _tally.right, wrong: _tally.wrong);
    if (rating == Rating.again &&
        (kind == SittingKind.learn || kind == SittingKind.review)) {
      _left.add(line);
    }
    if (_suspended) {
      _advanceOnResume = true;
    } else {
      _nextLine();
    }
    notifyListeners();
  }

  /// Whether the line on the board is graded from its mistakes rather than
  /// rated by the user.
  bool get _graded => !options.rateReviews;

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
