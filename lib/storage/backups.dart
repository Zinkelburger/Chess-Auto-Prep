import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../diagnostics/log.dart';
import 'atomic_write.dart';
import 'backup_relocation.dart';
import 'directory_entries.dart';
import 'recovery_files.dart';
import 'undo_reach.dart';
import 'version_age.dart';
import 'version_thinning.dart';

/// Every version the store replaces, kept where a mistake in Documents cannot
/// reach it: `<support>/backups/<document id>/`, one plain copy per version
/// named by its commit time and content hash, plus an `index.json` listing
/// them oldest first.
///
/// Versions follow the document's identity rather than its name, so a rename
/// or move made through the store carries the history with it
/// ([BackupRelocation]). A rename made by another program starts a new
/// history; the old one stays under the old id, and is offered as a deleted
/// chapter if a later move needs that id.
///
/// Versions thin out as they age (`version_thinning.dart`): a save notes
/// when some are past keeping, and its store deletes them afterwards
/// ([takeDue], [thin]). Restoration creates a separate copy for review.
final class BackupArchive {
  BackupArchive(this.root, {RunningClock? clock})
    : _clock = clock ?? RunningClock.app;

  static const _betweenThinnings = Duration(minutes: 10);

  final _due = <String>{};
  final _thinned = <String, Duration>{};
  final RunningClock _clock;

  /// The `backups` directory under Support.
  final Directory root;

  Future<List<BackupVersion>> versions(String id) async =>
      List.unmodifiable((await _readIndex(folderFor(id))).versions.reversed);

