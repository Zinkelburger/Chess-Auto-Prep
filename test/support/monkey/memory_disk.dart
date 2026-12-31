import 'dart:convert';
import 'dart:typed_data';

import 'package:chess_auto_prep/chess/pgn/chapter_heading.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_sections.dart';
import 'package:chess_auto_prep/storage/book_snapshot.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/chapter_order.dart';
import 'package:chess_auto_prep/storage/compound_commit.dart';
import 'package:chess_auto_prep/storage/deleted_chapters.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/document_text.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/pgn_file_import.dart';
import 'package:chess_auto_prep/storage/save_preparation.dart';
import 'package:chess_auto_prep/storage/study_files.dart';
import 'package:chess_auto_prep/storage/training_snapshot.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// What a full disk says.
const diskFull = 'No space left on device';

/// Where the PGNs of a [MemoryDisk] live.
const repertoiresAt = '/Documents/repertoires';
const studiesAt = '/Documents/studies';
const collectionsAt = '/Documents/pgn_collections';
const tacticsAt = '/Documents/tactics_sets/Default.pgn';

/// One change to a file, as the disk saw it.
typedef DiskChange = ({String what, String path});

/// A disk of PGNs that outlives a window: the document store and the two
/// listings over one map of bytes, so a file made, moved or deleted in one
/// place is what every other place then reads.
///
/// It keeps the real store's contract — a revision that moved is a conflict,
/// a name taken is a collision, a delete moves the file into the recovery
/// folder — and runs the real store's own check of what a save declared.
/// A save that check refuses is a writer's bug, and is kept in [refused].
/// Every answer waits on [wait], so work lands in the middle of what the user
/// does next.
final class MemoryDisk implements PgnDocumentStore, PgnFileImport {
  MemoryDisk(Map<String, List<int>> files, {required this.now, this.wait})
    : files = {
        for (final entry in files.entries)
          entry.key: Uint8List.fromList(entry.value),
      };

  final Map<String, Uint8List> files;
  final DateTime Function() now;

  /// How long every answer takes; none answers at once.
  final Future<void> Function()? wait;

  /// Every change that landed, in order.
  final changes = <DiskChange>[];

  /// The saves the scope check stopped: text that would have changed a game
  /// the edit never named.
  final refused = <String>[];

  /// How many of the next writes the disk will not take.
  int failWrites = 0;

  /// Whether it has refused one.
  bool wasFull = false;

  late final chapters = _MemoryChapters(this);
  late final studies = _MemoryStudies(this);

  /// The files as a value two moments can be compared by.
  Map<String, String> snapshot() => {
    for (final entry in files.entries) entry.key: _hash(entry.value),
  };

  static String _hash(List<int> bytes) => sha256.convert(bytes).toString();

  Revision _revision(Uint8List bytes) => Revision(_hash(bytes));

  Future<void> _turn() => wait?.call() ?? Future<void>.value();

  /// The turn a write takes, and whether the disk refuses it.
  Future<IoFailure?> _writeTurn() async {
    await _turn();
    if (failWrites == 0) return null;
    failWrites--;
    wasFull = true;
    return const IoFailure(diskFull);
  }

  void _put(String what, String path, Uint8List bytes) {
    files[path] = bytes;
    changes.add((what: what, path: path));
  }

  /// Another program writes the file.
  void writeOutside(String path, String text) =>
      _put('outside', path, utf8.encode(text));

  @override
  Future<DocumentRead> open(DocumentRef ref) async {
    await _turn();
    final bytes = files[ref.path];
    if (bytes == null) return const Absent();
    final outside = p.isWithin('/Documents', ref.path)
        ? null
        : 'it is outside the Documents folder';
    return switch (readDocumentText(bytes)) {
      PlainText(:final text) => Opened(
        text,
        _revision(bytes),
        readOnly: outside,
      ),
      ForeignText(:final text, :final detail) => Opened(
        text,
        _revision(bytes),
        readOnly: outside ?? detail,
      ),
      NotText(:final detail) => Unreadable(detail),
    };
  }

