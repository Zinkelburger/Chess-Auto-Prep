import 'dart:math';

import 'backups.dart' show BackupVersion;

/// The longest the clock may have moved on between two runs of the app and be
/// believed. Past it the clock was as likely wrong, before or after.
const longestBelieved = Duration(days: 7);

/// Where a kept version stands in time, by what the app saw for itself rather
/// than by the computer's clock, which may be years out and later put right.
///
/// Within one run of the app a timer that no clock setting moves says how
/// long passed between two versions. Between two runs only the clock can, and
/// it is believed for a step forward of up to [longestBelieved]; a longer one,
/// or one backwards, counts as no time at all and starts another [stretch], so
/// that versions either side of it are not taken for neighbours. A mistake
/// therefore makes versions seem younger than they are, never older, save for
/// a clock wrong by less than that between two runs, which nothing here can
/// tell from days away.
final class VersionAge {
  const VersionAge({
    required this.at,
    required this.worked,
    this.stretch = 0,
    this.run,
    this.ran,
  });

  /// What [json], as the list of versions holds it, says; null when it says
  /// nothing usable, as in a list from before this was kept.
  static VersionAge? read(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final at = json['at'];
    final worked = json['worked'];
    if (at is! String || worked is! int || worked < 0) return null;
    final time = DateTime.tryParse(at);
    if (time == null) return null;
    final stretch = json['stretch'];
    final run = json['run'];
    final ran = json['ran'];
    return VersionAge(
      at: time,
      worked: Duration(milliseconds: worked),
      stretch: stretch is int ? stretch : 0,
      run: run is String ? run : null,
      ran: ran is int ? Duration(milliseconds: ran) : null,
    );
  }

  /// When the version was kept, on a timeline without the clock's jumps.
  final DateTime at;

  /// How long the app is known to have run between the document's first
  /// version and this one.
  final Duration worked;

  /// How many steps of the clock came before it that were not believed. How
  /// long passed between versions of two stretches is not known.
  final int stretch;

  /// The run of the app that kept it, and how long that had run by then.
  final String? run;
  final Duration? ran;

  Map<String, Object?> toJson() => {
    'at': at.toIso8601String(),
    'worked': worked.inMilliseconds,
    if (stretch != 0) 'stretch': stretch,
    if (run != null) 'run': run,
    if (ran != null) 'ran': ran!.inMilliseconds,
  };
}

/// One run of the app: its name, how long it has run, and the time of day.
final class RunningClock {
  RunningClock({required this.run, required this.ran, required this.now});

  static final app = () {
    final timer = Stopwatch()..start();
    final random = Random.secure();
    return RunningClock(
      run: [
        for (var i = 0; i < 8; i++) random.nextInt(16).toRadixString(16),
      ].join(),
      ran: () => timer.elapsed,
      now: () => DateTime.now().toUtc(),
    );
  }();

  final String run;
  final Duration Function() ran;
  final DateTime Function() now;

  /// The age of a version kept at [time] by this clock after [last], itself
  /// one of [aged].
  VersionAge after(BackupVersion? last, DateTime time) {
    final ran = this.ran();
    final before = last?.age;
    final since = before?.run == run ? before?.ran : null;
    if (last == null || before == null || since == null) {
      final age = _next(last, time);
      return VersionAge(
        at: age.at,
        worked: age.worked,
        stretch: age.stretch,
        run: run,
        ran: ran,
      );
    }
    final passed = ran > since ? ran - since : Duration.zero;
    return VersionAge(
      at: before.at.add(passed),
      worked: before.worked + passed,
      stretch: before.stretch,
      run: run,
      ran: ran,
    );
  }
}

/// [versions], oldest first, each with an age: its own, or for one kept
/// before ages were, what the clock's times support. None is older than the
/// one before it.
List<BackupVersion> aged(List<BackupVersion> versions) {
  final all = <BackupVersion>[];
  for (final version in versions) {
    final last = all.lastOrNull;
    final own = version.age;
    all.add(
      version.withAge(
        own == null ? _next(last, version.time) : _notBefore(last?.age, own),
      ),
    );
  }
  return all;
}

VersionAge _notBefore(VersionAge? before, VersionAge own) => before == null
    ? own
    : VersionAge(
        at: own.at.isBefore(before.at) ? before.at : own.at,
        worked: own.worked < before.worked ? before.worked : own.worked,
        stretch: max(own.stretch, before.stretch),
        run: own.run,
        ran: own.ran,
      );

/// The age of a version kept at [time] after [last], when only the clock can
/// say how long passed.
VersionAge _next(BackupVersion? last, DateTime time) {
  final before = last?.age;
  if (last == null || before == null) {
    return VersionAge(at: time, worked: Duration.zero);
  }
  final passed = time.difference(last.time);
  final believed = !passed.isNegative && passed <= longestBelieved;
  return VersionAge(
    at: believed ? before.at.add(passed) : before.at,
    worked: before.worked,
    stretch: believed ? before.stretch : before.stretch + 1,
  );
}
