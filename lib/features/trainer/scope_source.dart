import 'package:path/path.dart' as p;

import '../../chess/training/training_line.dart';
import '../../storage/chapter_files.dart';
import '../../workspace/book/books.dart';
import '../../workspace/book/repertoire_catalog.dart';
import '../../workspace/document/document_session.dart';
import 'training_scope.dart';
import 'training_selection.dart';

/// The lines a [TrainingSelection] or the document on the board names: the
/// chapter on the board as the workspace has it, saved or on its way to be,
/// and every other one from its file.
final class ScopeSource {
  const ScopeSource({
    required this._session,
    required this._selection,
    required this._books,
    required this._catalog,
    required this._reader,
  });

  final DocumentSession _session;
  final TrainingSelection _selection;
  final Books _books;
  final RepertoireCatalog? _catalog;
  final ScopeReader _reader;

  /// The lines of the chapter on the board: all of them, or in a study taken
  /// one chapter at a time ([whole] false) that chapter's. Null while nothing
  /// is open.
  ChapterLines? board({bool whole = true}) {
    final chapter = _session.savedChapter;
    final ref = _session.source;
    if (chapter == null || ref == null) return null;
    return (
      ref: ref,
      lines: [
        for (final line in trainingLines(chapter, source: ref.path))
          if (whole || line.game == chapter.game) line,
      ],
      revision: _session.trainingSourceRevision,
    );
  }

  /// [board], when it is a repertoire's chapter and not one game of a file.
  ChapterLines? get _boardChapter =>
      _session.savedChapter?.game == null ? board() : null;

  /// The files and folders the selected lines are read from.
  Set<String> get inputs => switch (_selection.scope) {
    TrainScope.book => _books.inputs(_books.active),
    TrainScope.repertoire => {_selection.root},
    TrainScope.chapter => {?_selection.chapter?.path},
  };

  /// Which chapters the selection takes in; null while it names none.
  bool Function(ChapterRef ref)? get wanted {
    switch (_selection.scope) {
      case TrainScope.book:
        final book = _books.active;
        return (ref) => _books.contains(book, ref);
      case TrainScope.chapter:
        final chapter = _selection.chapter;
        return chapter == null ? null : (ref) => ref == chapter;
      case TrainScope.repertoire:
        final root = _selection.root;
        if (root.isEmpty) return null;
        // Older versions remembered the repertoires folder itself while a
        // PGN directly under it was open: that still trains those PGNs.
        final loose = root == _catalog?.root;
        return (ref) =>
            ref.path == root ||
            _catalog?.repertoireOf(ref.path) == root ||
            (loose && p.dirname(ref.path) == root);
    }
  }

  /// The chapters [wanted] takes, the one on the board as it stands there.
  Future<({List<ChapterLines> chapters, String? problem})> selected(
    bool Function(ChapterRef ref) wanted,
  ) async {
    final open = _boardChapter;
    // The chapter on the board needs no list to be trained: one that cannot
    // be read does not stand in its way.
    if (open != null &&
        _selection.scope == TrainScope.chapter &&
        open.ref == _selection.chapter) {
      return (chapters: [open], problem: null);
    }
    return _reader.chaptersWhere(wanted, open);
  }

  /// What the selection takes now and, with it, the [held] chapters a sitting
  /// still has lines of: taking a chapter out of the book does not take it out
  /// of a sitting under way. A file at the version it was held at is not
  /// worked out again. With [onBoard] false the chapter on the board is read
  /// from its file like the rest. [more] is whether any chapter is only
  /// [held].
  Future<({List<ChapterLines> chapters, bool more})> held(
    List<ChapterLines> held, {
    required bool onBoard,
  }) async {
    final wanted = this.wanted ?? (_) => false;
    final kept = {for (final chapter in held) chapter.ref};
    final (:chapters, problem: _) = await _reader.chaptersWhere(
      (ref) => wanted(ref) || kept.contains(ref),
      onBoard ? _boardChapter : null,
      known: held,
    );
    return (
      chapters: chapters,
      more: chapters.any((chapter) => !wanted(chapter.ref)),
    );
  }

  /// The study at [ref], or its chapter [game] alone: as the board has it when
  /// it is up there and [onBoard], else from its file.
  Future<List<ChapterLines>> study(
    ChapterRef ref, {
    required int? game,
    required bool whole,
    required bool onBoard,
  }) async {
    final chapter = _session.savedChapter;
    if (onBoard && _session.source == ref && chapter?.game == game) {
      return [?board(whole: whole)];
    }
    final read = await _reader.study(ref);
    if (read == null) return const [];
    return [
      (
        ref: ref,
        lines: [
          for (final line in read.lines)
            if (whole || line.game == game) line,
        ],
        revision: read.revision,
      ),
    ];
  }
}
