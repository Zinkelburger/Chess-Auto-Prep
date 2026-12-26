import '../../chess/training/schedule.dart';
import '../../chess/training/sitting.dart';
import '../../chess/training/training_line.dart';
import '../../chess/training/training_options.dart';
import '../../storage/chapter_files.dart';
import 'trainer_state.dart';
import 'training_scope.dart';
import 'training_selection.dart';

/// Which lines of the scope a sitting would take now, and how many: what the
/// ways into a sitting say and what they start with. Worked out from the lines
/// read and what is chosen of them, so it is never behind either.
final class TrainingQueues {
  TrainingQueues(this._state, this._selection);

  final TrainerState _state;
  final TrainingSelection _selection;

  TrainerReady? get _ready => switch (_state) {
    final TrainerReady ready => ready,
    _ => null,
  };
  TrainingOptions get _options => _selection.options;

  /// The lines a sitting may take: those of paused chapters never, and only
  /// the picked ones while lines are being chosen.
  late final List<TrainingLine> available = [
    for (final line in _ready?.lines ?? const <TrainingLine>[])
      if (!_paused.contains(line.key) &&
          (!_selection.active ||
              !_selection.choosing ||
              _selection.picked.contains(line.key)))
        line,
  ];

  /// The lines of paused chapters, which no queue or due count takes.
  late final Set<LineKey> _paused = {
    if (_selection.active)
      for (final chapter in _ready?.chapters ?? const <ChapterLines>[])
        if (_selection.chapterPaused(chapter.ref))
          for (final line in chapter.lines) line.key,
  };

  List<TrainingLine> _queue(
    List<TrainingLine> Function(
      List<TrainingLine>,
      Map<LineKey, Review>,
      DateTime,
    )
    queue,
    List<TrainingLine> of,
  ) {
    final progress = _ready?.progress;
    if (progress == null) return const [];
    return queue(of, progress.reviews, progress.now);
  }

  late final List<TrainingLine> due = _queue(dueNow, available);
  late final List<TrainingLine> untrained = _queue(toLearn, available);

  /// The lines of the scope whose chapters are not paused, whichever are
  /// picked: what its counts are of.
  late final List<TrainingLine> _unpaused = [
    for (final line in _ready?.lines ?? const <TrainingLine>[])
      if (!_paused.contains(line.key)) line,
  ];

  /// How many lines of the scope are due, whichever are picked.
  late final int scopeDue = _queue(dueNow, _unpaused).length;

  /// Where the lines of the scope stand, those of paused chapters apart. A
  /// scope paused as a whole is counted as it would be resumed.
  late final ({Map<LineStatus, int> counts, int paused}) standings = () {
    final lines = _ready?.lines ?? const <TrainingLine>[];
    final progress = _ready?.progress;
    if (progress == null) return (counts: const <LineStatus, int>{}, paused: 0);
    Map<LineStatus, int> count(List<TrainingLine> of) =>
        countsOf(of, progress.reviews, progress.now);
    if (_unpaused.isEmpty) return (counts: count(lines), paused: 0);
    final paused = count([
      for (final line in lines)
        if (_paused.contains(line.key)) line,
    ]);
    return (
      counts: count(_unpaused),
      paused: [
        LineStatus.learned,
        LineStatus.due,
        LineStatus.untrained,
      ].fold(0, (sum, status) => sum + paused[status]!),
    );
  }();

  /// The next day a line of the scope comes back that is not due yet, in days
  /// from today, and how many do; null when none is on the schedule.
  late final ({int days, int lines})? next = () {
    final progress = _ready?.progress;
    if (progress == null) return null;
    var days = 0, lines = 0;
    for (final line in _unpaused) {
      final due = progress.reviews[line.key]?.due;
      if (due == null ||
          line.yourMoves == 0 ||
          progress.status(line) != LineStatus.learned) {
        continue;
      }
      final away = calendarDays(progress.now, due);
      if (lines == 0 || away < days) (days, lines) = (away, 0);
      if (away == days) lines++;
    }
    return lines == 0 ? null : (days: days, lines: lines);
  }();

  /// The lines a review takes, however many a sitting is limited to: those
  /// due, or every learned or picked one when that is chosen.
  late final List<TrainingLine> review = () {
    final progress = _ready?.progress;
    if (progress == null) return const <TrainingLine>[];
    if (!_options.reviewAll && _selection.picked.isEmpty) return due;
    // Soonest due first, so a limit does not take the same lines each time.
    return soonestDue([
      for (final line in available)
        if (line.yourMoves > 0 &&
            const {
              LineStatus.learned,
              LineStatus.due,
            }.contains(progress.status(line)))
          line,
    ], progress.reviews);
  }();

  /// Whether a review takes every learned line of the scope, due or not.
  bool get reviewsAll => _options.reviewAll && _selection.picked.isEmpty;

  static int _sitting(int count, int limit) =>
      limit == 0 || count < limit ? count : limit;

  int get learnCount => _sitting(untrained.length, _options.learnLimit);
  int get reviewCount => _sitting(review.length, _options.reviewLimit);

  /// A sitting of new lines: of the scope, or of the chapter [only].
  List<TrainingLine> toLearnNow({ChapterRef? only}) =>
      _limited(untrained, only, _options.learnLimit);

  /// A sitting of review: of what is chosen to review, or with [onlyDue] of
  /// the lines due whatever is chosen. A limit takes the soonest due; they are
  /// asked a chapter at a time.
  List<TrainingLine> toReviewNow({ChapterRef? only, bool onlyDue = false}) =>
      byChapter(
        _limited(onlyDue ? due : review, only, _options.reviewLimit),
        scope: _ready?.lines ?? const [],
      );

  List<TrainingLine> _limited(
    List<TrainingLine> lines,
    ChapterRef? only,
    int limit,
  ) {
    if (only != null) {
      final own = {
        for (final chapter in _ready?.chapters ?? const <ChapterLines>[])
          if (chapter.ref == only)
            for (final line in chapter.lines) line.key,
      };
      lines = [
        for (final line in lines)
          if (own.contains(line.key)) line,
      ];
    }
    return lines.take(_sitting(lines.length, limit)).toList();
  }

  /// Where the lines of [chapter] stand. Paused, it has nothing due.
  ({int learned, int due, int lines}) standing(ChapterLines chapter) {
    final progress = _ready?.progress;
    if (progress == null) return (learned: 0, due: 0, lines: 0);
    final counts = countsOf(chapter.lines, progress.reviews, progress.now);
    final due = counts[LineStatus.due]!;
    final learned = counts[LineStatus.learned]! + due;
    return (
      learned: learned,
      due: _selection.chapterPaused(chapter.ref) ? 0 : due,
      lines: learned + counts[LineStatus.untrained]!,
    );
  }
}
