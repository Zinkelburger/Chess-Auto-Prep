import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/chapter_edit.dart';
import '../../chess/pgn/chapter_sections.dart';
import '../../chess/pgn/line_edits.dart' show startPath, startSet;
import '../../diagnostics/log.dart';
import '../../storage/backup_history.dart';
import '../../storage/chapter_files.dart';
import '../../storage/chapter_tree.dart';
import '../../storage/deleted_chapters.dart';
import '../../storage/document_ref.dart';
import '../../storage/pending_writes.dart';
import '../../storage/pgn_document_store.dart' as store;
import '../../storage/pgn_file_picker.dart';
import '../../storage/reference_change.dart';
import '../../storage/training_records.dart' as records;
import '../../ui/file_names.dart';
import '../../workspace/book/books.dart';
import '../../workspace/book/repertoire_catalog.dart';
import '../../workspace/document/document_saver.dart';
import '../../workspace/document/document_session.dart';
import '../../workspace/document/session_results.dart';
import 'chapter_places.dart';
import 'chapter_start.dart' show rootMovesFromBoard;
import 'file_changes.dart';
import 'file_edits.dart';
import 'library_imports.dart';
import 'library_state.dart';
import 'line_transfers.dart';

/// The user's repertoires: the list, the search over it, and the one change
/// at a time that adds, renames, moves or removes one.
///
/// A change runs one at a time ([busy]), under a name no other repertoire
/// has, and the list is read again after each of them, so what the screen
/// shows is what the disk holds rather than what this owner believes it did.
/// Each change reads the file or folder it touches when it runs; one that
/// fails with a confirmed refusal changes nothing. An uncertain cross-file
/// line transfer retains its immutable command until its retry is resolved
/// or the user discards it.
///
/// Every write goes through the document store, because that is what carries
/// the training records and the books' references with it: a chapter's
/// reviews, progress and history are keyed by its path, and the store
/// repoints them inside the same operation. A chapter changes one file at a
/// time; a repertoire renames as one folder, so it cannot end up split in
/// two, and deletes chapter by chapter, because each one is quarantined
/// separately. The chapter open in the workspace is written only while its
/// saver holds it still, and the session is told where it went.
final class Library extends ChangeNotifier {
  Library({
    required ChapterFiles files,
    required store.PgnDocumentStore documents,
    required this._saver,
    required this._session,
    this.pendingWrites,
    this.backupHistory,
    required this._picker,
    required String root,
    this._books,
    RepertoireCatalog? catalog,
    this._now = DateTime.now,
  }) : catalog = catalog ?? RepertoireCatalog(files: files, root: root),
       _ownsCatalog = catalog == null,
       _files = files,
       _store = documents,
       _root = root {
    _session.addListener(_followTheSession);
    this.catalog.addListener(_catalogChanged);
  }

  /// The name of the chapter a new repertoire starts with.
  static const firstChapter = 'Main';

  /// What a repertoire imported from the clipboard is called.
  static const pastedName = 'Pasted repertoire';

  /// What a repertoire imported from a file whose name cannot be a folder's
  /// is called.
  static const importedFallback = 'Imported repertoire';

  final ChapterFiles _files;
  final store.PgnDocumentStore _store;
  final DocumentSaver _saver;
  final DocumentSession _session;
  final PgnFilePicker _picker;

  /// The `repertoires` folder, absolute.
  final String _root;

  /// The books, which follow a chapter or a repertoire that is renamed or
  /// moved; none in a test that has no books.
  final Books? _books;

  /// What a new chapter's heading says it was created on.
  final DateTime Function() _now;

  final RepertoireCatalog catalog;
  final bool _ownsCatalog;

  LibraryState _state = const LibraryLoading();
  ChapterRef? _showing;
  String _query = '';
  bool _busy = false;
  bool _disposed = false;
  late final _lineTransfers = LineTransfers(
    _store,
    _session,
    pendingWrites ?? PendingWrites(),
  );
  bool get hasPendingLineMove => _lineTransfers.pending;
  Future<LibraryResult> retryLineMove() =>
      _run('retry line move', _lineTransfers.retry);

