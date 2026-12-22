// Which kept versions stay, over random timelines: the policy as a plain
// function, and the folder of versions it is carried out on.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:chess_auto_prep/storage/backups.dart';
import 'package:chess_auto_prep/storage/version_age.dart';
import 'package:chess_auto_prep/storage/version_thinning.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/gen/command_gen.dart';
import '../support/props.dart';

/// One save: how long after the one before, whether the app was closed
/// meanwhile, how far the computer's clock was moved in that time, how large
/// the text is, which, and whether undo can put it back.
typedef _Save = ({
  Duration after,
  bool closed,
  Duration jump,
  int size,
  int text,
  bool reached,
});

/// How the pauses between saves run, from typing to leaving a file alone.
const _pauses = [
  (1, 5),
  (1, 5),
  (5, 120),
  (5, 120),
  (120, 3600),
  (3600, 86400),
  (86400, 40 * 86400),
];

/// Clocks years out, and by less than a run of the app can notice.
const _jumps = [400, 800, 400, 800, -400, -800, 3, -3];

_Save _but(_Save s, {Duration? jump, int? size, bool? closed, bool? reached}) =>
    (
      after: s.after,
      closed: closed ?? s.closed,
      jump: jump ?? s.jump,
      size: size ?? s.size,
      text: s.text,
      reached: reached ?? s.reached,
    );

Generator<_Save> _saves(int largest) => Generator(
  (r) {
    final (lo, hi) = r.pick(_pauses);
    final closed = hi > 3600 ? r.chance(80) : r.chance(4);
    return (
      after: Duration(seconds: r.between(lo, hi)),
      closed: closed,
      jump: Duration(days: r.chance(closed ? 25 : 5) ? r.pick(_jumps) : 0),
      // A few large ones, so that some lists pass the limit and most do not.
      size: r.between(1, r.chance(12) ? largest : min(largest, 20000)),
      text: r.nextInt(60),
      reached: r.chance(30),
    );
  },
  shrinker: (save) sync* {
    if (save.jump != Duration.zero) yield _but(save, jump: Duration.zero);
    if (save.closed) yield _but(save, closed: false);
    if (save.size > 1) yield _but(save, size: 1);
    if (save.reached) yield _but(save, reached: false);
  },
);

final _start = DateTime.utc(2026, 1, 1, 9);

String _hash(int text) => sha256.convert([text]).toString();

/// A kept version, and when that really was: by a clock never wrong, and by
/// how long the app had run in all.
typedef _Kept = ({BackupVersion version, Duration real, Duration run});

/// [saves] as the app keeps them, one run of it after another; the first
/// [undated] by a version of it that knew only the clock.
List<_Kept> _timeline(List<_Save> saves, {int undated = 0}) {
  final kept = <_Kept>[];
  var clock = _start;
  var real = Duration.zero;
  var run = Duration.zero;
  var began = Duration.zero;
  var runs = 0;
  for (final (at, save) in saves.indexed) {
    clock = clock.add(save.after + save.jump);
    real += save.after;
    run += save.closed ? Duration.zero : save.after;
    if (save.closed) {
      runs++;
      began = run;
    }
    final now = RunningClock(
      run: 'run $runs',
      ran: () => run - began,
      now: () => clock,
    );
    final last = kept.lastOrNull?.version;
    final version = BackupVersion(
      file: 'v$at.pgn',
      time: clock,
      size: save.size,
      hash: _hash(save.text),
    );
    kept.add((
      version: at < undated
          ? aged([?last, version]).last
          : version.withAge(now.after(last, clock)),
      real: real,
      run: run,
    ));
  }
  return kept;
}

Set<String> _reach(List<_Save> saves) => {
  for (final save in saves)
    if (save.reached) _hash(save.text),
};

