import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/chess/training/sitting.dart';
import 'package:chess_auto_prep/features/trainer/recap.dart';
import 'package:chess_auto_prep/features/trainer/trainer_words.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a span reads in the largest unit that still fits a button', () {
    const hour = 1 / 24;
    final cases = <double, String>{
      0: 'now',
      hour / 2: 'now',
      // 1.5 h rounds to 2h, and is past the hour that still reads "now".
      1.5 / 24: '2h',
      1 / 24.5: 'now',
      hour: '1h',
      0.5: '12h',
      0.99: '24h',
      1: '1d',
      1.5: '2d',
      13.4: '13d',
      14: '2w',
      14.5: '2w',
      35: '5w',
      59: '8w',
      60: '2mo',
      60.5: '2mo',
      120: '4mo',
    };
    for (final MapEntry(key: days, value: words) in cases.entries) {
      expect(spanWords(days), words, reason: '$days days');
    }
  });

  test('a rating button names the rating and the interval it schedules', () {
    final now = DateTime.utc(2026, 11, 20, 12);
    const review = Review(
      key: (source: '/r/Main.pgn', id: 'a'),
      lineName: 'Main line',
      intervalDays: 10,
      lastRating: 'good',
    );
    expect(
      ratingLabel(Rating.good, review, now: now),
      'Good · ${spanWords(intervalFor(review, Rating.good, now: now))}',
    );
    expect(ratingLabel(Rating.good, review, now: now), 'Good · 4w');
  });

  test('a sitting is told in lines, and what comes next', () {
    SittingRecap recap(int clean, int missed) {
      final recap = SittingRecap();
      for (var i = 0; i < clean + missed; i++) {
        recap.done((source: '/r/Main.pgn', id: '$i'), clean: i < clean);
      }
      return recap;
    }

    expect(recapWords(recap(9, 3)), '12 lines, 9 without a mistake');
    expect(recapWords(recap(3, 0)), '3 lines, all without a mistake');
    expect(recapWords(recap(1, 0)), '1 line, without a mistake');
    expect(recapWords(recap(0, 1)), '1 line, with a mistake');
    expect(recapWords(recap(0, 0)), 'No line finished');

    expect(
      dueNext(due: 0, next: (days: 1, lines: 12)),
      'Nothing more due today. 12 tomorrow.',
    );
    expect(
      dueNext(due: 0, next: (days: 4, lines: 3), where: 'in this chapter'),
      'Nothing more due in this chapter today. 3 in 4 days.',
    );
    expect(dueNext(due: 0, next: null), 'Nothing more due today.');
    expect(dueNext(due: 5, next: null), '5 more due.');
  });

  test('a learned line says how long until it is due', () {
    final now = DateTime.utc(2026, 11, 20, 12);
    final review = Review(
      key: (source: '/r/Main.pgn', id: 'a'),
      lineName: 'Main line',
      due: now.add(const Duration(days: 3)),
    );
    expect(statusWord(LineStatus.learned, review, now), 'Learned · in 3d');
    expect(statusWord(LineStatus.learned, null, now), 'Learned · in a while');
    // Due tomorrow evening is due tomorrow, not in so many hours.
    final late = DateTime(2026, 11, 20, 23);
    final tomorrow = review.copyWith(due: DateTime(2026, 11, 21, 20).toUtc());
    expect(statusWord(LineStatus.learned, tomorrow, late), 'Learned · in 1d');
  });
}