  /// Gives up on a line move whose retry keeps failing, so the catalog takes
  /// changes again. False while its retry is still running.
  Future<bool> discardLineMove() async {
    final discarded = await _lineTransfers.discard();
    if (discarded && !_disposed) notifyListeners();
    return discarded;
  }

  LibraryState get state => _state;

  /// What the user typed into the search field.
  String get query => _query;

  /// A change to the catalog is in flight, so the row actions are off.
  /// Opening a chapter never waits for this.
  bool get busy => _busy;

  /// Every repertoire that was listed, whatever the search says: what a
  /// chapter can be moved into.
  List<RepertoireFolder> get repertoires => switch (_state) {
    LibraryLoaded(repertoires: final folders) => folders,
    _ => const [],
  };

  /// The folders the listing could not read, whatever the search says: the
  /// panel names each one, because a repertoire missing from the list for a
  /// reason the user can fix is worth a line.
  List<UnreadableFolder> get unreadable => switch (_state) {
    LibraryLoaded(unreadable: final folders) => folders,
    _ => const [],
  };

  /// The repertoires whose name matches [query].
  List<RepertoireFolder> get visible {
    final needle = _query.trim().toLowerCase();
    if (needle.isEmpty) return repertoires;
    return [
      for (final folder in repertoires)
        if (folder.name.toLowerCase().contains(needle)) folder,
    ];
  }

  void search(String query) {
    if (query == _query) return;
    _query = query;
    notifyListeners();
  }

  /// Whether the chapters deleted are listed in place of the repertoires.
  bool get listsDeleted => _listsDeleted;
  bool _listsDeleted = false;

  void listDeleted(bool on) {
    if (on == _listsDeleted) return;
    _listsDeleted = on;
    notifyListeners();
  }

  /// Reads the folders again. A refresh overtaken by a newer one discards its
  /// answer, so the list never goes back in time. A list already on screen
  /// stays there while the new one is read: a change the user just made
  /// should not blank the panel it was made in.
  Future<void> refresh() => catalog.refresh();

  void _catalogChanged() {
    final listing = catalog.listing;
    if (listing == null) return;
    _set(switch (listing) {
      Repertoires(:final folders, :final unreadable) => LibraryLoaded(
        folders,
        unreadable: unreadable,
      ),
      RepertoiresUnreadable(:final detail) => _loadFailed(detail),
    });
  }

  /// A folder with one empty chapter in it, which is what every other mode can
  /// already open. With no [side] the chapter does not say whose it is, and the
  /// workspace asks once when it opens.
  Future<LibraryResult> createRepertoire(String name, [Side? side]) =>
      _run('create the repertoire $name', () async {
        if (_named(name) != null) return const LibraryNameTaken();
        final ref = DocumentRef(p.join(_root, name, '$firstChapter.pgn'));
        final result = await _create(ref, name, side);
        if (result is! LibraryDone) return result;
        return LibraryAdded(ChapterRef.at(ref.path), chapters: 1, lines: 0);
      });

  /// Read one chapter for the outline search, without changing the workspace.
  Future<Chapter?> chapterForSearch(ChapterRef ref) async {
    final read = await _store.open(ref);
    if (read is! store.Opened) return null;
    return sectionView(
      await readChapter(name: ref.name, text: read.text),
      ref.section,
    ).chapter;
  }

  /// The desktop's file dialog, then [importText] on what the file holds,
  /// named after the file. Null when the user closed the dialog without
  /// choosing.
  Future<LibraryResult?> importFile() async {
    final path = await _picker.pickPgn();
    if (path == null || _disposed) return null;
    return importPath(path);
  }

  Future<LibraryResult> importPath(String path) => _run(
    'import $path',
    () => _imports.importFile(
      path,
      name: importedName(
        p.basenameWithoutExtension(path),
        fallback: importedFallback,
      ),
    ),
  );

  /// [text] as a new repertoire called [name], or [name] with ` (2)`,
  /// ` (3)`… when that is taken; [LibraryImports.importText] says what
  /// becomes of its variations and chapters.
  Future<LibraryResult> importText(String text, {required String name}) => _run(
    'import $name',
    () => _imports.importText(text, name: importedName(name, fallback: name)),
  );

