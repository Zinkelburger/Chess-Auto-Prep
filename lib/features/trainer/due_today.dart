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
/// The schedule says which files have a line due today or tomorrow, and only
/// those are read, so a large collection costs what its work costs. On a day
/// without any, the files of the book are read up to the first line never
/// trained ([anyNew]). Counted while the list is on screen ([watch]) and no lesson runs, and again when a sitting
/// ends, the book or the list changes, or the window is returned to. A save
/// recounts the one file it wrote, and only when that has a line due.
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

  Map<ChapterRef, _Days>? _due;

  /// Whether the training files could not be read, so nothing is known.
  bool get unreadable => _unreadable;
  bool _unreadable = false;

  /// The opening book in use; null while it is every repertoire.
  String? get bookName => _books.active.all ? null : _books.active.name;

  /// How many lines are due in the opening book in use, or null until that
  /// is known.
  int? get inUse => _sum(_books.includes, (days) => days.today);

  /// How many more come due tomorrow.
  int? get tomorrow => _sum(_books.includes, (days) => days.tomorrow);

  /// How many lines of [repertoire] are due, or null until that is known.
  int? inRepertoire(RepertoireFolder repertoire) =>
      _sum(repertoire.chapters.contains, (days) => days.today);

  /// How many lines of the one chapter are.
  int? inChapter(ChapterRef chapter) =>
      _sum((ref) => ref == chapter, (days) => days.today);

  /// Whether the opening book in use has a line never trained. Looked for only
  /// while none of it is due; null until that is known.
  bool? get anyNew => _anyNew;
  bool? _anyNew;

  /// Every row of the files counted, as last read.
  Map<LineKey, Review> _reviews = const {};
  final _looks = Latest();

  Future<void> _lookForNew() async {
    final look = _looks.begin();
    if (inUse != 0) return;
    var found = false;
    for (final MapEntry(key: path, value: refs) in _chapters().entries) {
      bool learnt(ChapterRef ref) =>
          _books.includes(ref) && !_trainer.selection.chapterPaused(ref);
      if (!refs.any(learnt)) continue;
      final lines = await _linesOf(path, refs);
      if (look.overtaken) return;
      found = lines.entries.any(
        (chapter) => learnt(chapter.key) && chapter.value.any(_isNew),
      );
      if (found) break;
    }
    if (found == _anyNew) return;
    _anyNew = found;
    notifyListeners();
  }

  bool _isNew(LineKey line) => switch (_reviews[line]) {
    final review? => review.untrained && !review.excluded,
    null => true,
  };

  /// The chapters listed, by file.
  Map<String, List<ChapterRef>> _chapters() {
    final chapters = <String, List<ChapterRef>>{};
    for (final folder in _catalog.repertoires) {
      for (final ref in folder.chapters) {
        (chapters[ref.path] ??= []).add(ref);
      }
    }
    return chapters;
  }

  int? _sum(bool Function(ChapterRef ref) wanted, int Function(_Days days) of) {
    final due = _due;
    if (due == null) return null;
    var sum = 0;
    for (final MapEntry(key: ref, value: days) in due.entries) {
      if (wanted(ref) && !_trainer.selection.chapterPaused(ref)) {
        sum += of(days);
      }
    }
    return sum;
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
    unawaited(_lookForNew());
  }

  /// A chapter came, went or moved, or was saved.
  void _listed() {
    final change = _catalog.admittedChange;
    final saved = _due != null && change?.kind == DocumentChangeKind.saved;
    unawaited(saved ? _saved(change!.path) : refresh());
  }

  /// The lines whose schedule says today, or tomorrow, by file, as last read:
  /// some may be in no chapter any more.
  Map<String, _Waiting> _waiting = const {};

  Future<void> _saved(String path) async {
    await _recount(path);
    // With one line to learn left, or none, the save may have made the other.
    if (!_disposed && _watching) await _lookForNew();
  }

  /// Counts the file at [path] again: lines may be gone from it, or be in a
  /// chapter called something else now.
  Future<void> _recount(String path) async {
    final due = _due;
    final keys = _waiting[path];
    if (due == null || keys == null || _disposed || !_watching) return;
    final count = _counts.now;
    final refs = [
      for (final folder in _catalog.repertoires)
        for (final ref in folder.chapters)
          if (ref.path == path) ref,
    ];
    final lines = await _linesOf(path, refs);
    if (count.overtaken) return;
    due
      ..removeWhere((ref, _) => ref.path == path)
      ..addAll(_dueIn(lines, keys));
    notifyListeners();
  }

  static Map<ChapterRef, _Days> _dueIn(
    Map<ChapterRef, Set<LineKey>> lines,
    _Waiting keys,
  ) => {
    for (final MapEntry(key: ref, value: own) in lines.entries)
      ref: (
        today: own.intersection(keys.today).length,
        tomorrow: own.intersection(keys.tomorrow).length,
      ),
  };

  void _bookChanged() {
    if (_due == null) return;
    notifyListeners();
    unawaited(_lookForNew());
  }

  /// Whether a lesson is being done: what it has covered is counted once it
  /// ends or is put down, which may be for days.
  bool get _running =>
      _trainer.underWay && !(_trainer.lesson?.suspended ?? false);

  /// Counts again.
  Future<void> refresh() async {
    if (_disposed || !_watching || _running) return;
    final count = _counts.begin();
    final chapters = _chapters();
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
    final waiting = <String, _Waiting>{};
    for (final review in read.reviews.values) {
      if (review.excluded || review.untrained) continue;
      final today = review.dueAt(now);
      if (!today && calendarDays(now, review.due!) != 1) continue;
      final file = waiting[review.key.source] ??= (today: {}, tomorrow: {});
      (today ? file.today : file.tomorrow).add(review.key);
    }
    final due = <ChapterRef, _Days>{};
    for (final MapEntry(key: path, value: keys) in waiting.entries) {
      final lines = await _linesOf(path, chapters[path] ?? const []);
      if (count.overtaken) return;
      due.addAll(_dueIn(lines, keys));
    }
    _waiting = waiting;
    _due = due;
    _reviews = read.reviews;
    notifyListeners();
    await _lookForNew();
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
    _looks.close();
    _trainer.trained.removeListener(refresh);
    _trainer.selection.removeListener(_pausesMayHaveChanged);
    _catalog.removeListener(_listed);
    _books.removeListener(_bookChanged);
    super.dispose();
  }
}

/// How many lines of a chapter are due, and how many more tomorrow.
typedef _Days = ({int today, int tomorrow});

/// The lines of a file that are.
typedef _Waiting = ({Set<LineKey> today, Set<LineKey> tomorrow});
