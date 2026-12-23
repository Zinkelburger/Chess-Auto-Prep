import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../diagnostics/log.dart';
import 'atomic_write.dart';
import 'document_ref.dart';
import 'file_lock.dart';
import 'moved_documents.dart';
import 'recovery_files.dart' show discardLeftoverStage;
import 'recovery_quarantine.dart';

/// Edits held in the PGN Viewer and not saved, kept beside the app so a
/// crash, a kill or a window closed on them does not lose them.
///
/// Only a copy: the file itself is written by the user's Save, through the
/// document store. A checkpoint names the revision the edits were made
/// against, so a restored draft is saved with the same check any other
/// save has — a file changed since is a conflict, never an overwrite.
final class ViewerDraft {
  const ViewerDraft({
    required this.path,
    required this.game,
    required this.revision,
    required this.text,
  });

  /// The file the edits belong to, absolute.
  final String path;

  /// The game of it that was on the board.
  final int game;

  /// What the file held when the edits started.
  final Revision revision;

  /// The whole file with the edits in it.
  final String text;

  bool matches(ViewerDraft? other) =>
      other != null &&
      path == other.path &&
      revision == other.revision &&
      game == other.game &&
      text == other.text;
}

/// Where the checkpoints live. The filesystem is a real boundary, so this
/// is an interface: [ViewerDraftFiles] in the app, an in-memory one in a
/// test.
abstract interface class ViewerDrafts {
  /// Keeps [draft], preserving any checkpoint other than [previous].
  /// Throws when either copy could not be written.
  Future<void> keep(ViewerDraft draft, {ViewerDraft? previous});

  /// The draft kept for [path], or null when there is none. One that cannot
  /// be read is set aside, never obeyed, and answers null.
  Future<ViewerDraft?> find(String path);

  /// Forgets [draft] if it is still current: its edits were saved or discarded.
  Future<void> drop(ViewerDraft draft);

  /// Moves the draft for [path] into the recovery quarantine, whole: newer
  /// edits are taking its place and it may hold work nothing else has.
  /// Throws when it could not be moved; it is then still in place.
  Future<void> setAside(String path);
}

/// One JSON file per document under `<support>/viewer-drafts/`, named by a
/// hash of the document's path, written whole and atomically.
final class ViewerDraftFiles implements ViewerDrafts {
  ViewerDraftFiles(Directory support, {this.documents})
    : _support = support,
      _folder = Directory(p.join(support.path, folder));

  /// The folder under Support.
  static const folder = 'viewer-drafts';

  /// The record's format; any other is set aside rather than read.
  static const version = 1;

  final Directory _support;
  final Directory _folder;

  /// The present Documents folder: edits kept for a file while it was under
  /// an earlier one are still that file's.
  final Directory? documents;

  File _fileFor(String path) =>
      File(p.join(_folder.path, '${sha256.convert(utf8.encode(path))}.json'));

  @override
  Future<void> keep(ViewerDraft draft, {ViewerDraft? previous}) async {
    final record = _record(draft, draft.path);
    // Encoding a large collection would hold the window.
    final bytes = draft.text.length < _offThreadFrom
        ? utf8.encode(jsonEncode(record))
        : await _encodedElsewhere(record);
    await _folder.create(recursive: true);
    await withDirectoryLock(_folder, () async {
      final file = _fileFor(draft.path);
      await discardLeftoverStage(file.path);
      final current = await _held(draft.path);
      if (current == null && await file.exists()) {
        throw FileSystemException('Cannot read viewer draft', file.path);
      }
      // One that is neither this window's last nor what is being written
      // is another's; a write that landed without saying so is neither.
      if (current != null &&
          !current.matches(previous) &&
          !current.matches(draft)) {
        await quarantineCopy(
          _support,
          '$folder-${p.basename(file.path)}',
          await file.readAsBytes(),
          'newer unsaved edits replaced it',
          requiredForWrite: true,
        );
      }
      await replaceFile(file.path, bytes);
    });
  }

  /// Only a record that is not a draft — bytes that are not UTF-8 or JSON,
  /// another format, another file's — is set aside. A read or an isolate
  /// that fails says nothing about the record, so it stays where it is for
  /// the next opening, and the failure is logged.
  @override
  Future<ViewerDraft?> find(String path) async {
    if (_mayBeElsewhere(path) && !await _present(_fileFor(path))) {
      try {
        if (await _folder.exists()) {
          return await withDirectoryLock(_folder, () => _held(path));
        }
      } on FileSystemException catch (error) {
        log.w('look for a viewer draft of $path from before it moved', error);
      }
    }
    return _find(path);
  }