  Future<List<int>> readVersion(String id, BackupVersion requested) async {
    final versions = (await _readIndex(folderFor(id))).versions;
    final kept = versions
        .where((v) => v.file == requested.file && v.hash == requested.hash)
        .firstOrNull;
    if (kept == null) {
      throw const FileSystemException(
        'This version is no longer in the archive.',
      );
    }
    final file = File(p.join(folderFor(id).path, kept.file));
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException('This version is not a regular file.');
    }
    final bytes = await file.readAsBytes();
    if (sha256.convert(bytes).toString() != kept.hash) {
      throw const FormatException('The backup checksum does not match.');
    }
    return bytes;
  }

  /// The documents whose last save left versions past keeping, once each;
  /// one document at most every [_betweenThinnings].
  List<String> takeDue() {
    final due = _due.toList();
    _due.clear();
    return due;
  }

  /// Notes that [id] is due when [versions], as just recorded, hold any that
  /// age has thinned out ([versionsToDrop]).
  void _noteDue(String id, List<BackupVersion> versions) {
    final now = _clock.ran();
    final last = _thinned[id];
    if (last != null && now - last < _betweenThinnings) return;
    // Most saves leave none, whatever undo can reach.
    if (versionsToDrop(versions).isEmpty ||
        versionsToDrop(versions, reach: UndoReach.hashes).isEmpty) {
      return;
    }
    _thinned[id] = now;
    _due.add(id);
  }

  /// Deletes the versions of [id] that [versionsToDrop] names, on
  /// another isolate, and answers how many. The caller holds the Documents
  /// lock, as a save does, so no other copy of the app thins, saves or moves
  /// this history meanwhile.
  ///
  /// Only listed versions whose copies are still as they were kept are
  /// deleted; every other file in the folder stays. The files go before the
  /// list is written, so a stop between the two leaves entries without
  /// files, which the next thinning takes off the list.
  Future<int> thin(String id) async {
    final (:deleted, :failed) = await _thinElsewhere(
      folderFor(id).path,
      UndoReach.hashes,
    );
    if (failed != null) log.w('delete a version thinned out of $id', failed);
    return deleted;
  }

  /// What a move from [fromId] to [toId] does to kept versions; the move's
  /// journal records it so a restarted move does the same.
  BackupMove planMove({
    required String fromId,
    required String toId,
    required String documentPath,
    required String operationId,
  }) => BackupMove(
    operationId: operationId,
    rootPath: p.normalize(p.absolute(root.path)),
    fromId: fromId,
    toId: toId,
    documentPath: documentPath,
  );

  /// Puts the versions kept under [fromId] beside the newer ones [toId]
  /// already holds for the same document, and lists both there.
  ///
  /// A version keeps its name, which its commit time and hash make unique.
  /// The old list is removed only after [toId] lists every version, so a
  /// stop half way repeats the same merge. Anything left behind that is not a
  /// listed version is set aside whole, so a new document at the old path
  /// starts afresh.
  Future<void> merge({
    required String fromId,
    required String toId,
    required String documentPath,
    required String operationId,
    required Future<void> Function(String from, String to) move,
  }) async {
    final from = folderFor(fromId);
    final to = folderFor(toId);
    final older = await _readIndex(from);
    final newer = await _readIndex(to);
    final entries = <(BackupVersion, Object?)>[
      for (var i = 0; i < newer.versions.length; i++)
        (newer.versions[i], (newer.data['versions']! as List)[i]),
    ];
    final listed = {for (final (version, _) in entries) version.file};
    for (var i = 0; i < older.versions.length; i++) {
      final version = older.versions[i];
      final source = p.join(from.path, version.file);
      final target = p.join(to.path, version.file);
      if (await FileSystemEntity.type(source, followLinks: false) ==
              FileSystemEntityType.file &&
          await FileSystemEntity.type(target, followLinks: false) ==
              FileSystemEntityType.notFound) {
        await move(source, target);
      }
      if (listed.add(version.file)) {
        entries.add((version, (older.data['versions']! as List)[i]));
      }
    }
    entries.sort((a, b) => _byTimeThenName(a.$1, b.$1));
    await replaceFile(
      p.join(to.path, _indexName),
      utf8.encode(
        jsonEncode({
          ...newer.data,
          'path': documentPath,
          'versions': [
            for (final (_, raw) in entries)
              // An age is measured from the version before, and two lists put
              // in one order have others before them.
              if (newer.versions.isEmpty || older.versions.isEmpty)
                raw
              else
                {...raw! as Map<String, Object?>}..remove(_ageKey),
          ],
        }),
      ),
    );
    final index = File(p.join(from.path, _indexName));
    if (await index.exists()) await index.delete();
    try {
      await from.delete();
    } on FileSystemException {
      final aside = '${from.path}.superseded-$operationId';
      await move(from.path, aside);
      log.w('set aside what was left of merged kept versions at $aside');
    }
  }

  /// The newest version kept for [id] and its bytes, or null when none can
  /// be read.
  Future<({BackupVersion version, List<int> bytes})?> newest(String id) async {
    try {
      final folder = folderFor(id);
      final index = await _readIndex(folder);
      for (final version in index.versions.reversed) {
        final file = File(p.join(folder.path, version.file));
        if (!await file.exists()) continue;
        return (version: version, bytes: await file.readAsBytes());
      }
    } on Object catch (error) {
      log.w('read the newest kept version of $id', error);
    }
    return null;
  }

  /// Where the versions of the document with [id] are kept, for telling
  /// someone where to find them.
  Directory folderFor(String id) => Directory(p.join(root.path, id));

  /// When the document with [id] has a version whose bytes hash to [hash],
  /// what is known about it; null when it has none.
  ///
  /// It is how a restore proves it is putting back something this store kept
  /// rather than bytes a caller made up: nothing else compares what a
  /// restore writes against anything.
  Future<BackupVersion?> versionWithHash(String id, String hash) async {
    try {
      final index = await _readIndex(folderFor(id));
      return index.versions.where((version) => version.hash == hash).lastOrNull;
    } on Object catch (error) {
      log.e('look for a kept version of $id', error);
      return null;
    }
  }

  /// Records [bytes] as the newest version of the document with [id], unless
  /// they are already the newest one recorded.
  ///
  /// The caller records what it is about to replace *before* replacing it, and
  /// abandons the write on [BackupFailed]: a version that could not be kept is
  /// a reason not to overwrite it.
  Future<BackupOutcome> record({
    required String id,
    required String documentPath,
    required List<int> bytes,
    required String hash,
  }) async {
    final folder = folderFor(id);
    try {
      // Until an index is kept the folder may be new, or left unflushed by a
      // record that stopped: a version file's own flush does not persist the
      // folder naming it, and that version is the only copy of what the save
      // replaces.
      final fresh =
          await FileSystemEntity.type(
            p.join(folder.path, _indexName),
            followLinks: false,
          ) ==
          FileSystemEntityType.notFound;
      final boundary = fresh ? recoveryMetadataBoundary(folder) : null;
      await folder.create(recursive: true);
      if (boundary != null) {
        await flushRecoveryAncestry(folder.parent.path, through: boundary);
      }
      final index = await _readIndex(folder);
      final versions = aged(index.versions);
      final last = versions.lastOrNull;
      if (last != null &&
          last.hash == hash &&
          p.basename(last.file) == last.file) {
        // The index alone does not prove the copy is there: a file manager
        // may have moved it back over the document.
        final copy = File(p.join(folder.path, last.file));
        final holds = await _copyHolds(copy, hash);
        if (holds == true) {
          // An earlier attempt may have stopped before its folder flush.
          await flushRecoveryDirectory(folder.path);
          return const BackupSkipped();
        }
        if (holds == null && _isVersion(last.file)) {
          await discardLeftoverStage(copy.path);
          await createFileExclusively(copy.path, bytes);
          return const BackupRecorded();
        }
        // A copy changed since it was kept: these bytes become a new version.
      }
      final time = _clock.now();
      final name = '${_stamp(time)}-${hash.substring(0, 8)}$_versionSuffix';
      // Through the atomic writer, like every other file this app publishes:
      // these bytes are the only copy of what the save is about to replace,
      // and a machine that stops half way through writing them must leave
      // either nothing under that name or the whole version.
      await replaceFile(p.join(folder.path, name), bytes);
      final version = BackupVersion(
        file: name,
        time: time,
        size: bytes.length,
        hash: hash,
        age: _clock.after(versions.lastOrNull, time),
      );
      await _writeIndex(folder, documentPath, index, [...versions, version]);
      _noteDue(id, [...versions, version]);
      return const BackupRecorded();
    } on Object catch (error) {
      log.e('record the previous version of $documentPath', error);
      return BackupFailed('$error');
    }
  }

  /// Whether [copy] holds bytes hashing to [hash]; null when it is gone. One
  /// that cannot be read answers false, so the save keeps a new version
  /// rather than being refused for good.
  Future<bool?> _copyHolds(File copy, String hash) async {
    try {
      return sha256.convert(await copy.readAsBytes()).toString() == hash;
    } on PathNotFoundException {
      return null;
    } on FileSystemException catch (error) {
      log.w('read the kept version ${copy.path}', error);
      return false;
    }
  }

  /// The versions listed for [folder], repairing an index that is gone or
  /// that nothing can read.
  ///
  /// An index is a list of files that are on the disk anyway, so it can be
  /// written again from them. Letting a truncated one stand would instead
  /// fail every later save and delete of that document, for good.
  Future<_BackupIndex> _readIndex(Directory folder) async {
    final kind = await FileSystemEntity.type(folder.path, followLinks: false);
    if (kind == FileSystemEntityType.notFound) {
      return _BackupIndex.rebuilt(const []);
    }
    if (kind != FileSystemEntityType.directory) {
      throw const FileSystemException('The backup archive is not a directory.');
    }
    final file = File(p.join(folder.path, _indexName));
    try {
      if (!await file.exists()) {
        return _BackupIndex.rebuilt(await _rebuilt(folder));
      }
      // Decoded here rather than by `readAsString`, which reports bytes
      // that are not UTF-8 as a [FileSystemException] and so would skip
      // the repair below.
      return _listed(utf8.decode(await file.readAsBytes()));
    } on FormatException catch (error) {
      log.e('read the kept versions in ${folder.path}', error);
      await _putAside(file);
      return _BackupIndex.rebuilt(await _rebuilt(folder));
    }
  }

  /// What the version files in [folder] say, oldest first.
  ///
  /// The order is by commit time and then by file name, so it is total: two
  /// versions committed in the same millisecond would otherwise come back in
  /// whatever order the directory listed them, and the newest of them decides
  /// what a save compares against and what a restore offers first.
  ///
  /// A version file whose bytes cannot be read is **left out of the index**,
  /// and logged. It stays on the disk, where it can still be recovered by
  /// hand, but nothing here can say when it was written or what it held.
  ///
  /// Only a whole version ever carries a version's name: a kept copy is
  /// staged under a name of its own and put in place with one rename, so what
  /// a write killed half way leaves behind is a staged copy, which [_isVersion]
  /// does not match, and never a truncated version listed as a real one.
  Future<List<BackupVersion>> _rebuilt(Directory folder) async {
    final versions = <BackupVersion>[];
    await for (final entry in directoryEntries(folder)) {
      if (entry is! File || !_isVersion(entry.path)) continue;
      final version = await _describe(entry);
      if (version != null) versions.add(version);
    }
    versions.sort(_byTimeThenName);
    return versions;
  }

  Future<BackupVersion?> _describe(File file) async {
    try {
      final bytes = await file.readAsBytes();
      final name = p.basename(file.path);
      return BackupVersion(
        file: name,
        time: _timeIn(name) ?? (await file.stat()).modified.toUtc(),
        size: bytes.length,
        hash: sha256.convert(bytes).toString(),
      );
    } on Object catch (error) {
      log.e('list the kept version ${file.path}', error);
      return null;
    }
  }

  Future<void> _putAside(File index) async {
    final aside =
        '${index.path}$_corruptSuffix'
        '${_stamp(DateTime.now().toUtc())}';
    try {
      await index.rename(aside);
      log.w('put the unreadable list of kept versions aside at $aside');
    } on FileSystemException catch (error) {
      log.w('put ${index.path} aside', error);
    }
  }

  Future<void> _writeIndex(
    Directory folder,
    String documentPath,
    _BackupIndex index,
    List<BackupVersion> versions,
  ) async {
    final json = {
      ...index.data,
      'path': documentPath,
      'versions': index.entries(versions),
    };
    await replaceFile(
      p.join(folder.path, _indexName),
      utf8.encode(jsonEncode(json)),
    );
  }
}

