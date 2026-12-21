import 'dart:io';

import 'package:path/path.dart' as p;

import 'chapter_files.dart';
import 'deleted_chapters.dart';
import 'directory_entries.dart';
import 'recovery_files.dart';
import 'recovery_gate.dart';

/// The study files under `Documents/studies/`: one `.pgn` per study, one
/// game in it per chapter.
///
/// A study is named by its file, exactly as a repertoire chapter is, so it
/// is a [ChapterRef] too — the folder label it carries is `studies`. The
/// filesystem is a real boundary, so listing is an interface: [StudyDirectory]
/// in the app, a scripted one in tests. A study's text is read and written
/// through the document store like every other PGN.
abstract interface class StudyFiles {
  Future<StudyListing> list();
  Future<DeletedListing> deleted();
}

sealed class StudyListing {
  const StudyListing();
}

final class StudiesListed extends StudyListing {
  const StudiesListed(this.studies);

  /// In name order, so the list does not rearrange itself after a save.
  final List<ChapterRef> studies;
}

/// The studies folder is there but could not be read, which is different
/// from there being no studies in it.
final class StudiesUnreadable extends StudyListing {
  const StudiesUnreadable(this.detail);

  /// For the log; the widget writes the sentence.
  final String detail;
}

/// One flat folder of `.pgn` files.
final class StudyDirectory implements StudyFiles {
  StudyDirectory(this.root, {required this._recovery});

  final RecoveryGate _recovery;

  /// The `studies` directory itself.
  final Directory root;

  @override
  Future<DeletedListing> deleted() async {
    try {
      return await _recovery.run(_listDeleted);
    } on RecoveryRequired catch (error) {
      return DeletedUnreadable(error.detail);
    } on FileSystemException catch (error) {
      return DeletedUnreadable(error.message);
    }
  }

  Future<DeletedListing> _listDeleted() async {
    final trash = Directory(p.join(root.path, recoveryFolder));
    if (!await trash.exists()) {
      final standing = await root.exists() ? null : await notAFolder(root);
      return standing == null
          ? const DeletedChapters([])
          : DeletedUnreadable(standing);
    }
    final found = <DeletedChapter>[];
    await for (final entry in directoryEntries(trash, followLinks: false)) {
      if (entry is! File) continue;
      final record = readRecoveryName(entry.path, folder: root.path);
      if (record != null) found.add(record);
    }
    found.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return DeletedChapters(List.unmodifiable(found));
  }

  @override
  Future<StudyListing> list() async {
    try {
      return await _recovery.run(() async {
        if (!await root.exists()) {
          final standing = await notAFolder(root);
          return standing == null
              ? const StudiesListed([])
              : StudiesUnreadable(standing);
        }
        final studies = <ChapterRef>[];
        await for (final file in directoryEntries(root)) {
          if (file is! File) continue;
          if (p.extension(file.path).toLowerCase() != '.pgn') continue;
          if (p.basename(file.path).startsWith('.')) continue;
          studies.add(ChapterRef.at(file.path));
        }
        studies.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
        return StudiesListed(List.unmodifiable(studies));
      });
    } on RecoveryRequired catch (error) {
      return StudiesUnreadable(error.detail);
    } on FileSystemException catch (error) {
      return StudiesUnreadable(error.osError?.message ?? error.message);
    }
  }
}
