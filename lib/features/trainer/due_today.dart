import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../chess/training/schedule.dart';
import '../../chess/training/training_line.dart';
import '../../storage/chapter_files.dart';
import '../../storage/document_ref.dart';
import '../../storage/document_repository.dart';
import '../../storage/training_progress.dart';
import '../../storage/training_store.dart';
import '../../workspace/book/books.dart';
import '../../workspace/book/repertoire_catalog.dart';
import '../../workspace/latest.dart';
import 'trainer.dart';
import 'training_scope.dart';

/// How many lines are due now, in each repertoire and in the opening book in
/// use: what the list of repertoires says before anything is opened.
///
/// The schedule says which files have a line due, and only those are read,
/// so a large collection costs what today's work costs. Counted while the
/// list is on screen ([watch]) and no lesson runs, and again when a sitting
/// ends, the book or the list changes, or the window is returned to.
final class DueToday extends ChangeNotifier {
  DueToday({
    required this._trainer,
    required this._files,
    required this._reader,
    required this._catalog,
    required this._books,
    required this._now,
  }) {
    _trainer.trained.addListener(refresh);
    _trainer.selection.addListener(_pausesMayHaveChanged);
    _catalog.addListener(_listed);
    _books.addListener(_bookChanged);
  }

  final Trainer _trainer;
  final ProgressFiles _files;
  final ScopeReader _reader;
  final RepertoireCatalog _catalog;
  final Books _books;
  final DateTime Function() _now;

  Map<ChapterRef, int>? _due;

  /// Whether the training files could not be read, so nothing is known.
  bool get unreadable => _unreadable;
  bool _unreadable = false;

  /// How many lines are due in the opening book in use, or null until that
  /// is known.
  int? get inUse => _sum(_books.includes);

  /// How many lines of [repertoire] are due, or null until that is known.
  int? inRepertoire(RepertoireFolder repertoire) =>
      _sum(repertoire.chapters.contains);

  /// How many lines of the one chapter are.
  int? inChapter(ChapterRef chapter) => _sum((ref) => ref == chapter);

  int? _sum(bool Function(ChapterRef ref) wanted) {
    var sum = 0;
    for (final MapEntry(key: ref, value: due) in (_due ?? const {}).entries) {
      if (wanted(ref) && !_trainer.selection.chapterPaused(ref)) sum += due;
    }
    return _due == null ? null : sum;
  }

  /// The lines to ask of a file as last read, so one that did not change is
  /// not worked out again.
  final _read =
      <String, ({Revision revision, Map<ChapterRef, Set<LineKey>> lines})>{};

  final _counts = Latest();
  bool _watching = false;
  bool _disposed = false;

  /// Counts while [on]: the list is on screen.
  void watch(bool on) {
    if (on == _watching) return;
    _watching = on;
    if (on) unawaited(refresh());
  }

  Set<String> _pauses = const {};
  void _pausesMayHaveChanged() {
    final paused = _trainer.selection.options.pausedScopes;
    if (setEquals(paused, _pauses)) return;
    _pauses = paused;
    notifyListeners();
  }

  /// A chapter came, went or moved. One saved is counted with the next
  /// change of its progress, not with every move put in it.
  void _listed() {
    final change = _catalog.admittedChange;
    if (_due != null && change?.kind == DocumentChangeKind.saved) return;
    unawaited(refresh());
  }

  void _bookChanged() {
    if (_due != null) notifyListeners();
  }

  /// Counts again.
  Future<void> refresh() async {
    if (_disposed || !_watching || _trainer.underWay) return;
    final count = _counts.begin();
    final chapters = <String, List<ChapterRef>>{};
    for (final folder in _catalog.repertoires) {
      for (final ref in folder.chapters) {
        (chapters[ref.path] ??= []).add(ref);
      }
    }
    // Nothing to count before the first listing.
    if (chapters.isEmpty && _catalog.listing is! Repertoires) return;
    final read = await _files.recorded(chapters.keys.toSet());
    if (count.overtaken) return;
    if (_unreadable != (read is! ProgressLoaded)) {
      _unreadable = !_unreadable;
      notifyListeners();
    }
    if (read is! ProgressLoaded) return;
    final now = _now().toUtc();
    final waiting = <String, Set<LineKey>>{};
    for (final review in read.reviews.values) {
      if (review.excluded || review.untrained || !review.dueAt(now)) continue;
      (waiting[review.key.source] ??= {}).add(review.key);
    }
    final due = <ChapterRef, int>{};
    for (final MapEntry(key: path, value: keys) in waiting.entries) {
      final lines = await _linesOf(path, chapters[path] ?? const []);
      if (count.overtaken) return;
      for (final MapEntry(key: ref, value: own) in lines.entries) {
        due[ref] = own.intersection(keys).length;
      }
    }
    _due = due;
    notifyListeners();
  }

  /// The lines a sitting could ask of each chapter of the file at [path].
  Future<Map<ChapterRef, Set<LineKey>>> _linesOf(
    String path,
    List<ChapterRef> refs,
  ) async {
    final before = _read[path];
    final known =
        before != null && setEquals(before.lines.keys.toSet(), refs.toSet());
    final file = await _reader.linesAt(
      path,
      refs,
      known: known ? before.revision : null,
    );
    if (file == null) return const {};
    final chapters = file.chapters;
    if (chapters == null) return before!.lines;
    final lines = {
      for (final ref in refs) ref: <LineKey>{},
      for (final chapter in chapters)
        chapter.ref: {
          for (final line in chapter.lines)
            if (_asks(line)) line.key,
        },
    };
    _read[path] = (revision: file.revision, lines: lines);
    return lines;
  }

  static bool _asks(TrainingLine line) => !line.modelGame && line.yourMoves > 0;

  @override
  void dispose() {
    _disposed = true;
    _counts.close();
    _trainer.trained.removeListener(refresh);
    _trainer.selection.removeListener(_pausesMayHaveChanged);
    _catalog.removeListener(_listed);
    _books.removeListener(_bookChanged);
    super.dispose();
  }
}