/// The versions the index [text] lists. Throws [FormatException] when it is
/// not such a list.
_BackupIndex _listed(String text) {
  final json = jsonDecode(text);
  if (json is! Map<String, Object?> || json['versions'] is! List) {
    throw const FormatException('the kept versions are not a list');
  }
  final versions = json['versions']! as List;
  final listed = <BackupVersion>[];
  for (final version in versions) {
    if (version is! Map<String, Object?>) {
      throw const FormatException('a kept version is not an object');
    }
    listed.add(BackupVersion.fromJson(version));
  }
  return _BackupIndex(json, listed);
}

/// [BackupArchive.thin] of the versions in [folder], with the first failure
/// to delete one. Top level, so the closure sent carries only these values.
Future<({int deleted, String? failed})> _thinElsewhere(
  String folder,
  Set<String> reach,
) => Isolate.run(() => _thinFolder(Directory(folder), reach));

Future<({int deleted, String? failed})> _thinFolder(
  Directory folder,
  Set<String> reach,
) async {
  final file = File(p.join(folder.path, _indexName));
  if (!await file.exists()) return (deleted: 0, failed: null);
  final _BackupIndex index;
  try {
    index = _listed(utf8.decode(await file.readAsBytes()));
  } on FormatException catch (error) {
    // The next save writes the list again from the files.
    return (deleted: 0, failed: '$error');
  }
  final here = <String, FileSystemEntity>{
    await for (final entry in directoryEntries(folder, followLinks: false))
      p.basename(entry.path): entry,
  };
  final whole = <BackupVersion>[];
  final gone = <String>{};
  final seen = <String>{};
  final versions = aged(index.versions);
  for (final version in versions) {
    if (p.basename(version.file) != version.file ||
        !_isVersion(version.file) ||
        !seen.add(version.file)) {
      continue;
    }
    switch (here[version.file]) {
      case null:
        gone.add(version.file);
      case final File copy when await copy.length() == version.size:
        whole.add(version);
      case _:
      // Changed, or not a file: not ours to delete, nor a version to keep
      // another for.
    }
  }
  // With no copy left at all the folder is not what the list describes.
  if (whole.isEmpty) return (deleted: 0, failed: null);
  String? failed;
  var deleted = 0;
  for (final at in versionsToDrop(whole, reach: reach)) {
    try {
      await here[whole[at].file]!.delete();
      gone.add(whole[at].file);
      deleted++;
    } on FileSystemException catch (error) {
      failed ??= '$error';
    }
  }
  if (gone.isNotEmpty) {
    await replaceFile(
      file.path,
      utf8.encode(
        jsonEncode({
          ...index.data,
          'versions': [
            for (final (at, entry) in index.entries(versions).indexed)
              if (!gone.contains(versions[at].file)) entry,
          ],
        }),
      ),
    );
  }
  return (deleted: deleted, failed: failed);
}