  @override
  Future<CreateResult> create(DocumentRef ref, String text) async {
    if (await _writeTurn() case final failure?) return failure;
    if (files.containsKey(ref.path)) return const Collision();
    final bytes = utf8.encode(text);
    _put('create', ref.path, bytes);
    return Created(_revision(bytes));
  }

  @override
  Future<SaveResult> save(
    DocumentRef ref,
    String text, {
    required Revision expected,
    required EditScope scope,
  }) async {
    if (scope case RestoredVersion(inverse: final PairCommit inverse)) {
      final secondary = inverse.secondary;
      return savePair(
        DocumentEdit(
          ref: ref,
          text: text,
          expected: expected,
          scope: const RestoredVersion(),
        ),
        DocumentEdit(
          ref: DocumentRef(secondary.path),
          text: secondary.before,
          expected: _revision(utf8.encode(secondary.after)),
          scope: const RestoredVersion(),
        ),
        operationId: inverse.inverseId,
      );
    }
    if (await _writeTurn() case final failure?) return failure;
    final edit = DocumentEdit(
      ref: ref,
      text: text,
      expected: expected,
      scope: scope,
    );
    final (:before, :problem) = await _prepared(edit);
    if (before == null) return problem!;
    _commit('save', edit);
    return Saved(
      Receipt(
        committed: _revision(utf8.encode(text)),
        before: before,
        beforeRevision: expected,
      ),
    );
  }

  /// What [edit] replaces, or why it may not.
  Future<({String? before, SaveResult? problem})> _prepared(
    DocumentEdit edit,
  ) async {
    final bytes = files[edit.ref.path];
    if (bytes == null) return (before: null, problem: const Conflict(null));
    final current = _revision(bytes);
    if (current != edit.expected) {
      return (before: null, problem: Conflict(current));
    }
    final prepared = await preparedSave(
      edit.ref.path,
      bytes,
      current.contentHash,
      edit.text,
      edit.scope,
    );
    switch (prepared) {
      case NotReplaceable(:final result):
        return (before: null, problem: result);
      case OutsideScope(:final detail):
        refused.add('${edit.ref.path}: $detail');
        return (before: null, problem: SaveRefused(detail));
      case UnchangedText(:final before) || ReadyToWrite(:final before):
        return (before: before, problem: null);
    }
  }

  void _commit(String what, DocumentEdit edit) {
    final bytes = utf8.encode(edit.text);
    if (_hash(files[edit.ref.path]!) == _hash(bytes)) return;
    _put(what, edit.ref.path, bytes);
  }

  final _pairs = <String, Saved>{};

  @override
  Future<SaveResult> savePair(
    DocumentEdit primary,
    DocumentEdit secondary, {
    required String operationId,
  }) async {
    if (await _writeTurn() case final failure?) return failure;
    if (_pairs[operationId] case final done?) return done;
    final first = await _prepared(primary);
    if (first.before == null) return first.problem!;
    final second = await _prepared(secondary);
    if (second.before == null) return second.problem!;
    _commit('save', primary);
    _commit('save', secondary);
    return _pairs[operationId] = Saved(
      Receipt(
        committed: _revision(utf8.encode(primary.text)),
        before: first.before!,
        beforeRevision: primary.expected,
        secondaryRef: secondary.ref,
        compound: PairCommit(
          id: operationId,
          primary: CompoundDocument(
            path: primary.ref.path,
            before: first.before!,
            after: primary.text,
          ),
          secondary: CompoundDocument(
            path: secondary.ref.path,
            before: second.before!,
            after: secondary.text,
          ),
        ),
      ),
    );
  }

  @override
  Future<MoveResult> rename(
    DocumentRef ref,
    String name, {
    required Revision expected,
    String? operationId,
  }) => move(
    ref,
    DocumentRef(p.join(p.dirname(ref.path), name)),
    expected: expected,
    operationId: operationId,
  );