/// Everything the policy promises about [kept], what is left of [all]. A
/// clock moved by days while the app was closed, last before the version at
/// [unnoticed], is not seen; for those before it only the running time holds.
void _expectLaws(
  List<_Kept> all,
  List<_Kept> kept, {
  required Set<String> reach,
  required int unnoticed,
}) {
  final files = {for (final k in kept) k.version.file};
  if (all.isEmpty) return expect(kept, isEmpty);
  final newest = all.last;
  bool recent(_Kept k) => newest.run - k.run < everythingFor;
  final byTime = [for (final k in all) k.version.time]..sort();
  expect(files, contains(all.first.version.file), reason: 'the oldest');
  expect(files, contains(newest.version.file), reason: 'the newest');
  expect(kept.map((k) => k.version.time), contains(byTime.first));
  expect(kept.map((k) => k.version.time), contains(byTime.last));
  final hashes = {for (final k in all) k.version.hash};
  for (final hash in reach.intersection(hashes)) {
    expect(kept.map((k) => k.version.hash), contains(hash), reason: 'undo');
  }
  final fits =
      all.fold(0, (sum, k) => sum + k.version.size) <= olderVersionBytes;
  for (final (at, gone) in all.indexed) {
    if (files.contains(gone.version.file)) continue;
    expect(recent(gone), isFalse, reason: '${gone.version.file} is recent');
    if (!fits || at < unnoticed) continue;
    final apart = spacingAt(newest.real - gone.real);
    expect(
      all
          .skip(at + 1)
          .any(
            (k) => files.contains(k.version.file) && k.real - gone.real < apart,
          ),
      isTrue,
      reason: 'nothing within $apart after ${gone.version.file}',
    );
  }
  // Outside the ends and what undo can put back, thinning does thin: of
  // three in one run, no more than two lie within a quarter of an hour.
  final ends = {
    all.first.version.time,
    newest.version.time,
    byTime.first,
    byTime.last,
  };
  final spare = [
    for (final k in kept)
      if (!ends.contains(k.version.time) && !reach.contains(k.version.hash)) k,
  ];
  for (var i = 2; i < spare.length; i++) {
    final (first, last) = (spare[i - 2], spare[i]);
    if (first.version.age!.run != last.version.age!.run) continue;
    if (newest.version.age!.worked - last.version.age!.worked < everythingFor) {
      continue;
    }
    expect(
      last.real - first.real,
      greaterThanOrEqualTo(const Duration(minutes: 15)),
      reason: 'three kept up to ${last.version.file}',
    );
  }
  expect(
    spare
        .where(
          (k) =>
              newest.version.age!.worked - k.version.age!.worked >=
              everythingFor,
        )
        .fold(0, (sum, k) => sum + k.version.size),
    lessThanOrEqualTo(olderVersionBytes),
  );
}

List<BackupVersion> _thin(List<BackupVersion> versions, Set<String> reach) {
  final drop = versionsToDrop(versions, reach: reach);
  return [
    for (final (at, version) in versions.indexed)
      if (!drop.contains(at)) version,
  ];
}

/// What may be wrong in a folder of versions, by the place it is wrong at.
enum _Damage { none, missing, changed, linked, twice, outside, stray }

typedef _Folder = ({List<_Save> saves, List<_Damage> damage, int stop});

final _folders = Generator<_Folder>(
  (r) => (
    saves: commandLists(_saves(40), max: 60).sample(r),
    damage: [
      for (var i = 0; i < 60; i++)
        r.chance(12) ? r.pick(_Damage.values) : _Damage.none,
    ],
    stop: r.nextInt(30),
  ),
  shrinker: (folder) sync* {
    for (final saves in commandLists(_saves(40)).shrink(folder.saves)) {
      yield (saves: saves, damage: folder.damage, stop: folder.stop);
    }
    for (final (at, damage) in folder.damage.indexed) {
      if (damage == _Damage.none) continue;
      yield (
        saves: folder.saves,
        damage: [...folder.damage]..[at] = _Damage.none,
        stop: folder.stop,
      );
    }
    if (folder.stop > 0) {
      yield (saves: folder.saves, damage: folder.damage, stop: 0);
    }
  },
);

void main() {
  forAll<List<_Save>>(
    'what is kept: the ends, the last two hours the app ran, what undo '
    'reaches, no wider apart than its age allows, and the same however often '
    'it is asked, whatever the clock did',
    commandLists(_saves(8 * 1024 * 1024), max: 150),
    (saves) {
      final reach = _reach(saves);
      final unnoticed = saves.lastIndexWhere(
        (s) => s.closed && s.jump.inDays.abs() == 3,
      );
      // Then one more save, after the app was left running for a while.
      for (final wait in const [0, 1, 30, 400]) {
        final all = _timeline([
          ...saves,
          (
            after: Duration(days: wait, seconds: 1),
            closed: false,
            jump: Duration.zero,
            size: 1,
            text: 60,
            reached: false,
          ),
        ]);
        final versions = [for (final k in all) k.version];
        final once = _thin(versions, reach);
        final files = {for (final v in once) v.file};
        _expectLaws(
          all,
          [
            for (final k in all)
              if (files.contains(k.version.file)) k,
          ],
          reach: reach,
          unnoticed: unnoticed,
        );
        expect(_thin(once, reach), once, reason: 'again changes nothing');
        if (versions.fold(0, (sum, v) => sum + v.size) > olderVersionBytes) {
          continue;
        }
        // As it goes in the app: a save, then perhaps a thinning.
        var kept = <BackupVersion>[];
        for (final (at, version) in versions.indexed) {
          kept.add(version);
          if (at % 7 == 3) kept = _thin(kept, const {});
        }
        expect(
          [for (final v in _thin(kept, const {})) v.file],
          [for (final v in _thin(versions, const {})) v.file],
          reason: 'thinning on the way as well comes to the same',
        );
      }
    },
    runs: 150,
    // One period held versions on both sides of the 30 days.
    regressionSeeds: const [194],
  );

  forAllAsync<_Folder>(
    'a folder is thinned as the policy says, whatever else is in it and '
    'wherever a thinning stopped',
    _folders,
    (folder) async {
      final root = await Directory.systemTemp.createTemp('thinning-');
      try {
        await _checkFolder(root, folder);
      } finally {
        await root.delete(recursive: true);
      }
    },
    runs: 60,
    timeout: const Timeout(Duration(minutes: 30)),
  );
}

