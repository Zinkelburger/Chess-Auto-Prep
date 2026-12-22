// Which kept versions stay, over random timelines: the policy as a plain
// function, and the folder of versions it is carried out on.
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/storage/backups.dart';
import 'package:chess_auto_prep/storage/version_thinning.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/gen/command_gen.dart';
import '../support/props.dart';

/// One save: how long after the one before (negative when the clock was set
/// back), how large, which text, and whether this session made it.
typedef _Save = ({Duration after, int size, int text, bool session});

/// How the pauses between saves run, from typing to leaving a file alone.
const _pauses = [
  (1, 5),
  (1, 5),
  (5, 120),
  (120, 3600),
  (3600, 86400),
  (86400, 40 * 86400),
];

Generator<_Save> _saves(int largest) => Generator(
  (r) {
    final (lo, hi) = r.pick(_pauses);
    final seconds = r.between(lo, hi);
    return (
      after: Duration(seconds: r.chance(4) ? -seconds : seconds),
      size: r.between(1, largest),
      text: r.nextInt(60),
      session: r.chance(30),
    );
  },
  shrinker: (save) sync* {
    if (save.size > 1) {
      yield (
        after: save.after,
        size: 1,
        text: save.text,
        session: save.session,
      );
    }
    if (save.session) {
      yield (
        after: save.after,
        size: save.size,
        text: save.text,
        session: false,
      );
    }
  },
);

final _start = DateTime.utc(2026, 1, 1, 9);

String _hash(int text) => sha256.convert([text]).toString();

List<BackupVersion> _timeline(List<_Save> saves) {
  final versions = <BackupVersion>[];
  var time = _start;
  for (final (at, save) in saves.indexed) {
    time = time.add(save.after);
    versions.add(
      BackupVersion(
        file: 'v$at.pgn',
        time: time,
        size: save.size,
        hash: _hash(save.text),
      ),
    );
  }
  return versions;
}

Set<String> _session(List<_Save> saves) => {
  for (final save in saves)
    if (save.session) _hash(save.text),
};

/// Everything the policy promises about [kept], what is left of [all].
void _expectLaws(
  List<BackupVersion> all,
  List<BackupVersion> kept, {
  required DateTime now,
  required Set<String> session,
}) {
  final files = {for (final version in kept) version.file};
  bool recent(BackupVersion v) => now.difference(v.time) < everythingFor;
  if (all.isEmpty) return expect(kept, isEmpty);
  final byTime = [...all]..sort((a, b) => a.time.compareTo(b.time));
  expect(files, contains(all.first.file), reason: 'the oldest');
  expect(files, contains(all.last.file), reason: 'the newest');
  expect(kept.map((v) => v.time), contains(byTime.first.time));
  expect(kept.map((v) => v.time), contains(byTime.last.time));
  final texts = <String>{};
  for (final version in all.reversed) {
    if (texts.length < sessionVersions) texts.add(version.hash);
  }
  for (final hash in texts.intersection(session)) {
    expect(kept.map((v) => v.hash), contains(hash), reason: 'undo needs it');
  }
  final fits = all.fold(0, (sum, v) => sum + v.size) <= olderVersionBytes;
  for (final version in all) {
    if (files.contains(version.file)) continue;
    expect(recent(version), isFalse, reason: '${version.file} is recent');
    if (!fits) continue;
    final apart = spacingAt(now.difference(version.time));
    expect(
      kept.any(
        (k) =>
            !k.time.isBefore(version.time) &&
            k.time.difference(version.time) < apart,
      ),
      isTrue,
      reason: 'nothing within $apart after ${version.file}',
    );
  }
  // What may go is within its limit: all but the recent, the two ends by
  // place and time, and the session's texts.
  final older = kept.where((v) => !recent(v) && !session.contains(v.hash));
  final ends = {all.first.file, all.last.file};
  final bytes = older
      .where(
        (v) =>
            !ends.contains(v.file) &&
            v.time != byTime.first.time &&
            v.time != byTime.last.time,
      )
      .fold(0, (sum, v) => sum + v.size);
  expect(bytes, lessThanOrEqualTo(olderVersionBytes));
}

List<BackupVersion> _thin(
  List<BackupVersion> versions,
  DateTime now,
  Set<String> session,
) {
  final drop = versionsToDrop(versions, now: now, session: session);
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
    'what is kept: the ends, the recent, the session, no wider apart than '
    'its age allows, and the same however often it is asked',
    commandLists(_saves(8 * 1024 * 1024), max: 150),
    (saves) {
      final session = _session(saves);
      // As it goes in the app: a save, then perhaps a thinning.
      final all = _timeline(saves);
      var kept = <BackupVersion>[];
      for (final (at, version) in all.indexed) {
        kept.add(version);
        if (at % 7 == 3) kept = _thin(kept, version.time, const {});
      }
      final ends = [for (final v in all) v.time]..sort();
      for (final wait in const [0, 1, 30, 400]) {
        final now = ends.last.add(Duration(days: wait));
        final once = _thin(all, now, session);
        _expectLaws(all, once, now: now, session: session);
        expect(
          _thin(once, now, session),
          once,
          reason: 'again changes nothing',
        );
        final bytes = all.fold(0, (sum, v) => sum + v.size);
        if (bytes <= olderVersionBytes && ends.last == all.last.time) {
          expect(
            [for (final v in _thin(kept, now, const {})) v.file],
            [for (final v in _thin(all, now, const {})) v.file],
            reason: 'thinning on the way as well comes to the same',
          );
        }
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
  final versions = _timeline(folder.saves);
  final elsewhere = File(p.join(root.path, 'elsewhere.pgn'))
    ..writeAsStringSync('mine');
  // Files thinning must leave as they are, by name.
  final strays = <String>{'notes.txt', 'unlisted.pgn', '.index.json.v2-tmp'};
  for (final name in strays) {
    File(p.join(at.path, name)).writeAsStringSync('stray');
  }
  final entries = <Map<String, Object?>>[];
  final whole = <BackupVersion>[];
  final untouched = <String>{};
  final gone = <String>{};
  for (final (i, version) in versions.indexed) {
    final path = p.join(at.path, version.file);
    final entry = {...version.toJson(), 'future': i};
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
    whole.add(version);
  }
  File(p.join(at.path, 'index.json')).writeAsStringSync(
    jsonEncode({'path': '/x.pgn', 'later': true, 'versions': entries}),
  );
  final now = versions.last.time.add(Duration(days: folder.stop % 3 * 20));
  final wanted = [for (final v in _thin(whole, now, const {})) v.file];

  // A thinning that stopped after some of its deletions, before the list.
  final dropping = [
    for (final version in whole)
      if (!wanted.contains(version.file)) version.file,
  ];
  for (final name in dropping.take(folder.stop)) {
    File(p.join(at.path, name)).deleteSync();
  }

  for (var again = 0; again < 2; again++) {
    await archive.thin(id, now: now);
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
