import 'schedule.dart';
import 'training_line.dart';

/// Where a line stands with the user.
enum LineStatus {
  /// Never trained: learned, not reviewed.
  untrained,

  /// Trained and due now.
  due,

  /// Trained and not due yet.
  learned,

  /// Left out of every queue by the user.
  excluded,

  /// A whole game kept to be read, never drilled.
  game,
}

LineStatus statusOf(TrainingLine line, Review? review, DateTime now) {
  if (line.modelGame) return LineStatus.game;
  if (review == null) return LineStatus.untrained;
  if (review.excluded) return LineStatus.excluded;
  if (review.untrained) return LineStatus.untrained;
  return review.dueAt(now) ? LineStatus.due : LineStatus.learned;
}

/// The lines never trained, in file order: the order the author wrote them,
/// which is most likely first in a generated chapter. A line with none of
/// the user's moves in it has nothing to ask, so it is in neither queue.
List<TrainingLine> toLearn(
  List<TrainingLine> lines,
  Map<LineKey, Review> reviews,
  DateTime now,
) => [
  for (final line in lines)
    if (line.yourMoves > 0 &&
        statusOf(line, reviews[line.key], now) == LineStatus.untrained)
      line,
];

/// The lines due now, the longest overdue first.
List<TrainingLine> dueNow(
  List<TrainingLine> lines,
  Map<LineKey, Review> reviews,
  DateTime now,
) => soonestDue([
  for (final line in lines)
    if (line.yourMoves > 0 &&
        statusOf(line, reviews[line.key], now) == LineStatus.due)
      line,
], reviews);

/// [lines] by when they are due, soonest first; lines due at once keep their
/// file order.
List<TrainingLine> soonestDue(
  List<TrainingLine> lines,
  Map<LineKey, Review> reviews,
) {
  final never = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  DateTime dueOf(TrainingLine line) => reviews[line.key]?.due ?? never;
  // List.sort is not stable; the index settles ties in file order.
  final indexed = lines.indexed.toList()
    ..sort((a, b) {
      final byDue = dueOf(a.$2).compareTo(dueOf(b.$2));
      return byDue != 0 ? byDue : a.$1.compareTo(b.$1);
    });
  return [for (final (_, line) in indexed) line];
}

/// [lines], given soonest due first, a chapter at a time: the chapter with the
/// soonest line first, and the lines of each in the order [scope] has them.
/// Going from one opening to another and back is what makes a review jump.
List<TrainingLine> byChapter(
  List<TrainingLine> lines, {
  required List<TrainingLine> scope,
}) {
  (String, String) chapterOf(TrainingLine l) => (l.key.source, l.chapter);
  final taken = {for (final line in lines) line.key};
  final chapters = {
    for (final line in lines) chapterOf(line): <TrainingLine>[],
  };
  for (final line in scope) {
    if (taken.remove(line.key)) chapters[chapterOf(line)]!.add(line);
  }
  return [for (final own in chapters.values) ...own];
}

/// How many of [lines] stand where. A line with none of the user's moves is
/// left out, as the queues leave it out, so the untrained and due counts
/// are what Learn and Review have left to take; a model game still counts.
Map<LineStatus, int> countsOf(
  List<TrainingLine> lines,
  Map<LineKey, Review> reviews,
  DateTime now,
) {
  final counts = {for (final status in LineStatus.values) status: 0};
  for (final line in lines) {
    if (line.yourMoves == 0 && !line.modelGame) continue;
    final status = statusOf(line, reviews[line.key], now);
    counts[status] = counts[status]! + 1;
  }
  return counts;
}