  /// A chapter takes the side of the repertoire it is added to, read from a
  /// chapter already in it, so a Black repertoire does not grow a White one.
  /// The answer names it, for the caller to open. It goes at the top of the
  /// repertoire, or into the chapter [inside].
  /// [rootMoves] is where its lines start when that is not the start: the
  /// position the user had on the board when they asked for it.
  Future<LibraryResult> createChapter(
    RepertoireFolder into,
    String name, {
    ChapterRef? inside,
    List<String> rootMoves = const [],
  }) => createChapters(into, [
    (name: name, rootMoves: rootMoves),
  ], inside: inside);

  /// [createChapter] for each of [chapters], listed in their order. One that
  /// cannot be made keeps none of the others back; the answer is its.
  Future<LibraryResult> createChapters(
    RepertoireFolder into,
    List<({String name, List<String> rootMoves})> chapters, {
    ChapterRef? inside,
  }) => _run('create ${chapters.length} chapters in ${into.name}', () async {
    final side = await _sideOf([?inside, ...into.chapters]);
    final (folder, failed) = await _folderOf(into);
    if (failed != null) return failed;
    final holder = switch (inside) {
      null => folder,
      // A repertoire that was one file has just moved into its folder.
      _ when inside.path == into.path => chapterFolder(
        inside.inFile(p.join(folder, p.basename(inside.path))),
      ),
      _ => chapterFolder(inside),
    };
    ChapterRef refOf(String name) => ChapterRef.at(p.join(holder, '$name.pgn'));
    await _places.listBelow(into, folder, [
      for (final chapter in chapters) refOf(chapter.name),
    ]);
    LibraryResult? refused;
    for (final (:name, :rootMoves) in chapters) {
      final result = await _create(
        DocumentRef(refOf(name).path),
        name,
        side,
        rootMoves: rootMoves,
      );
      if (result is! LibraryDone) refused ??= result;
    }
    return refused ??
        LibraryAdded(
          refOf(chapters.first.name),
          chapters: chapters.length,
          lines: 0,
        );
  });

  /// [board] — the analysis board — as a new chapter [name] of [into]. It
  /// keeps the board's side rather than the repertoire's: its lines were
  /// played for that side, and a chapter for the other one is still worth
  /// keeping somewhere the user can see it.
  Future<LibraryResult> saveBoard(
    RepertoireFolder into,
    String name,
    Chapter board,
  ) => _run('save the analysis board as $name in ${into.name}', () async {
    final (folder, failed) = await _folderOf(into);
    if (failed != null) return failed;
    final ref = DocumentRef(p.join(folder, '$name.pgn'));
    final games = writeChapter(board).substring(board.preamble.length);
    await _places.listBelow(into, folder, [ChapterRef.at(ref.path)]);
    final result = await _create(ref, name, board.side, games: games);
    if (result is! LibraryDone) return result;
    return LibraryAdded(
      ChapterRef.at(ref.path),
      chapters: 1,
      lines: board.gameCount,
    );
  });

  /// [board] — the analysis board — as the first chapter of a new
  /// repertoire [name], for the board's side: what was explored before any
  /// repertoire was made for it is kept as it stands.
  Future<LibraryResult> saveBoardAsRepertoire(String name, Chapter board) =>
      _run('save the analysis board as the repertoire $name', () async {
        if (_named(name) != null) return const LibraryNameTaken();
        final ref = DocumentRef(p.join(_root, name, '$firstChapter.pgn'));
        final games = writeChapter(board).substring(board.preamble.length);
        final result = await _create(ref, name, board.side, games: games);
        if (result is! LibraryDone) return result;
        return LibraryAdded(
          ChapterRef.at(ref.path),
          chapters: 1,
          lines: board.gameCount,
        );
      });