/// Validated known fields serve version lookup; the original objects retain
/// metadata this build does not interpret when appending or moving history.
final class _BackupIndex {
  const _BackupIndex(this.data, this.versions);

  _BackupIndex.rebuilt(List<BackupVersion> versions)
    : this({
        'versions': [for (final version in versions) version.toJson()],
      }, versions);

  final Map<String, Object?> data;
  final List<BackupVersion> versions;

  /// The list as it is written for [now], which is [versions] with their ages
  /// and perhaps newer ones after them: every entry as it was, with an age
  /// where it had none.
  List<Object?> entries(List<BackupVersion> now) => [
    for (final (at, version) in now.indexed)
      if (at >= versions.length)
        version.toJson()
      else if (versions[at].age != null)
        (data['versions']! as List)[at]
      else
        {
          ...(data['versions']! as List)[at] as Map<String, Object?>,
          _ageKey: version.age!.toJson(),
        },
  ];
}

const _indexName = 'index.json';
const _ageKey = 'age';

/// One kept version: the bytes of the document as they were.
const _versionSuffix = '.pgn';

bool _isVersion(String path) => path.endsWith(_versionSuffix);

/// What an index nobody could read is renamed to. It keeps a commit stamp so
/// two never collide; the index is rebuilt from the version files.
const _corruptSuffix = '.corrupt-';