  @override
  Future<MoveResult> move(
    DocumentRef ref,
    DocumentRef destination, {
    required Revision expected,
    String? operationId,
  }) async {
    if (await _writeTurn() case final failure?) return failure;
    final bytes = files[ref.path];
    if (bytes == null) return const Conflict(null);
    if (_revision(bytes) != expected) return Conflict(_revision(bytes));
    if (files.containsKey(destination.path)) return const Collision();
    files.remove(ref.path);
    changes.add((what: 'move away', path: ref.path));
    _put('move', destination.path, bytes);
    return Moved(expected);
  }

  @override
  Future<FolderMoveResult> moveFolder(
    String from,
    String to, {
    String? operationId,
  }) async {
    if (await _writeTurn() case IoFailure(:final detail)) {
      return FolderMoveFailed(detail);
    }
    if (files.keys.any((path) => p.isWithin(to, path))) {
      return const FolderNameTaken();
    }
    final inside = files.keys.where((path) => p.isWithin(from, path)).toList();
    final moved = <String, Revision>{};
    for (final path in inside) {
      final bytes = files.remove(path)!;
      final inner = p.relative(path, from: from);
      changes.add((what: 'move away', path: path));
      _put('move', p.join(to, inner), bytes);
      moved[inner] = _revision(bytes);
    }
    return FolderMoved(files: Map.unmodifiable(moved));
  }

  int _deletes = 0;

  @override
  Future<DeleteResult> delete(
    DocumentRef ref, {
    required Revision expected,
    String? operationId,
  }) async {
    if (await _writeTurn() case final failure?) return failure;
    final bytes = files[ref.path];
    if (bytes == null) return const Conflict(null);
    if (_revision(bytes) != expected) return Conflict(_revision(bytes));
    final kept = p.join(
      p.dirname(ref.path),
      recoveryFolder,
      '${now().microsecondsSinceEpoch}-${(++_deletes).toRadixString(16)}-'
      '${p.basename(ref.path)}',
    );
    files.remove(ref.path);
    changes.add((what: 'delete', path: ref.path));
    _put('recover', kept, bytes);
    return Deleted(kept);
  }

  DeletedListing _deletedUnder(String root) => DeletedChapters(
    [
      for (final path in files.keys)
        if (p.isWithin(root, path) &&
            p.basename(p.dirname(path)) == recoveryFolder)
          ?readRecoveryName(path, folder: p.dirname(p.dirname(path))),
    ]..sort((a, b) => b.deletedAt.compareTo(a.deletedAt)),
  );

  // The file import: what the file dialog picked outside Documents.

  @override
  Future<ImportResult> insideDocuments(String path) async {
    await _turn();
    if (p.isWithin('/Documents', path)) return FileToOpen(path, copied: false);
    final bytes = files[path];
    if (bytes == null) return const ImportFailed('No such file');
    var copy = p.join(collectionsAt, p.basename(path));
    for (var n = 2; files.containsKey(copy); n++) {
      copy = p.join(
        collectionsAt,
        '${p.basenameWithoutExtension(path)} ($n)${p.extension(path)}',
      );
    }
    _put('create', copy, bytes);
    return FileToOpen(copy, copied: true);
  }

  @override
  Future<PickedRead> read(String path) async {
    await _turn();
    final bytes = files[path];
    if (bytes == null) return const PickedUnread('No such file');
    return switch (readDocumentText(bytes)) {
      PlainText(:final text) => PickedText(text),
      ForeignText(:final text, :final detail) => PickedText(
        text,
        foreignEncoding: detail,
      ),
      NotText(:final detail) => PickedUnread(detail),
    };
  }
}

/// The repertoire folders of a [MemoryDisk], listed as `ChapterDirectory`
/// lists them.
final class _MemoryChapters implements ChapterFiles {
  _MemoryChapters(this._disk);

  final MemoryDisk _disk;

  static bool _listed(String path) =>
      p.extension(path).toLowerCase() == '.pgn' &&
      !p.basenameWithoutExtension(path).endsWith('_raw_games') &&
      !p
          .split(p.relative(path, from: repertoiresAt))
          .any((part) => part.startsWith('.'));