  /// [find], for a caller that holds the folder's lock.
  Future<ViewerDraft?> _held(String path) async {
    if (_mayBeElsewhere(path) && !await _present(_fileFor(path))) {
      await _bringAlong(path, documents!);
    }
    return _find(path);
  }

  bool _mayBeElsewhere(String path) =>
      documents != null && p.isWithin(documents!.path, path);

  Future<bool> _present(File file) async {
    try {
      return await file.exists();
    } on FileSystemException {
      return true; // What it holds is [_find]'s to say.
    }
  }

  /// Renames the draft kept for [path] while Documents was elsewhere to the
  /// name it goes by now, with [path] in it, so that it is found, replaced
  /// and dropped as any other. A failure is logged and leaves it as it was.
  Future<void> _bringAlong(String path, Directory documents) async {
    try {
      final moved = MovedDocuments(documents);
      await for (final entry in _folder.list(followLinks: false)) {
        if (entry is! File || p.extension(entry.path) != '.json') continue;
        final old = await _pathIn(entry);
        if (old == null || nameOf(old) != nameOf(path)) continue;
        await moved.look([old]);
        final here = moved.here(old);
        if (here == null || !p.equals(here, path) || old == path) continue;
        if (_fileFor(old).path != entry.path) continue;
        final draft = await _find(old);
        if (draft == null) continue;
        await replaceFile(
          _fileFor(path).path,
          await _encodedElsewhere(_record(draft, path)),
        );
        await entry.delete();
        return;
      }
    } on Object catch (error) {
      log.w('look for a viewer draft of $path from before it moved', error);
    }
  }

  /// The path the record [file] opens with, without reading the document
  /// after it; null when it does not open as a draft does.
  static Future<String?> _pathIn(File file) async {
    final opening = await file
        .openRead(0, _openingBytes)
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final path = _opening.firstMatch(opening)?[1];
    return path == null ? null : jsonDecode(path) as String;
  }

  static const _openingBytes = 64 * 1024;
  static final _opening = RegExp(
    r'^\{"version":\d+,"path":("(?:[^"\\]|\\.)*")',
  );

  static Map<String, Object?> _record(ViewerDraft draft, String path) => {
    'version': version,
    'path': path,
    'game': draft.game,
    'revision': draft.revision.contentHash,
    'text': draft.text,
  };

  Future<ViewerDraft?> _find(String path) async {
    final file = _fileFor(path);
    final ViewerDraft? draft;
    try {
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      draft = bytes.length < _offThreadFrom
          ? _decoded(bytes)
          : await _decodedElsewhere(bytes);
    } on FormatException catch (error) {
      log.w('read the viewer draft for $path', error);
      await quarantine(_support, file, error);
      return null;
    } on Object catch (error) {
      log.w('read the viewer draft for $path; it stays for now', error);
      return null;
    }
    if (draft == null || draft.path != path) {
      await quarantine(_support, file, 'unreadable viewer draft');
      return null;
    }
    return draft;
  }

  @override
  Future<void> drop(ViewerDraft draft) async {
    await withDirectoryLock(_folder, () async {
      if (draft.matches(await _held(draft.path))) {
        await _fileFor(draft.path).delete();
      }
    });
  }

  @override
  Future<void> setAside(String path) async {
    final file = _fileFor(path);
    await withDirectoryLock(_folder, () async {
      if (!await file.exists()) return;
      if (!await quarantine(
        _support,
        file,
        'newer unsaved edits replaced it',
      )) {
        throw FileSystemException('Could not set aside the draft', file.path);
      }
    });
  }

  /// [bytes] as a draft, null when they are JSON of another shape; throws
  /// [FormatException] when they are not UTF-8 JSON at all.
  static ViewerDraft? _decoded(List<int> bytes) {
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, Object?> ||
        data['version'] != version ||
        data['path'] is! String ||
        data['game'] is! int ||
        data['revision'] is! String ||
        data['text'] is! String) {
      return null;
    }
    return ViewerDraft(
      path: data['path'] as String,
      game: data['game'] as int,
      revision: Revision(data['revision'] as String),
      text: data['text'] as String,
    );
  }

  static const _offThreadFrom = 64 * 1024;
}

// The two below are top level, so the closure each sends carries only its
// argument, never the [ViewerDraftFiles] whose method asks for it.

/// [record] as JSON bytes, worked out on another isolate.
Future<List<int>> _encodedElsewhere(Map<String, Object?> record) =>
    Isolate.run(() => utf8.encode(jsonEncode(record)));

/// [ViewerDraftFiles._decoded] on another isolate.
Future<ViewerDraft?> _decodedElsewhere(List<int> bytes) =>
    Isolate.run(() => ViewerDraftFiles._decoded(bytes));