Future<void> _checkFolder(Directory root, _Folder folder) async {
  final archive = BackupArchive(root);
  const id = '0123456789abcdef';
  final at = Directory(p.join(root.path, id))..createSync();
  final versions = [
    for (final k in _timeline(folder.saves, undated: folder.stop)) k.version,
  ];
  final elsewhere = File(p.join(root.path, 'elsewhere.pgn'))
    ..writeAsStringSync('mine');
  // Files thinning must leave as they are, by name.
  final strays = <String>{'notes.txt', 'unlisted.pgn', '.index.json.v2-tmp'};
  for (final name in strays) {
    File(p.join(at.path, name)).writeAsStringSync('stray');
  }
  final entries = <Map<String, Object?>>[];
  final places = <int>[];
  final untouched = <String>{};
  final gone = <String>{};
  for (final (i, version) in versions.indexed) {
    final path = p.join(at.path, version.file);
    final entry = {...version.toJson(), 'future': i};
    // Listed before ages were kept.
    if (i < folder.stop) entry.remove('age');
    entries.add(entry);
    switch (folder.damage[i]) {
      case _Damage.missing:
        gone.add(version.file);
        continue;
      case _Damage.changed:
        File(path).writeAsStringSync('x' * (version.size + 1));
        untouched.add(version.file);
        continue;
      case _Damage.linked:
        Link(path).createSync(elsewhere.path);
        untouched.add(version.file);
        continue;
      case _Damage.twice:
        entries.add(entry);
      case _Damage.outside:
        entries.add({...entry, 'file': '../elsewhere.pgn'});
      case _Damage.stray:
        File('$path.bak').writeAsStringSync('stray');
        strays.add('${version.file}.bak');
      case _Damage.none:
    }
    File(path).writeAsStringSync('x' * version.size);
    places.add(i);
  }
  File(p.join(at.path, 'index.json')).writeAsStringSync(
    jsonEncode({'path': '/x.pgn', 'later': true, 'versions': entries}),
  );
  final whole = [for (final at in places) versions[at]];
  final wanted = [for (final v in _thin(whole, const {})) v.file];

  // A thinning that stopped after some of its deletions, before the list.
  final dropping = [
    for (final version in whole)
      if (!wanted.contains(version.file)) version.file,
  ];
  for (final name in dropping.take(folder.stop)) {
    File(p.join(at.path, name)).deleteSync();
  }

  for (var again = 0; again < 2; again++) {
    await archive.thin(id);
    _checkLeft(
      at,
      entries: entries.length,
      wanted: whole.isEmpty ? null : {...wanted, ...untouched},
      strays: strays,
    );
    expect(elsewhere.readAsStringSync(), 'mine');
  }
}

/// The list and the folder [at] both hold exactly [wanted], and every stray
/// file is there. Null when no copy was whole: the list then stays as it was,
/// with its [entries].
void _checkLeft(
  Directory at, {
  required int entries,
  required Set<String>? wanted,
  required Set<String> strays,
}) {
  final json =
      jsonDecode(File(p.join(at.path, 'index.json')).readAsStringSync())
          as Map<String, Object?>;
  expect(json['later'], isTrue);
  final listed = [
    for (final entry in json['versions']! as List)
      (entry as Map<String, Object?>)['file']! as String,
  ];
  if (wanted == null) {
    expect(listed, hasLength(entries));
    return;
  }
  expect(
    listed.where((f) => f != '../elsewhere.pgn').toSet(),
    wanted,
    reason: 'the list names what is there',
  );
  for (final entry in json['versions']! as List) {
    expect((entry as Map)['future'], isNotNull);
  }
  expect(
    {
      for (final entry in at.listSync(followLinks: false))
        p.basename(entry.path),
    },
    {...wanted, ...strays.where((s) => s != '.index.json.v2-tmp'), 'index.json'}
      ..addAll([
        if (File(p.join(at.path, '.index.json.v2-tmp')).existsSync())
          '.index.json.v2-tmp',
      ]),
  );
}
