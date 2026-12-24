/// When a repertoire line comes back: SM-2 over the rows of
/// `repertoire_reviews.csv`, which existing training progress is kept in.
///
/// A line's row carries an *ease* — how much its interval stretches on each
/// Good, higher is easier, 2.5 to start, kept within 1.3–3.0 — and an interval
/// in days. Rating a line moves both:
///
/// | Rating | Ease  | Interval, first time | Interval after that       |
/// |--------|-------|----------------------|---------------------------|
/// | Again  | −0.20 | 0 (due again now)    | 0                         |
/// | Hard   | −0.15 | 1 day                | max(days + 1, days × 1.2) |
/// | Good   |   —   | 1 day                | days × ease               |
/// | Easy   | +0.15 | 3 days               | days × ease × 1.3         |
///
/// "First time" is any interval under a day, so a line after an Again starts
/// over. Intervals stop at a year and, above two days, move by up to ±5% (at
/// least a day) so lines learned together stop coming back together. A line
/// at 10 days with ease 2.5 rated Good comes back in 25 days, give or take
/// one.
///
/// A line trained before it is due has shown only that it was remembered for
/// the days since its last review, so the interval grows from those and is
/// never cut: a 10-day line trained again the same evening stays at 10 days.
/// Neither the spread nor the new date brings it back sooner than it was due.
///
/// Days are the user's own, and turn at four in the morning: what is trained
/// after midnight still belongs to the evening. A line due on a day is due
/// from the start of it, whatever the hour it was last reviewed at. The files
/// hold the due moment in UTC.
library;

import 'dart:math';

/// A line of one chapter, as the progress files name it: the chapter file's
/// path — the files' `repertoire_id` — and the line's id within it.
typedef LineKey = ({String source, String id});

/// How well the user knew a line, as `last_rating` spells it.
enum Rating { again, hard, good, easy }

const startEase = 2.5;
const minEase = 1.3;
const maxEase = 3.0;
const maxIntervalDays = 365.0;

/// One row of `repertoire_reviews.csv`.
final class Review {
  const Review({
    required this.key,
    required this.lineName,
    this.ease = startEase,
    this.intervalDays = 0,
    this.due,
    this.lastRating = '',
    this.lastReviewed,
    this.passes = 0,
    this.fails = 0,
    this.excluded = false,
  });

  final LineKey key;

  /// The name the line had when the row was written; the files keep it so a
  /// person reading them can tell the rows apart. Nothing looks it up.
  final String lineName;

  /// The CSV's `difficulty` column, which has always held the ease.
  final double ease;
  final double intervalDays;
  final DateTime? due;

  /// A [Rating]'s name, or empty for a line never rated: an untrained line.
  final String lastRating;
  final DateTime? lastReviewed;

  /// Completions without a mistake and with one, kept apart from the
  /// schedule so resetting a line does not forget how it has gone.
  final int passes;
  final int fails;

  /// Left out of every queue and count; its history is kept.
  final bool excluded;

  bool get untrained => lastRating.isEmpty;

  /// Whether a trained line is due on [now]'s day. An untrained line is never
  /// due: it is learned, not reviewed.
  bool dueAt(DateTime now) {
    final due = this.due;
    return !untrained && (due == null || calendarDays(now, due) <= 0);
  }

  Review copyWith({
    String? lineName,
    double? ease,
    double? intervalDays,
    DateTime? due,
    String? lastRating,
    DateTime? lastReviewed,
    int? passes,
    int? fails,
    bool? excluded,
  }) => Review(
    key: key,
    lineName: lineName ?? this.lineName,
    ease: ease ?? this.ease,
    intervalDays: intervalDays ?? this.intervalDays,
    due: due ?? this.due,
    lastRating: lastRating ?? this.lastRating,
    lastReviewed: lastReviewed ?? this.lastReviewed,
    passes: passes ?? this.passes,
    fails: fails ?? this.fails,
    excluded: excluded ?? this.excluded,
  );

  @override
  bool operator ==(Object other) =>
      other is Review &&
      other.key == key &&
      other.lineName == lineName &&
      other.ease == ease &&
      other.intervalDays == intervalDays &&
      other.due == due &&
      other.lastRating == lastRating &&
      other.lastReviewed == lastReviewed &&
      other.passes == passes &&
      other.fails == fails &&
      other.excluded == excluded;

  @override
  int get hashCode => Object.hash(
    key,
    lineName,
    ease,
    intervalDays,
    due,
    lastRating,
    lastReviewed,
    passes,
    fails,
    excluded,
  );
}

/// The grade a line earns by how it went, as Chessable grades it: Good
/// when every move was right, Again when any was missed. Again, because the
/// schedule is the line's — a forgotten move has to come back soon, and
/// Hard would still stretch the interval.
Rating gradeOf({required bool clean}) => clean ? Rating.good : Rating.again;

