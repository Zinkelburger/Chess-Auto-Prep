import 'package:chess_auto_prep/ui/relative_time.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 9, 19, 14, 30);

  String ago(Duration since) => relativeTime(now.subtract(since), now: now);

  test('the last minute is just now', () {
    expect(ago(const Duration(seconds: 40)), 'just now');
    expect(ago(Duration.zero), 'just now');
  });

  test('minutes, hours and days', () {
    expect(ago(const Duration(minutes: 5)), '5m ago');
    expect(ago(const Duration(hours: 4)), '4h ago');
    expect(ago(const Duration(days: 3)), '3d ago');
  });

  test('each unit changes on its own boundary, not a moment before', () {
    expect(ago(const Duration(seconds: 59)), 'just now');
    expect(ago(const Duration(seconds: 60)), '1m ago');
    expect(ago(const Duration(minutes: 59)), '59m ago');
    expect(ago(const Duration(minutes: 60)), '1h ago');
    expect(ago(const Duration(hours: 23)), '23h ago');
    expect(ago(const Duration(hours: 24)), '1d ago');
    expect(ago(const Duration(days: 6, hours: 23)), '6d ago');
  });

  test('a week or more is a date', () {
    expect(ago(const Duration(days: 7)), 'Sep 12, 2026');
    expect(ago(const Duration(days: 8)), isNot(contains('ago')));
  });

  test('a moment is its day and the time, the seconds only when asked', () {
    String at(DateTime when, {bool seconds = false}) =>
        momentOf(when, now: now, seconds: seconds);
    expect(at(DateTime(2026, 9, 19, 9, 5)), 'Today 9:05');
    expect(at(DateTime(2026, 9, 18, 23, 59)), 'Yesterday 23:59');
    expect(at(DateTime(2026, 3, 2, 14, 32)), 'Mar 2 14:32');
    expect(at(DateTime(2025, 12, 31, 14, 32)), 'Dec 31, 2025 14:32');
    expect(at(DateTime(2026, 9, 19, 9, 5, 7), seconds: true), 'Today 9:05:07');
  });

  test('a day is said without the time', () {
    expect(dayOf(DateTime(2026, 9, 19, 9, 5), now: now), 'Today');
    expect(dayOf(DateTime(2026, 9, 18, 23, 59), now: now), 'Yesterday');
    expect(dayOf(DateTime(2026, 3, 2), now: now), 'Mar 2');
    expect(dayOf(DateTime(2025, 12, 31), now: now), 'Dec 31, 2025');
  });

  test('a clock that is a little fast does not count backwards', () {
    expect(
      relativeTime(now.add(const Duration(seconds: 30)), now: now),
      'just now',
    );
  });
}
