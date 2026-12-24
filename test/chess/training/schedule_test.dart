import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 9, 22, 12);
  const key = (source: '/r/KID/Main.pgn', id: 'line_a');
  const fresh = Review(key: key, lineName: 'Main');

  Review rate(Review review, Rating rating, {bool clean = true}) =>
      rated(review, rating, now: now, clean: clean, jitter: 0);

  test('graduates onto one day for Hard and Good, three for Easy', () {
    expect(rate(fresh, Rating.hard).intervalDays, 1);
    expect(rate(fresh, Rating.good).intervalDays, 1);
    expect(rate(fresh, Rating.easy).intervalDays, 3);
  });

  test('Again is due again at once, so it stays in the sitting', () {
    final again = rate(fresh, Rating.again, clean: false);
    expect(again.intervalDays, 0);
    expect(again.dueAt(now), isTrue);
    expect(again.untrained, isFalse);
  });

  test('is dated, named and counted', () {
    final good = rate(fresh, Rating.good);
    expect(good.lastRating, 'good');
    expect(good.lastReviewed, now);
    expect(good.due, now.add(const Duration(days: 1)));
    expect((good.passes, good.fails), (1, 0));
    expect(rate(fresh, Rating.good, clean: false).fails, 1);
  });

  final tenDays = fresh.copyWith(intervalDays: 10, lastRating: 'good');

  test('stretches by its ease on Good, and more on Easy', () {
    expect(rate(tenDays, Rating.good).intervalDays, 25);
    expect(
      rate(tenDays, Rating.easy).intervalDays,
      closeTo(10 * 2.65 * 1.3, 1e-9),
    );
  });

  test('Hard always moves it on by at least a day', () {
    final oneDay = fresh.copyWith(intervalDays: 1, lastRating: 'hard');
    expect(rate(oneDay, Rating.hard).intervalDays, 2);
    expect(rate(tenDays, Rating.hard).intervalDays, 12);
  });

  test('never goes past a year', () {
    final long = tenDays.copyWith(intervalDays: 300);
    expect(rate(long, Rating.easy).intervalDays, maxIntervalDays);
  });

  test('is spread by up to 5%, at least a day, above two days', () {
    double spread(double jitter) => rated(
      tenDays,
      Rating.good,
      now: now,
      clean: true,
      jitter: jitter,
    ).intervalDays;
    expect(spread(1), closeTo(26.25, 1e-9));
    expect(spread(-1), closeTo(23.75, 1e-9));
    final oneDay = fresh.copyWith(intervalDays: 1.5, lastRating: 'good');
    expect(
      rated(oneDay, Rating.hard, now: now, clean: true, jitter: 1).intervalDays,
      3.5,
    );
  });

  test('the ease moves by rating and stays within 1.3–3.0', () {
    expect(rate(fresh, Rating.again).ease, closeTo(2.3, 1e-9));
    expect(rate(fresh, Rating.hard).ease, closeTo(2.35, 1e-9));
    expect(rate(fresh, Rating.good).ease, 2.5);
    expect(rate(fresh, Rating.easy).ease, closeTo(2.65, 1e-9));
    expect(rate(fresh.copyWith(ease: 1.35), Rating.again).ease, minEase);
    expect(rate(fresh.copyWith(ease: 2.95), Rating.easy).ease, maxEase);
    // A row written with the old default of 5.0 is read as the ceiling.
    expect(rate(fresh.copyWith(ease: 5), Rating.good).ease, maxEase);
  });

  test('training a line again before it is due does not push it away', () {
    final learned = rate(fresh, Rating.easy);
    expect(learned.intervalDays, 3);
    var row = learned;
    for (final rating in [Rating.good, Rating.good, Rating.easy, Rating.hard]) {
      expect(intervalFor(row, rating, now: now), 3);
      row = rate(row, rating);
      expect((row.intervalDays, row.due), (3, learned.due));
    }
    Review after(int days, Rating rating) => rated(
      learned,
      rating,
      now: now.add(Duration(days: days)),
      clean: true,
      jitter: 0,
    );
    expect(after(2, Rating.good).intervalDays, closeTo(2 * 2.65, 1e-9));
    expect(after(3, Rating.good).intervalDays, closeTo(3 * 2.65, 1e-9));
    expect(after(1, Rating.again).intervalDays, 0, reason: 'still a lapse');
  });

  test('an early review never brings a line back sooner, however the '
      'schedule is spread', () {
    for (final days in [10.0, 100.0, 360.0]) {
      for (final jitter in [-1.0, -0.4, 0.4, 1.0]) {
        var row = fresh.copyWith(
          intervalDays: days,
          lastRating: 'good',
          lastReviewed: now,
          // A due date moved out by hand stays out.
          due: now.add(Duration(days: days.round() + 2)),
        );
        final due = row.due;
        for (var hour = 1; hour < 6; hour++) {
          row = rated(
            row,
            hour.isEven ? Rating.hard : Rating.good,
            now: now.add(Duration(hours: hour)),
            clean: true,
            jitter: jitter,
          );
          expect(row.intervalDays, days, reason: 'jitter $jitter');
          expect(row.due, due, reason: 'jitter $jitter');
        }
        // Halfway there it may grow, but the spread never takes it below.
        final later = rated(
          row,
          Rating.good,
          now: now.add(Duration(days: (days * 0.41).round())),
          clean: true,
          jitter: jitter,
        );
        expect(later.intervalDays, greaterThanOrEqualTo(days));
        expect(later.due!.isBefore(due!), isFalse);
      }
    }
  });

  test('a rating button shows the interval without the spread', () {
    final tenDays = fresh.copyWith(intervalDays: 10, lastRating: 'good');
    expect(intervalFor(tenDays, Rating.good, now: now), 25);
    expect(intervalFor(fresh, Rating.easy, now: now), 3);
  });

  test('a due day a wrong clock put years away does not outlast the next '
      'review', () {
    final wrong = rated(
      fresh.copyWith(
        lastRating: 'good',
        intervalDays: 6,
        lastReviewed: DateTime(2030, 3, 2),
        due: DateTime(2030, 3, 8),
      ),
      Rating.good,
      now: now,
      clean: true,
      jitter: 0,
    );
    expect(calendarDays(now, wrong.due!), wrong.intervalDays.round());
    // The furthest a day can be put on purpose still stands.
    final far = DateTime(now.year, now.month, now.day + 365, now.hour);
    final kept = rated(
      wrong.copyWith(lastReviewed: now, intervalDays: 10, due: far),
      Rating.good,
      now: now,
      clean: true,
      jitter: 0,
    );
    expect(kept.due, far);
  });

  test('a second pass the same evening changes no interval of three days or '
      'more; Easy gives a shorter one its three days', () {
    for (final days in [1.0, 2.0, 3.0, 10.0]) {
      final line = fresh.copyWith(
        lastRating: 'good',
        intervalDays: days,
        lastReviewed: now,
        due: DateTime(now.year, now.month, now.day + days.round(), now.hour),
      );
      double after(Rating rating) => rated(
        line,
        rating,
        now: now.add(const Duration(hours: 1)),
        clean: true,
        jitter: 0,
      ).intervalDays;
      expect(after(Rating.good), days);
      expect(after(Rating.hard), days);
      expect(after(Rating.easy), days < 3 ? 3 : days);
    }
  });

  test('an untrained line is never due; a trained one is due on its day', () {
    expect(fresh.dueAt(now), isFalse);
    final good = rate(fresh, Rating.good);
    expect(good.dueAt(now), isFalse);
    expect(good.dueAt(now.add(const Duration(days: 1))), isTrue);
  });

  group('days are the user\'s calendar days', () {
    Review due(DateTime at) => fresh.copyWith(lastRating: 'good', due: at);
    DateTime clock(int day, int hour, [int minute = 0]) =>
        DateTime(2026, 9, day, hour, minute);

    test('a line reviewed in the evening is due from the next morning, not '
        'after midnight', () {
      final evening = rated(
        fresh,
        Rating.good,
        now: clock(22, 20).toUtc(),
        clean: true,
        jitter: 0,
      );
      expect(evening.dueAt(clock(22, 23, 59).toUtc()), isFalse);
      expect(evening.dueAt(clock(23, 3, 59).toUtc()), isFalse);
      expect(evening.dueAt(clock(23, 4).toUtc()), isTrue);
      expect(evening.dueAt(clock(23, 19, 30).toUtc()), isTrue);
    });

    test('a line trained after midnight belongs to the evening before', () {
      Review again(DateTime at, Review was) =>
          rated(was, Rating.good, now: at.toUtc(), clean: true, jitter: 0);
      final late = again(clock(23, 1), fresh);
      expect(late.dueAt(clock(23, 3)), isFalse);
      expect(late.dueAt(clock(23, 9)), isTrue);
      // Learned at ten to midnight and seen again ten minutes after it: no
      // day has passed, and the line has not shown more than it had.
      final before = again(clock(22, 23, 50), fresh);
      expect(before.dueAt(clock(23, 0, 10)), isFalse);
      expect(again(clock(23, 0, 10), before).intervalDays, 1);
    });

    test('a row already on disk is due all through its day', () {
      final row = due(clock(23, 20).toUtc());
      expect(row.dueAt(clock(23, 3, 59)), isFalse);
      expect(row.dueAt(clock(23, 4)), isTrue);
      expect(row.dueAt(clock(30, 12)), isTrue, reason: 'and after it');
    });

    test('counted from any hour to any hour', () {
      expect(calendarDays(clock(22, 23, 59), clock(23, 4)), 1);
      expect(calendarDays(clock(22, 23, 59), clock(23, 3, 59)), 0);
      expect(calendarDays(clock(22, 4), clock(22, 23, 59)), 0);
      expect(calendarDays(clock(23, 5), clock(22, 23)), -1);
      expect(calendarDays(clock(1, 12), clock(30, 5)), 29);
    });

    // Every hour of two years takes in the clock changes of whichever zone
    // the machine is in; run with another TZ to check another.
    test('whatever the clocks do in between', () {
      for (final (rating, days) in [(Rating.good, 1), (Rating.easy, 3)]) {
        for (var hour = 0; hour < 2 * 365 * 24; hour++) {
          final at = DateTime.utc(2026).add(Duration(hours: hour, minutes: 30));
          final row = rated(fresh, rating, now: at, clean: true, jitter: 0);
          final clock = at.toLocal();
          final day = DateTime(
            clock.year,
            clock.month,
            clock.day - (clock.hour < 4 ? 1 : 0),
          );
          final before = DateTime(day.year, day.month, day.day + days, 1);
          final on = DateTime(day.year, day.month, day.day + days, 5);
          expect(calendarDays(at, row.due!), days, reason: '$day');
          expect(row.dueAt(before), isFalse, reason: '$day');
          expect(row.dueAt(on), isTrue, reason: '$day');
        }
      }
    });
  });

  test('lines marked known are staggered by half days', () {
    final days = [
      for (var nth = 0; nth < 6; nth++)
        markedKnown(fresh, now: now, nth: nth).intervalDays,
    ];
    expect(days, [1, 1.5, 2, 2.5, 3, 1]);
    expect(markedKnown(fresh, now: now, nth: 0).lastRating, 'good');
  });

  test('a line marked unknown keeps its ease, tallies and exclusion', () {
    final trained = rate(
      fresh.copyWith(ease: 2.1, excluded: true),
      Rating.good,
    );
    final reset = markedUnknown(trained);
    expect(reset.untrained, isTrue);
    expect(reset.due, isNull);
    expect(reset.intervalDays, 0);
    expect((reset.ease, reset.passes, reset.excluded), (2.1, 1, true));
  });

  test('a new row starts untrained, unscheduled and in the queues', () {
    expect(fresh.excluded, isFalse);
    expect((fresh.ease, fresh.intervalDays, fresh.due), (startEase, 0, null));
    expect((fresh.passes, fresh.fails, fresh.lastReviewed), (0, 0, null));
  });

  test('rows are equal only when every column is', () {
    final row = rate(fresh, Rating.good);
    expect(row, rate(fresh, Rating.good));
    expect(row.hashCode, rate(fresh, Rating.good).hashCode);
    final changed = {
      'lineName': row.copyWith(lineName: 'Other'),
      'ease': row.copyWith(ease: 2.0),
      'intervalDays': row.copyWith(intervalDays: 9),
      'due': row.copyWith(due: now),
      'lastRating': row.copyWith(lastRating: 'easy'),
      'lastReviewed': row.copyWith(
        lastReviewed: now.add(const Duration(hours: 1)),
      ),
      'passes': row.copyWith(passes: 7),
      'fails': row.copyWith(fails: 7),
      'excluded': row.copyWith(excluded: true),
    };
    for (final MapEntry(key: column, value: other) in changed.entries) {
      expect(other == row, isFalse, reason: column);
    }
  });
}