/// Commit time decides, and the file name breaks a tie; both are part of the
/// name a version was written under, so the order is the same on every run.
int _byTimeThenName(BackupVersion a, BackupVersion b) {
  final byTime = a.time.compareTo(b.time);
  return byTime != 0 ? byTime : a.file.compareTo(b.file);
}

/// The commit time a version file's name carries, or null when the name is
/// not one this app wrote. See [_stamp] for the spelling.
DateTime? _timeIn(String name) {
  final stamp = _stamped.firstMatch(name);
  if (stamp == null) return null;
  return DateTime.tryParse(
    '${stamp[1]}-${stamp[2]}-${stamp[3]}T'
    '${stamp[4]}:${stamp[5]}:${stamp[6]}.${stamp[7]}Z',
  );
}

final _stamped = RegExp(
  r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(\d{3,6})Z-',
);

/// The id a document's versions are kept under: a hash of its path relative to
/// the documents root, with separators spelled the same way on every platform.
String backupId(String relativePath) {
  final canonical = p.split(relativePath).join('/');
  return sha256.convert(utf8.encode(canonical)).toString().substring(0, 16);
}

/// `20260919T203104123Z`, sortable and legal as a file name everywhere.
String _stamp(DateTime utc) {
  final iso = utc.toIso8601String();
  return iso.replaceAll(RegExp('[-:.]'), '');
}

final class BackupVersion {
  const BackupVersion({
    required this.file,
    required this.time,
    required this.size,
    required this.hash,
    this.age,
  });

  /// Throws a [FormatException] on anything that is not a version this app
  /// wrote, so a damaged index is repaired rather than believed.
  factory BackupVersion.fromJson(Map<String, Object?> json) {
    final file = json['file'];
    final time = json['time'];
    final size = json['size'];
    final hash = json['hash'];
    if (file is! String || time is! String || size is! int || hash is! String) {
      throw const FormatException('a kept version is missing its fields');
    }
    return BackupVersion(
      file: file,
      time: DateTime.parse(time),
      size: size,
      hash: hash,
      age: VersionAge.read(json[_ageKey]),
    );
  }

  BackupVersion withAge(VersionAge age) =>
      BackupVersion(file: file, time: time, size: size, hash: hash, age: age);

  final String file;
  final DateTime time;
  final int size;

  /// SHA-256 of the document's bytes.
  final String hash;

  /// Null for one listed before ages were kept; [aged] works it out.
  final VersionAge? age;

  Map<String, Object?> toJson() => {
    'file': file,
    'time': time.toIso8601String(),
    'size': size,
    'hash': hash,
    _ageKey: ?age?.toJson(),
  };
}

sealed class BackupOutcome {
  const BackupOutcome();
}

final class BackupRecorded extends BackupOutcome {
  const BackupRecorded();
}

/// These bytes are already the newest version kept.
final class BackupSkipped extends BackupOutcome {
  const BackupSkipped();
}

final class BackupFailed extends BackupOutcome {
  const BackupFailed(this.detail);

  final String detail;
}