  /// A chapter file is renamed on disk; a chapter of a course file is its
  /// games' `[ChapterName]`, so renaming it rewrites that tag — and the
  /// books that name it, in the same save — and nothing else. The games of a
  /// course file that name no chapter are called after the file, so
  /// renaming them renames the file.
  Future<LibraryResult> renameChapter(ChapterRef ref, String name) =>
      _run('rename ${ref.path}', () async {
        if (_unsaved(ref.path) case final unsaved?) return unsaved;
        if (ref.section case final section?) {
          final renamed = ChapterRef.at(ref.path, section: name.trim());
          if (_unsaved(chapterFolder(ref)) case final unsaved?) return unsaved;
          await _places.listInPlace(ref, renamed);
          final result = await _edits.editFile(
            ref,
            (file) {
              // Asked again after a rename that landed without saying so.
              final names = sectionsIn(file.lines);
              if (!names.contains(section) && names.contains(name.trim())) {
                return const ChapterUnchanged();
              }
              return sectionRenamed(file, section, name);
            },
            renamedTo: name.trim(),
            references: ReferenceChanges([
              SectionRename(path: ref.path, from: section, to: name.trim()),
            ]),
          );
          return _places.followSection(result, ref, renamed);
        }
        final to = p.join(p.dirname(ref.path), '$name.pgn');
        if (_unsaved(chapterFolder(ref)) case final unsaved?) return unsaved;
        await _places.listInPlace(ref, ChapterRef.at(to));
        return _places.relocate(ref, DocumentRef(to));
      });

  /// Starts [ref], which has its file to itself, after [moves].
  Future<LibraryResult> startChapter(ChapterRef ref, List<String> moves) =>
      _run('start ${ref.path} elsewhere', () async {
        if (_unsaved(ref.path) case final unsaved?) return unsaved;
        final result = await _edits.editFile(ref, (c) => startSet(c, moves));
        if (_session.source?.path == ref.path) {
          if (_session.chapter case final chapter?) {
            _session.cursor.goTo(startPath(chapter));
          }
        }
        return result;
      });

  /// The moves to the position on the board and whose side it is seen from,
  /// while a chapter of [folder] is on it: where a new chapter there is likely
  /// to start.
  ({List<String>? moves, Side side})? boardIn(RepertoireFolder folder) {
    final chapter = _session.chapter;
    final open = _session.source;
    if (chapter == null ||
        open == null ||
        !folder.chapters.any((ref) => ref.path == open.path)) {
      return null;
    }
    return (
      moves: rootMovesFromBoard(chapter, _session.cursor.value),
      side: chapter.side,
    );
  }

  /// What is in [ref]: the chapter on the board as it is there, another as it
  /// is on disk; null for one that cannot be read.
  Future<Chapter?> chapterAt(ChapterRef ref) async =>
      _session.source == ref ? _session.chapter : await chapterForSearch(ref);

  /// Lists the chapters of [folder] in the order [chapters] stand from now on.
  Future<LibraryResult> arrangeChapters(
    RepertoireFolder folder,
    List<ChapterRef> chapters,
  ) => _run('order the chapters of ${folder.name}', () async {
    if (!await _files.arrange(folder.path, chapters)) {
      return const LibraryFailure('the order could not be written');
    }
    await catalog.relist();
    return const LibraryDone();
  });

  /// Puts [chapter] of [folder] into the chapter [inside], or at the top of
  /// the repertoire, next to [beside] there or last; see [ChapterPlaces.place].
  Future<LibraryResult> placeChapter(
    RepertoireFolder folder,
    ChapterRef chapter, {
    required ChapterRef? inside,
    ChapterRef? beside,
    bool after = true,
  }) => _run('place ${chapter.path}', () async {
    if (_unsavedWithin(chapter) case final unsaved?) return unsaved;
    final result = await _places.place(
      folder,
      chapter,
      inside: inside,
      shared: sharesFile(chapter),
      beside: beside,
      after: after,
    );
    await catalog.relist();
    return result;
  });

  /// Whether the chapters of [folder] can be put in an order.
  bool ordersChapters(RepertoireFolder folder) => ChapterPlaces.ordered(folder);

  /// The chapters whose own are folded away in the lists, by
  /// [chapterFolder]; for as long as the app runs.
  final _folded = <String>{};

  bool folded(ChapterRef chapter) => _folded.contains(chapterFolder(chapter));

  /// The chapters of [folder] the lists show: all but those in a folded one.
  List<ChapterNode> shownIn(RepertoireFolder folder) {
    Iterable<ChapterNode> under(ChapterNode node) sync* {
      yield node;
      if (folded(node.ref)) return;
      for (final child in node.children) {
        yield* under(child);
      }
    }

    return [
      for (final root in ChapterTree.of(folder.path, folder.chapters).roots)
        ...under(root),
    ];
  }

