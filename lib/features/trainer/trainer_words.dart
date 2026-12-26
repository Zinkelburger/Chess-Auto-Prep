import '../../chess/pgn/game_tree.dart' show MoveNode;
import '../../chess/pgn/move_label.dart';
import '../../chess/training/drill.dart';
import '../../chess/training/line_order.dart';
import '../../chess/training/schedule.dart';
import '../../chess/training/sitting.dart';
import '../../storage/training_progress.dart';
import 'lesson.dart';
import 'recap.dart';
import 'trainer_state.dart';
import 'training_queues.dart';

/// The trainer's typed states in the words the tab shows.

String progressProblem(Object failure, {required String doing}) =>
    switch (failure) {
      ProgressConflict() =>
        'Training progress was changed by another window or program.',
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

/// What is being done with the line: a new one is asked from memory too, once
/// each of its moves has been shown.
String lessonStep(Lesson lesson) => !lesson.learning
    ? 'Reviewing'
    : lesson.drill.pass == Pass.walkthrough
    ? 'Learning'
    : 'From memory';

/// The one line that says what the lesson wants now. It stays the same while
/// a right answer is on the board, which says so itself.
String prompt(Lesson lesson) {
  final drill = lesson.drill;
  return switch (drill.stage) {
    Showing() => 'Remember ${numbered(drill)}',
    Elsewhere() || Asking(elsewhere: _?) => 'Find another move',
    Passing() => 'Moves you already know',
    Missed(:final MoveNode? tried) || Correcting(:final MoveNode? tried) => [
      if (tried != null) 'You played ${numberedMoves([tried])}.',
      'The line plays ${numbered(drill)}.',
    ].join(' '),
    Finished() => 'Line complete',
    Answered() when !drill.line.isYours(drill.ply) => 'Their move',
    Asking() || Answered() || Corrected() =>
      drill.pass == Pass.replay
          ? 'Missed moves again · ${drill.replaying.length} left'
          : 'Your move',
  };
}

/// What a finished line came to: the moves missed in it and that it comes
/// round again, or when it comes back.
String? lineOutcome(Lesson lesson) {
  final drill = lesson.drill;
  if (drill.stage is! Finished) return null;
  final missed = [
    ...{...drill.missedBefore, ...drill.missed},
  ]..sort();
  if (missed.isNotEmpty) {
    final what = missed.length > 2
        ? '${missed.length} moves'
        : [
            for (final ply in missed) numberedMoves([drill.line.moves[ply]]),
          ].join(' and ');
    if (lesson.state is! Drilling) return 'Missed $what.';
    return lesson.kind == SittingKind.line
        ? 'Missed $what. This line is due again.'
        : 'Missed $what. This line comes round again.';
  }
  final back = lesson.comesBack;
  if (back == null) return null;
  final days = calendarDays(lesson.now, back);
  return days <= 1 ? 'Back tomorrow.' : 'Back in $days days.';
}

/// What a sitting came to: `12 lines, 9 without a mistake`.
String recapWords(SittingRecap recap) {
  final SittingRecap(:lines, :clean) = recap;
  if (lines == 1) {
    return clean == 1 ? '1 line, without a mistake' : '1 line, with a mistake';
  }
  if (lines == 0) return 'No line finished';
  return clean == lines
      ? '$lines lines, all without a mistake'
      : '$lines lines, $clean without a mistake';
}

/// What is left of the day in [where] — `in this chapter`, or nothing when
/// all there is to train is meant — and what comes next: `Nothing more due
/// today. 12 tomorrow.`
String dueNext({
  required int due,
  required ({int days, int lines})? next,
  String? where,
}) {
  final at = where == null ? '' : ' $where';
  if (due > 0) return '$due more due$at.';
  return [
    'Nothing more due$at today.',
    if (next != null) '${comingWords(next)}.',
  ].join(' ');
}

/// `12 tomorrow`, `3 in 5 days`.
String comingWords(({int days, int lines}) next) => next.days <= 1
    ? '${next.lines} tomorrow'
    : '${next.lines} in ${next.days} days';

/// `12 due tomorrow`, `3 due in 5 days`.
String dueLater(({int days, int lines}) next) => next.days <= 1
    ? '${next.lines} due tomorrow'
    : '${next.lines} due in ${next.days} days';

/// Why the last move tried is asked for again, when another line of the
/// repertoire plays it: `3.Bc4 is also in your repertoire. This line plays
/// another move.` It does not say which.
String? elsewhere(Drill drill) => switch (drill.stage) {
  Elsewhere(:final move) || Asking(elsewhere: final move?) =>
    '${numberedMoves([move])} is also in your repertoire. This line plays '
        'another move.',
  _ => null,
};

/// What starts a review: `Review 3` for the lines due or ticked, `Review 12
/// learned` when it takes every learned line.
String reviewLabel(TrainingQueues queues) => queues.reviewsAll
    ? 'Review ${queues.reviewCount} learned'
    : 'Review ${queues.reviewCount}';

String orderName(LineOrder order) => switch (order) {
  LineOrder.training => 'Training order',
  LineOrder.course => 'Course order',
  LineOrder.likely => 'Most likely first',
};

/// Why a sitting ended.
String sittingOver(SittingKind kind) => switch (kind) {
  SittingKind.learn => 'New lines done',
  SittingKind.review => 'Review done',
  SittingKind.line => 'Line done',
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
