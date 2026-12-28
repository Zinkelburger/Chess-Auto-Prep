import 'package:intl/intl.dart';

/// How long ago [when] was, in words: `just now` under a minute, then `5m ago`,
/// `4h ago`, `3d ago`, and a date once a week has passed. A time in the future
/// reads as `just now`, because a clock that is a minute out should not say
/// `in 43 seconds`.
///
/// The date is formatted by `intl` without initialising locale data, so it
/// falls back to `en_US`. The app is English-only, which is the same choice
/// the plain strings in every widget make.
String relativeTime(DateTime when, {DateTime? now}) {
  final since = (now ?? DateTime.now()).difference(when);
  if (since.inMinutes < 1) return 'just now';
  if (since.inHours < 1) return '${since.inMinutes}m ago';
  if (since.inDays < 1) return '${since.inHours}h ago';
  if (since.inDays < 7) return '${since.inDays}d ago';
  return DateFormat.yMMMd().format(when.toLocal());
}

/// When something was kept, to the minute, for a list of such times:
/// `Today 14:32`, `Yesterday 9:05`, `Dec 3 14:32`, and the year once it is
/// another one. [seconds] tells two in one minute apart.
String momentOf(DateTime when, {DateTime? now, bool seconds = false}) =>
    '${dayOf(when, now: now)} '
    '${DateFormat(seconds ? 'H:mm:ss' : 'H:mm').format(when.toLocal())}';

/// The day of [momentOf]: `Today`, `Yesterday`, `Dec 3`, and the year once it
/// is another one.
String dayOf(DateTime when, {DateTime? now}) {
  final local = when.toLocal();
  final today = (now ?? DateTime.now()).toLocal();
  final days = DateTime.utc(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime.utc(local.year, local.month, local.day)).inDays;
  return switch (days) {
    0 => 'Today',
    1 => 'Yesterday',
    _ when local.year == today.year => DateFormat.MMMd().format(local),
    _ => DateFormat.yMMMd().format(local),
  };
}