  /// Hides or shows the chapters in [chapter].
  void fold(ChapterRef chapter, {required bool folded}) {
    final folder = chapterFolder(chapter);
    if (folded ? !_folded.add(folder) : !_folded.remove(folder)) return;
    notifyListeners();
  }

  /// A chapter file moves to the other repertoire. A chapter of a course
  /// file is part of that file and goes where the file goes.
  Future<LibraryResult> moveChapter(ChapterRef ref, RepertoireFolder to) =>
      _run('move ${ref.path} to ${to.name}', () async {
        if (_unsavedWithin(ref) case final unsaved?) return unsaved;
        if (sharesFile(ref)) {
          return const LibraryFailure(
            'a chapter of a course file moves with its file',
          );
        }
        if (to.path == ref.path) {
          return const LibraryRefused('the chapter is that repertoire');
        }
        final (folder, failed) = await _folderOf(to);
        if (failed != null) return failed;
        final target = p.join(folder, p.basename(ref.path));
        await _places.listBelow(to, folder, _places.moved(ref, target));
        return _places.relocate(ref, DocumentRef(target));
      });

  /// A chapter file goes to the recovery folder; a chapter of a course file
  /// is its games, which are taken out of the file — undo puts them back —
  /// and the file's other chapters stay. The chapters in it go first, each to
  /// recovery, so one that refuses leaves it with the rest still in it.
  Future<LibraryResult> deleteChapter(ChapterRef ref) =>
      _run('delete ${ref.path}', () async {
        if (_unsavedWithin(ref) case final unsaved?) return unsaved;
        final within = await _removeFiles(chaptersIn(ref).reversed);
        if (within is! LibraryDone) return within;
        if (sharesFile(ref)) {
          return _edits.editFile(
            ref,
            (file) => sectionRemoved(file, ref.section),
          );
        }
        return _remove(ref);
      });

  /// The chapters in [ref], at every depth.
  List<ChapterRef> chaptersIn(ChapterRef ref) => _places.inside(ref);

  /// Whether [ref] is one of several chapters its file holds by tag, so
  /// deleting it rewrites that file rather than moving one into recovery.
  bool sharesFile(ChapterRef ref) =>
      ref.section != null ||
      repertoires
              .expand((folder) => folder.chapters)
              .where((chapter) => chapter.path == ref.path)
              .length >
          1;

  /// Moves the lines at [games] of the open chapter into [to], or into the
  /// line at [asSidelineOf] there. This is what dropping lines on a chapter,
  /// or on a line, does — and how proposed lines are accepted into a real
  /// chapter. [FileEdits.moveLines] says in which order the two files
  /// are written.
  Future<LibraryResult> moveLines({
    required Set<int> games,
    required ChapterRef to,
    int? asSidelineOf,
  }) => _run('move ${games.length} lines to ${to.path}', () async {
    final chapter = _session.chapter;
    final from = _session.source;
    if (chapter == null || from == null) return _nothingOpen;
    // Folding a line into another of the same chapter is an edit of it.
    if (to != from) {
      if (_unsavedHere ?? _unsaved(to.path) case final unsaved?) {
        return unsaved;
      }
    }
    return _edits.moveLines(
      chapter,
      from,
      games: games,
      to: to,
      asSidelineOf: asSidelineOf,
    );
  });