/// [review] after the user rated its line [rating] at [now]. [clean] is
/// whether the line went without a mistake; [jitter], in −1..1, spreads the
/// interval (see the table above).
Review rated(
  Review review,
  Rating rating, {
  required DateTime now,
  required bool clean,
  required double jitter,
}) {
  final ease = _easeAfter(review.ease.clamp(minEase, maxEase), rating);
  final early = _early(review, rating, now);
  final next = _next(review, rating, ease, now);
  // An early review that leaves the interval as it was is not spread: it
  // would drift a little every time.
  final days = !early
      ? _spread(next, jitter)
      : next == review.intervalDays
      ? next
      : max(review.intervalDays, _spread(next, jitter));
  var due = _daysAfter(now, days);
  // A later day it already had stands, unless only a wrong clock can have
  // put it so far away.
  if (review.due case final was?
      when early &&
          due.isBefore(was) &&
          calendarDays(now, was) <= maxIntervalDays) {
    due = was;
  }
  return review.copyWith(
    ease: ease,
    intervalDays: days,
    due: due,
    lastRating: rating.name,
    lastReviewed: now,
    passes: clean ? review.passes + 1 : review.passes,
    fails: clean ? review.fails : review.fails + 1,
  );
}

/// The interval [rating] would give [review] at [now], unspread: what a rating
/// button says it schedules.
double intervalFor(Review review, Rating rating, {required DateTime now}) =>
    _next(
      review,
      rating,
      _easeAfter(review.ease.clamp(minEase, maxEase), rating),
      now,
    );

/// [review] put on the schedule without being trained: the user says they
/// know the line. The [nth] line marked at once comes back 1 + (n mod 5) / 2
/// days out, so a hundred lines marked together arrive over three days.
Review markedKnown(Review review, {required DateTime now, required int nth}) {
  final days = 1.0 + (nth % 5) * 0.5;
  return review.copyWith(
    intervalDays: days,
    due: _daysAfter(now, days),
    lastRating: Rating.good.name,
    lastReviewed: now,
  );
}

/// [review] untrained again, keeping its ease, its tallies and whether it is
/// excluded.
Review markedUnknown(Review review) => Review(
  key: review.key,
  lineName: review.lineName,
  ease: review.ease,
  passes: review.passes,
  fails: review.fails,
  excluded: review.excluded,
);

double _easeAfter(double ease, Rating rating) => switch (rating) {
  Rating.again => max(minEase, ease - 0.20),
  Rating.hard => max(minEase, ease - 0.15),
  Rating.good => ease,
  Rating.easy => min(maxEase, ease + 0.15),
};

/// Whether rating [review] at [now] is remembering it before it was due.
bool _early(Review review, Rating rating, DateTime now) =>
    rating != Rating.again &&
    review.lastReviewed != null &&
    review.intervalDays.isFinite &&
    !review.untrained &&
    !review.dueAt(now);

double _next(Review review, Rating rating, double ease, DateTime now) {
  final current = review.intervalDays;
  if (!_early(review, rating, now)) return _interval(current, rating, ease);
  final passed = max(0, calendarDays(review.lastReviewed!, now)).toDouble();
  return max(current, _interval(min(passed, current), rating, ease));
}

double _interval(double current, Rating rating, double ease) {
  final first = !current.isFinite || current < 1;
  final next = switch (rating) {
    Rating.again => 0.0,
    Rating.hard => first ? 1.0 : max(current + 1, current * 1.2),
    Rating.good => first ? 1.0 : current * ease,
    Rating.easy => first ? 3.0 : current * ease * 1.3,
  };
  return min(next, maxIntervalDays);
}

double _spread(double days, double jitter) {
  if (days < 2) return days;
  final spread = max(1.0, days * 0.05);
  return (days + jitter * spread).clamp(1.0, maxIntervalDays);
}

/// The hour a day of training starts at, on the user's clock.
const dayTurnsAt = 4;

/// How many days after [from]'s day [to]'s day is, both read on the user's
/// clock: 1 from any time today to any time tomorrow, whether the day between
/// them had 23, 24 or 25 hours.
int calendarDays(DateTime from, DateTime to) =>
    _day(to).difference(_day(from)).inDays;

/// The day [at] belongs to, as the UTC midnight of its date: days there are
/// all 24 hours long.
DateTime _day(DateTime at) {
  final local = at.toLocal();
  final before = local.hour < dayTurnsAt ? 1 : 0;
  return DateTime.utc(local.year, local.month, local.day - before);
}

/// The same time of day [days] calendar days after [now], to the nearest
/// day; [now] itself for none.
DateTime _daysAfter(DateTime now, double days) {
  final count = days.round();
  if (count <= 0) return now;
  final at = now.toLocal();
  final then = DateTime(
    at.year,
    at.month,
    at.day + count,
    at.hour,
    at.minute,
    at.second,
    at.millisecond,
    at.microsecond,
  ).toUtc();
  // A clock put forward skips the hour before the day turns.
  return calendarDays(now, then) > count
      ? then.subtract(const Duration(hours: 1))
      : then;
}
