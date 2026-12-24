import '../../chess/pgn/move_label.dart';
import '../../chess/training/drill.dart';
import '../../chess/training/line_order.dart';
import '../../chess/training/schedule.dart';
import '../../chess/training/sitting.dart';
import '../../storage/training_progress.dart';
import 'lesson.dart';
import 'trainer_state.dart';

/// The trainer's typed states in the words the tab shows.

String progressProblem(Object failure, {required String doing}) =>
    switch (failure) {
      ProgressConflict() =>
        'Training progress changed in another session. Reload before saving.',
      ProgressUnreadable(:final file, :final line) =>
        'Could not $doing: line $line of $file is not a row the trainer can '
            'read, so it was left as it is.',
      ProgressFailed(:final detail) => 'Could not $doing: $detail',
      _ => 'Could not $doing.',
    };

String emptyReason(NothingToTrain why) => switch (why) {
  NothingToTrain.noChapter => 'Open a chapter from the list to train it.',
  NothingToTrain.studyChapter =>
    'Choose training sides to practice this study.',
  NothingToTrain.emptyBook => 'This opening book has no chapters yet.',
};

/// The move a lesson is about, numbered as a book prints it: `5.Nf3`.
String numbered(Drill drill) => numberedMoves([drill.line.moves[drill.ply]]);

/// Whether the line's name may be read: a line is often named after its
/// moves, so one asked from memory is named only once it is finished.
bool lineNamed(Lesson lesson) =>
    lesson.learning ||
    lesson.state is! Drilling ||
    lesson.drill.stage is Finished;

/// What heads the lesson, on the card and while it is paused: the line, or
/// its chapter until the line may be named.
String lessonTitle(Lesson lesson) =>
    lineNamed(lesson) ? lesson.line.name : lesson.line.chapter;

/// The one line that says what the lesson wants now.
String prompt(Lesson lesson) {
  final drill = lesson.drill;
  return switch (drill.stage) {
    Showing() => 'Remember ${numbered(drill)}',
    Elsewhere() || Asking(elsewhere: _?) => 'Find another move',
    Passing() => 'Moves you already know',
    Missed() || Corrected() => 'Play ${numbered(drill)}',
    Asking() when drill.pass == Pass.replay =>
      'Replay — ${drill.replaying.length} left',
    Asking() => 'Your move',
    Answered() => drill.line.isYours(drill.ply) ? 'Correct' : 'Their move',
    Finished(:final clean) =>
      clean ? 'Line complete!' : 'Line complete — with mistakes.',
  };
}

/// Why the last move tried is asked for again, when another line of the
/// repertoire plays it: `3.Bc4 is also in your repertoire. This line plays
/// another move.` It does not say which.
String? elsewhere(Drill drill) => switch (drill.stage) {
  Elsewhere(:final move) || Asking(elsewhere: final move?) =>
    '${numberedMoves([move])} is also in your repertoire. This line plays '
        'another move.',
  _ => null,
};

String orderName(LineOrder order) => switch (order) {
  LineOrder.training => 'Training order',
  LineOrder.course => 'Course order',
  LineOrder.likely => 'Most likely first',
};

/// Why a sitting ended.
String sittingOver(SittingKind kind) => switch (kind) {
  SittingKind.learn => "That is this sitting's new lines — nicely done.",
  SittingKind.review => 'Review session done.',
  SittingKind.line => 'Line done.',
};

String statusWord(LineStatus status, Review? review, DateTime now) =>
    switch (status) {
      LineStatus.untrained => 'Untrained',
      LineStatus.due => 'Due now',
      LineStatus.learned => 'Learned · in ${_days(review, now)}',
      LineStatus.excluded => 'Excluded',
      LineStatus.game => 'Game',
    };

String _days(Review? review, DateTime now) {
  final due = review?.due;
  if (due == null) return 'a while';
  return spanWords(calendarDays(now, due).toDouble());
}

/// A number of days as a button has room for: `now`, `1d`, `3w`, `4mo`.
String spanWords(double days) {
  if (days < 1 / 24) return 'now';
  if (days < 1) return '${(days * 24).round()}h';
  if (days < 14) return '${days.round()}d';
  if (days < 60) return '${(days / 7).round()}w';
  return '${(days / 30).round()}mo';
}

/// A rating button's label: the rating and what it schedules at [now].
String ratingLabel(Rating rating, Review review, {required DateTime now}) {
  final name = '${rating.name[0].toUpperCase()}${rating.name.substring(1)}';
  return '$name · ${spanWords(intervalFor(review, rating, now: now))}';
}