  /// Moves the lines at [games] of the open chapter into a new chapter
  /// [name] of [into], made first with the open chapter's side. Undoing the
  /// move brings the lines back and leaves the new chapter where it is.
  ///
  /// [games] are indexes into the chapter open at the click. A move played
  /// or a note written while the new chapter is made leaves them naming the
  /// same lines, which move with it in; when a line stands elsewhere by
  /// then, or another document is up, nothing moves. A new chapter no line
  /// reached is taken away again rather than left empty.
  Future<LibraryResult> moveLinesToNewChapter({
    required Set<int> games,
    required RepertoireFolder into,
    required String name,
  }) => _run('move ${games.length} lines to a new chapter $name', () async {
    var from = _session.source;
    if (_session.chapter == null || from == null) return _nothingOpen;
    if (_unsavedHere case final unsaved?) return unsaved;
    final arrangement = _session.arrangement;
    final (folder, failed) = await _folderOf(into);
    if (failed != null) return failed;
    // Moving a root PGN into its own folder rewraps the same lines under
    // the new path. The selected indexes still belong to that chapter.
    if (from.path == into.path) {
      from = from.inFile(p.join(folder, p.basename(from.path)));
    }
    Chapter? picked() =>
        _session.source == from && _session.arrangement == arrangement
        ? _session.chapter
        : null;
    final chapter = picked();
    if (chapter == null) return _sourceChanged;
    final ref = ChapterRef.at(p.join(folder, '$name.pgn'));
    await _places.listBelow(into, folder, [ref]);
    final written = await _write(DocumentRef(ref.path), name, chapter.side);
    if (written is! store.Created) return _createResult(written);
    final now = picked();
    final moved = now == null
        ? _sourceChanged
        : await _edits.moveLines(now, from, games: games, to: ref);
    // A move waiting for a retry, or recorded for recovery to finish, will
    // still write into the new chapter.
    if (moved is! LibraryDone &&
        moved is! LibraryUnfinished &&
        !hasPendingLineMove) {
      await _takeBack(ref, written.revision);
    }
    return moved;
  });

  /// Takes away the chapter [ref] a change made as [created] and then could
  /// not use. While the list has not shown it, nobody has seen it, so it
  /// goes without a recovery copy; one the list shows, or one that changed
  /// since, goes to recovery like any deleted chapter. What fails is logged
  /// and the empty chapter stays.
  Future<void> _takeBack(ChapterRef ref, Revision created) async {
    if (!listsChapter(_state, ref.path) &&
        await _files.removeUnused(ref, created)) {
      return;
    }
    reportLibraryResult(
      'remove the unused chapter ${ref.path}',
      await _remove(ref),
    );
  }

  static const _nothingOpen = LibraryRefused(
    'there is no chapter open to move from',
  );
  static const _sourceChanged = LibraryRefused(
    'the chapter changed before its lines could move',
  );

  /// The whole folder, in one rename.
  Future<LibraryResult> renameRepertoire(
    RepertoireFolder folder,
    String name,
  ) => _run('rename the repertoire ${folder.name}', () async {
    if (_unsaved(folder.path) case final unsaved?) return unsaved;
    // The folder is not in the way of its own new name: on a case-sensitive
    // filesystem `kid` to `KID` is a rename like any other.
    final nameTaken = _named(name, except: folder) != null;
    if (folder.chapters.any((c) => c.path == folder.path)) {
      if (nameTaken) return const LibraryNameTaken();
      return _relocate(
        folder.chapters.first.wholeFile,
        DocumentRef(p.join(_root, '$name.pgn')),
      );
    }
    if (nameTaken) return const LibraryNameTaken();
    return _changes.renameFolder(folder.path, p.join(_root, name));
  });

  /// The deleted chapters still in recovery, most recently deleted first.
  /// Read on demand: nothing but the recovery view asks, and it asks again
  /// after each restore.
  Future<DeletedListing> deleted() => _files.deleted();

  /// Puts [chapter] back in the folder it was deleted from, under [name]
  /// (its old name when null). The store moves it, so its training rows
  /// come back with it; a chapter of that name already there is
  /// [LibraryNameTaken], and nothing is replaced.
  Future<LibraryResult> restoreChapter(
    DeletedChapter chapter, {
    String? name,
  }) => _run('restore ${chapter.path}', () async {
    // A PGN directly under the repertoires is a repertoire of its own, so it
    // comes back only under a name no repertoire has.
    if (p.equals(chapter.folder, _root) &&
        _named(name ?? chapter.name) != null) {
      return const LibraryNameTaken();
    }
    final to = DocumentRef(chapter.restoredAs(name));
    return _relocate(ChapterRef.at(chapter.path), to);
  });

  /// Every chapter to the recovery folder, then the folder when it is empty.
  Future<LibraryResult> deleteRepertoire(RepertoireFolder folder) => _run(
    'delete the repertoire ${folder.name}',
    () async => _unsaved(folder.path) ?? await _deleteFolder(folder),
  );

