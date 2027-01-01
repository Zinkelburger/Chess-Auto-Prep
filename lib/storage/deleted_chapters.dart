import 'dart:io';

import 'package:path/path.dart' as p;

import '../diagnostics/log.dart';
import 'directory_entries.dart';

// The chapters the user deleted, which are still on disk: a delete moves a
// chapter into the recovery folder beside it ([recoveryFolder]) under
// `<microseconds>-<token>-<file name>`.

/// The folder inside a repertoire, or a studies folder, that deleted chapters
/// are moved into.
const recoveryFolder = '.cap-pgn-history';

/// One deleted chapter file, and where it came from.
final class DeletedChapter {
  const DeletedChapter({
    required this.path,
    required this.folder,
    required this.name,
    required this.deletedAt,
  });

  /// The file in the recovery folder, absolute.
  final String path;

  /// The repertoire folder the chapter was deleted from, absolute. The
  /// recovery folder is inside it, so it is still there even when every
  /// chapter of the repertoire was deleted.
  final String folder;

  /// The chapter's name when it was deleted: its file name without `.pgn`.
  final String name;

  /// When it was deleted, read off its recovery name.
  final DateTime deletedAt;

  /// The repertoire it was deleted from, and the chapters in it that it was in:
  /// `Ruy Lopez › Cozio`.
  String get repertoire {
    final folders = p.split(folder);
    final root = folders.lastIndexOf('repertoires');
    return root < 0 || root == folders.length - 1
        ? folders.last
        : folders.skip(root + 1).join(' › ');
  }

  /// Where restoring it as [as] puts it: back in its folder, under its old
  /// name and extension (`.PGN` stays `.PGN`) unless the user chose another.
  String restoredAs([String? as]) =>
      p.join(folder, as == null ? '$name${p.extension(path)}' : '$as.pgn');
}

sealed class DeletedListing {
  const DeletedListing();
}

/// Every deleted chapter found, the most recently deleted first.
final class DeletedChapters extends DeletedListing {
  const DeletedChapters(this.chapters);

  final List<DeletedChapter> chapters;
}

/// The repertoires folder could not be read.
final class DeletedUnreadable extends DeletedListing {
  const DeletedUnreadable(this.detail);

  /// The operating system's message, for the log; the UI writes the sentence.
  final String detail;
}

/// The deleted chapters in the recovery folders at and below [root].
///
/// Only chapter files are listed: the recovery folder also holds the old
/// app's kept versions (`<digest>.bytes`) and whatever else a lock left
/// there. A repertoire or folder that cannot be read is passed over with a
/// log line, as the repertoire listing passes over a folder; only a [root]
/// that cannot be listed makes the whole listing unreadable.
Future<DeletedListing> listDeleted(Directory root) async {
  if (!await root.exists()) {
    final standing = await notAFolder(root);
    return standing == null
        ? const DeletedChapters([])
        : DeletedUnreadable(standing);
  }
  final found = await _deletedIn(root.path);
  try {
    await for (final entry in directoryEntries(root, followLinks: false)) {
      if (entry is! Directory || p.basename(entry.path).startsWith('.')) {
        continue;
      }
      found.addAll(await _deletedBelow(entry));
    }
  } on FileSystemException catch (error) {
    log.w('list the deleted chapters under ${root.path}', error);
    return DeletedUnreadable(error.osError?.message ?? error.message);
  }
  found.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
  return DeletedChapters(List.unmodifiable(found));
}

Future<List<DeletedChapter>> _deletedBelow(Directory directory) async {
  final found = await _deletedIn(directory.path);
  try {
    await for (final entry in directoryEntries(directory, followLinks: false)) {
      if (entry is Directory && !p.basename(entry.path).startsWith('.')) {
        found.addAll(await _deletedBelow(entry));
      }
    }
  } on FileSystemException catch (error) {
    // One folder the system will not list is passed over by itself; the
    // chapters already found here and in its siblings stay listed.
    log.w('list the deleted chapters below ${directory.path}', error);
  }
  return found;
}

Future<List<DeletedChapter>> _deletedIn(String folder) async {
  final trash = Directory(p.join(folder, recoveryFolder));
  final found = <DeletedChapter>[];
  try {
    if (!await trash.exists()) return found;
    await for (final entry in directoryEntries(trash)) {
      if (entry is! File) continue;
      final chapter = readRecoveryName(entry.path, folder: folder);
      if (chapter != null) found.add(chapter);
    }
  } on FileSystemException catch (error) {
    log.w('list the deleted chapters in $folder', error);
  }
  return found;
}

/// The deleted chapter a recovery file at [path] is, or null when its name
/// is not one a delete gives: `<microseconds>-<hex token>-<name>.pgn`, and
/// not a raw-game sidecar, which was never a chapter.
DeletedChapter? readRecoveryName(String path, {required String folder}) {
  final match = _recoveryName.firstMatch(p.basename(path));
  if (match == null) return null;
  final name = match.group(2)!;
  if (name.endsWith('_raw_games')) return null;
  return DeletedChapter(
    path: path,
    folder: folder,
    name: name,
    deletedAt: DateTime.fromMicrosecondsSinceEpoch(int.parse(match.group(1)!)),
  );
}

final _recoveryName = RegExp(
  r'^(\d{1,17})-[0-9a-f]+-(.+)\.pgn$',
  caseSensitive: false,
);

/// Why [root], which is not a folder, is not simply a folder not made yet:
/// a file stands where it should be, or a link there leads nowhere (its
/// drive is not connected). Null when nothing is there at all. Either would
/// otherwise read as an empty library, which the user's is not.
Future<String?> notAFolder(Directory root) async {
  final name = p.basename(root.path);
  if (await FileSystemEntity.isLink(root.path)) {
    return 'The $name folder is a link to a place that is not connected '
        'just now.';
  }
  return await FileSystemEntity.type(root.path, followLinks: false) ==
          FileSystemEntityType.notFound
      ? null
      : 'A file named $name stands where the $name folder should be.';
}
