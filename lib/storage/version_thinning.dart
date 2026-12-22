/// Which kept versions of a document stay as they age.
///
/// Every save keeps the version it replaces, and an autosave comes a second
/// after typing rests, so a day of work leaves hundreds of whole copies. As
/// they age they thin out, each period keeping its newest: everything from
/// the last [everythingFor], then one every quarter of an hour for a day,
/// one an hour for a week, one a day for thirty days, and one a week after
/// that. A document whose older versions still take more than
/// [olderVersionBytes] keeps them further apart.
///
/// Always kept, whatever their age or size: the oldest version, the newest,
/// and the last [sessionVersions] different texts replaced since the app
/// started, which are what undo and redo put back.
///
/// Periods are counted from a fixed moment, not from now, each longer one
/// holds whole shorter ones, and a version goes only for a newer one in its
/// own period, however old that one is. So the version kept for a week was
/// kept for its day before, and thinning often, seldom or twice comes to the
/// same.
library;

import 'backups.dart' show BackupVersion;

/// How long every version is kept.
const everythingFor = Duration(hours: 2);

/// The most that versions past [everythingFor] may take for one document.
const olderVersionBytes = 100 * 1024 * 1024;

/// How many of this session's texts stay however old they are: more than
/// undo and redo reach.
const sessionVersions = 40;

/// How far apart versions are kept, up to each age.
const _spacings = [
  (upTo: Duration(days: 1), apart: Duration(minutes: 15)),
  (upTo: Duration(days: 7), apart: Duration(hours: 1)),
  (upTo: Duration(days: 30), apart: Duration(days: 1)),
  (upTo: null, apart: Duration(days: 7)),
];

/// How far apart versions of [age] are kept, when size does not matter.
Duration spacingAt(Duration age) => _spacings[_spacingOf(age)].apart;

int _spacingOf(Duration age) =>
    _spacings.indexWhere((s) => s.upTo == null || age < s.upTo!);

/// The places in [versions], oldest first as the index lists them, of those
/// no longer kept at [now]. [session] holds the hashes this process put
/// there.
Set<int> versionsToDrop(
  List<BackupVersion> versions, {
  required DateTime now,
  Set<String> session = const {},
  int olderBytes = olderVersionBytes,
}) {
  if (versions.length < 3) return const {};
  final always = _always(versions, session);
  final older = [
    for (final (at, version) in versions.indexed)
      // One dated ahead of the clock counts as new.
      if (!always.contains(at) && now.difference(version.time) >= everythingFor)
        at,
  ];
  // Twice as far apart each time until what is left fits.
  for (var wider = 0; wider < 20; wider++) {
    final kept = _oneEach(versions, older, now, 1 << wider);
    final bytes = kept.fold(0, (sum, at) => sum + versions[at].size);
    if (bytes <= olderBytes) return older.toSet().difference(kept);
  }
  return older.toSet();
}

/// Those of [older] with no newer version in their period, periods being
/// [times] as long as their usual.
Set<int> _oneEach(
  List<BackupVersion> versions,
  List<int> older,
  DateTime now,
  int times,
) {
  final newest = <(int, int), int>{};
  (int, int) period(int at, int spacing) => (
    spacing,
    (versions[at].time.microsecondsSinceEpoch /
            (_spacings[spacing].apart.inMicroseconds * times))
        .floor(),
  );
  for (var at = 0; at < versions.length; at++) {
    for (var spacing = 0; spacing < _spacings.length; spacing++) {
      final other = newest[period(at, spacing)];
      if (other == null || !versions[at].time.isBefore(versions[other].time)) {
        newest[period(at, spacing)] = at;
      }
    }
  }
  return {
    for (final at in older)
      if (newest[period(at, _spacingOf(now.difference(versions[at].time)))] ==
          at)
        at,
  };
}

/// The ends of the list, by place and, where a clock was set back, by time;
/// and the newest copy of each of the session's last texts.
Set<int> _always(List<BackupVersion> versions, Set<String> session) {
  var earliest = 0;
  var latest = 0;
  for (final (at, version) in versions.indexed) {
    if (version.time.isBefore(versions[earliest].time)) earliest = at;
    if (!version.time.isBefore(versions[latest].time)) latest = at;
  }
  final recent = <String, int>{};
  for (var at = versions.length - 1; at >= 0; at--) {
    if (recent.length == sessionVersions) break;
    recent.putIfAbsent(versions[at].hash, () => at);
  }
  return {
    0,
    versions.length - 1,
    earliest,
    latest,
    for (final MapEntry(key: hash, value: at) in recent.entries)
      if (session.contains(hash)) at,
  };
}