  Repertoires _capture() {
    final folders = <String, List<ChapterRef>>{};
    final revisions = <String, Revision>{};
    final paths = [
      for (final path in _disk.files.keys)
        if (p.isWithin(repertoiresAt, path) && _listed(path)) path,
    ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    for (final path in paths) {
      final bytes = _disk.files[path]!;
      revisions[path] = _disk._revision(bytes);
      final text = utf8.decode(bytes, allowMalformed: true);
      final heading = readHeading(text);
      final first = p.split(p.relative(path, from: repertoiresAt)).first;
      final chapters = folders[p.join(repertoiresAt, first)] ??= [];
      for (final section
          in text.contains(chapterNameTag)
              ? sectionsInText(text)
              : const <String?>[null]) {
        chapters.add(
          ChapterRef(
            repertoire: p.basenameWithoutExtension(first),
            name: section ?? p.basenameWithoutExtension(path),
            path: path,
            heading: ChapterHeading(
              rootMoves: List.unmodifiable(heading.rootMoves),
              draft: heading.draft,
            ),
            section: section,
          ),
        );
      }
    }
    return Repertoires(
      List.unmodifiable([
        for (final entry in folders.entries)
          RepertoireFolder(
            name: p.basenameWithoutExtension(entry.key),
            path: entry.key,
            modified: _disk.now(),
            chapters: List.unmodifiable(
              _orders[entry.key]?.arrange(entry.key, entry.value) ??
                  entry.value,
            ),
          ),
      ]),
      revisions: Map.unmodifiable(revisions),
    );
  }

  @override
  Future<RepertoireListing> list() async {
    await _disk._turn();
    return _capture();
  }

  @override
  Future<RepertoireValidation> validate(
    Repertoires? snapshot, {
    required Map<String, Revision> observed,
    Map<String, Revision?> additional = const {},
    BookSource? book,
    TrainingReadSet? training,
  }) async {
    await _disk._turn();
    final reads = <String, Revision?>{...observed, ...additional};
    if (snapshot != null) {
      final current = _capture().revisions;
      final included = current.keys.where(snapshot.includesPath).toSet();
      if (included.length != snapshot.revisions.length) {
        return const RepertoireChanged();
      }
      reads.addAll(snapshot.revisions);
    }
    for (final entry in reads.entries) {
      final bytes = _disk.files[entry.key];
      if ((bytes == null ? null : _disk._revision(bytes)) != entry.value) {
        return const RepertoireChanged();
      }
    }
    return const RepertoireCurrent();
  }

  @override
  Future<DeletedListing> deleted() async {
    await _disk._turn();
    return _disk._deletedUnder(repertoiresAt);
  }

  final _orders = <String, ChapterOrder>{};

  @override
  Future<bool> arrange(String folder, List<ChapterRef> chapters) async {
    await _disk._turn();
    if (folder.endsWith('.pgn')) return false;
    _orders[folder] = ChapterOrder.of(folder, chapters);
    return true;
  }

  // A folder is its files here, so an empty one is gone already.
  @override
  Future<void> removeIfEmpty(String folder) => _disk._turn();

  @override
  Future<void> removeStaging(String folder) async {
    await _disk._turn();
    if (!p.basename(folder).startsWith(stagingPrefix)) return;
    _disk.files.removeWhere((path, _) => p.isWithin(folder, path));
  }

  @override
  Future<bool> removeUnused(DocumentRef ref, Revision created) async {
    await _disk._turn();
    final bytes = _disk.files[ref.path];
    if (bytes == null) return true;
    if (_disk._revision(bytes) != created) return false;
    _disk.files.remove(ref.path);
    _disk.changes.add((what: 'remove unused', path: ref.path));
    return true;
  }
}

final class _MemoryStudies implements StudyFiles {
  _MemoryStudies(this._disk);

  final MemoryDisk _disk;

  @override
  Future<DeletedListing> deleted() async {
    await _disk._turn();
    return _disk._deletedUnder(studiesAt);
  }

  @override
  Future<StudyListing> list() async {
    await _disk._turn();
    return StudiesListed(
      [
        for (final path in _disk.files.keys)
          if (p.dirname(path) == studiesAt &&
              p.extension(path).toLowerCase() == '.pgn' &&
              !p.basename(path).startsWith('.'))
            ChapterRef.at(path),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
    );
  }
}