  /// Reads the open chapter from disk again, throwing the draft away. This is
  /// the way out of [LibraryConflicted]: the workspace takes the version that
  /// is on disk, and the change the user asked for can be made against it.
  /// The file may be gone by now, which the answer says.
  Future<OpenResult> reloadOpenChapter() => _session.reloadFromDisk();

  /// The answer to a change of what is at [path] while a tab that is not up
  /// holds unsaved changes to it, or null when none does.
  LibraryUnsaved? _unsaved(String path) =>
      switch (_session.access.unsavedIn(path)) {
        final name? => LibraryUnsaved(name),
        null => null,
      };

  /// The same for [chapter] and the chapters in it.
  LibraryUnsaved? _unsavedWithin(ChapterRef chapter) =>
      _unsaved(chapter.path) ?? _unsaved(chapterFolder(chapter));

  /// The same for the lines of the chapter on the board going elsewhere.
  LibraryUnsaved? get _unsavedHere =>
      _session.hasHeldEdits ? LibraryUnsaved(_session.source!.fileName) : null;

  /// One change at a time, then the list is read again: a half-applied change
  /// must be visible, and the store is the only thing that knows what landed.
  final PendingWrites? pendingWrites;
  final BackupHistory? backupHistory;

  Future<LibraryResult> _run(
    String action,
    Future<LibraryResult> Function() body,
  ) =>
      pendingWrites?.track(this, _perform(action, body), label: 'Library') ??
      _perform(action, body);

  Future<LibraryResult> _perform(
    String action,
    Future<LibraryResult> Function() body,
  ) async {
    if (_busy) return const LibraryBusy();
    if (hasPendingLineMove && action != 'retry line move') {
      return const LibraryRefused('Retry the unfinished line move first.');
    }
    _busy = true;
    notifyListeners();
    LibraryResult result;
    try {
      result = await body();
    } on Object catch (error) {
      result = LibraryFailure('$error');
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
    if (_disposed) return result;
    reportLibraryResult(action, result);
    await catalog.synchronize();
    // Reading the list is an access at which the recovery gate may have
    // carried out a change of the open chapter the store answered unfinished.
    await _changes.followPending();
    return result;
  }

  /// The repertoire called [name], compared without case because a user who
  /// has `KID` did not mean to make a second `kid`. [except] is the folder
  /// being renamed, which is never in the way of its own name.
  RepertoireFolder? _named(String name, {RepertoireFolder? except}) {
    final wanted = name.toLowerCase();
    for (final folder in repertoires) {
      if (folder.path == except?.path) continue;
      if (folder.name.toLowerCase() == wanted) return folder;
    }
    return null;
  }

  LibraryLoadFailed _loadFailed(String detail) {
    log.w('list the repertoires under $_root', detail);
    return const LibraryLoadFailed();
  }

  void _set(LibraryState state) {
    if (_disposed) return;
    _state = state;
    notifyListeners();
  }

  /// The workspace opened a chapter of this library the list does not have,
  /// so the list is out of date: saving a copy of a document that can take no
  /// more words hands the session to the copy, and that file was written a
  /// moment ago. Reading the folders again is what puts it in the list and
  /// selects it. A study, a game file or the puzzles are never in it.
  void _followTheSession() {
    final open = _session.source;
    if (open == _showing) return;
    _showing = open;
    if (open == null || !p.isWithin(_root, open.path)) return;
    // The chapter on the board is in sight in the lists.
    final hidden = _folded.where((folder) => p.isWithin(folder, open.path));
    if (hidden.isNotEmpty) {
      _folded.removeAll(hidden.toList());
      notifyListeners();
    }
    if (listsChapter(_state, open.path)) return;
    unawaited(refresh());
  }

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_followTheSession);
    catalog.removeListener(_catalogChanged);
    if (_ownsCatalog) catalog.dispose();
    super.dispose();
  }

  // How each change lands on disk, and how the workspace follows it.

  /// A new chapter file at [ref] starting at [rootMoves], holding [games]
  /// — the text of whole games, or nothing for a chapter with no lines.
  Future<LibraryResult> _create(
    DocumentRef ref,
    String name,
    Side? side, {
    List<String> rootMoves = const [],
    String games = '',
  }) async => _createResult(
    await _write(ref, name, side, rootMoves: rootMoves, games: games),
  );

  Future<store.CreateResult> _write(
    DocumentRef ref,
    String name,
    Side? side, {
    List<String> rootMoves = const [],
    String games = '',
  }) {
    final text =
        newChapterText(
          name: name,
          side: side,
          created: _now(),
          rootMoves: rootMoves,
        ) +
        games;
    return _store.create(ref, text);
  }

  static LibraryResult _createResult(store.CreateResult result) =>
      switch (result) {
        store.Created() => const LibraryDone(),
        store.Collision() => const LibraryNameTaken(),
        store.IoFailure(:final detail) => LibraryFailure(detail),
      };

  /// The side [chapters] train, from the first that can be read. Where none
  /// can it is White, which is what an unmarked chapter is.
  Future<Side> _sideOf(List<ChapterRef> chapters) async {
    for (final chapter in chapters) {
      if (await _store.open(chapter) case store.Opened(:final text)) {
        return chapterSide(text);
      }
    }
    return Side.white;
  }

  late final _changes = FileChanges(
    store: _store,
    saver: _saver,
    session: _session,
    books: _books,
  );

  late final _places = ChapterPlaces(
    files: _files,
    changes: _changes,
    repertoires: () => repertoires,
  );

  late final _imports = LibraryImports(
    store: _store,
    files: _files,
    root: _root,
    now: _now,
    named: _named,
  );

  late final _edits = FileEdits(
    store: _store,
    saver: _saver,
    session: _session,
    changes: _changes,
    lineTransfers: _lineTransfers,
  );

  /// The folder chapters are added to [into] in. A repertoire that is one
  /// `.pgn` directly under the root has none, so its file first moves into
  /// `<name>/` (training rows, books and the open chapter follow it) and
  /// that folder is the answer. A move that does not land is returned as
  /// the failure, and nothing is added.
  Future<(String, LibraryResult?)> _folderOf(RepertoireFolder into) async {
    if (!into.chapters.any((c) => c.path == into.path)) {
      return (into.path, null);
    }
    if (_unsaved(into.path) case final unsaved?) return (into.path, unsaved);
    final folder = p.join(_root, into.name);
    final moved = await _relocate(
      into.chapters.first.wholeFile,
      DocumentRef(p.join(folder, p.basename(into.path))),
    );
    return (folder, moved is LibraryDone ? null : moved);
  }

  /// The chapter at [ref] renamed or moved to [to].
  Future<LibraryResult> _relocate(ChapterRef ref, DocumentRef to) =>
      _changes.move(ref, to);

  /// The chapter at [ref] to the recovery folder.
  Future<LibraryResult> _remove(ChapterRef ref) => _changes.delete(ref);

  /// Recoverable: each chapter goes to the recovery folder through the store,
  /// so its training rows follow it there and come back with it. A chapter
  /// that refuses stops the delete where it is — the ones already gone are in
  /// recovery — and the folder stays, because the rest is still in it.
  ///
  /// A course file is listed once for each chapter it holds and goes to
  /// recovery once, whole.
  Future<LibraryResult> _deleteFolder(RepertoireFolder folder) async {
    final removed = await _removeFiles(folder.chapters);
    if (removed is LibraryDone &&
        !folder.chapters.any((c) => c.path == folder.path)) {
      await _files.removeIfEmpty(folder.path);
    }
    return removed;
  }

  /// The files of [chapters] to recovery one after another, stopping at the
  /// first that refuses.
  Future<LibraryResult> _removeFiles(Iterable<ChapterRef> chapters) async {
    final repointed = <records.RepointResult>[];
    final removed = <String>{};
    for (final chapter in chapters) {
      final file = chapter.wholeFile;
      if (!removed.add(file.path)) continue;
      final result = await _remove(file);
      if (result case LibraryDone(:final training)) {
        repointed.add(training);
        continue;
      }
      return LibraryStoppedAt(file.name, result);
    }
    return LibraryDone(training: foldedRepoint(repointed));
  }
}
