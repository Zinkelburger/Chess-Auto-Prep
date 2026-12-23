import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/study.dart';
import '../../chess/pgn/study_training.dart';
import '../../chess/training/line_order.dart';
import '../../chess/training/schedule.dart';
import '../../chess/training/sitting.dart';
import '../../chess/training/training_line.dart';
import '../../chess/training/training_options.dart';
import '../../storage/chapter_files.dart';
import '../../storage/document_ref.dart';
import '../../storage/document_repository.dart';
import '../../storage/pending_writes.dart';
import '../../storage/settings_store.dart';
import '../../storage/training_progress.dart';
import '../../storage/training_store.dart';
import '../../workspace/analysis/engine_analysis.dart';
import '../../workspace/board/board_claim.dart';
import '../../workspace/book/books.dart';
import '../../workspace/book/repertoire_catalog.dart';
import '../../workspace/document/document_session.dart';
import '../../workspace/latest.dart';
import 'lesson.dart';
import 'progress.dart';
import 'trainer_state.dart';
import 'trainer_words.dart' as words;
import 'training_scope.dart';
import 'training_selection.dart';

/// Training's owner, for Train in Repertoires and Study's Train tab: the
/// lines in scope with their progress, and the sitting being trained. In
/// Repertoires the [selection] says what is in scope; in Study it is the
/// document on the board.
///
/// It follows the document session, and trains what the chapter's file
/// holds or is about to ([DocumentSession.savedChapter]): moves held unsaved
/// on Read are not in the repertoire yet. A new chapter or scope reads the
/// progress again; an edit to the open chapter only works its lines out
/// again. Nothing is read until the tab asks ([show]), so a window where
/// nobody trains never reads the training files.
///
/// While a sitting runs the trainer holds the board ([board]) and pauses the
/// engine, whose lines would give the answers away.
///
/// Training never stands in the way of the documents it reads: a chapter
/// saved, renamed or deleted under a scope is read again afterwards, and
/// the workspace's own saves of the open chapter only move on the version
/// the progress writes against.
class Trainer extends ChangeNotifier {
  Trainer({
    required this._session,
    required this._chapters,
    required this._files,
    required this._analysis,
    required this._time,
    required this._books,
    RepertoireCatalog? catalog,
    PendingWrites? pendingWrites,
    this.settings,
  }) : selection = TrainingSelection(catalog, settings),
       pendingWrites = pendingWrites ?? PendingWrites(),
       _catalog = catalog {
    selection.addListener(_selectionChanged);
    settings?.addListener(_settingsChanged);
    _session.addListener(_follow);
    _savedRevision = _session.persistedRevision;
    _session.persistedChanges.addListener(_saved);
    _books.addListener(_bookChanged);
    _catalog?.addListener(_catalogChanged);
  }

  String? progressProblem;
  Future<void> changeProgress(Future<ProgressWrite> write) async {
    final result = await write;
    if (_disposed) return;
    progressProblem = result is ProgressWritten
        ? null
        : words.progressProblem(result, doing: 'save training progress');
    trained.value++;
    notifyListeners();
  }

  /// Counts the times progress may have changed outside a running lesson: a
  /// sitting ended, or lines were marked by hand.
  final trained = ValueNotifier(0);

  final TrainingSelection selection;

  /// What of the [selection] the lines were last read for.
  Object? _selected;
  Object? get _wantedSelection => selection.active
      ? (
          selection.scope,
          switch (selection.scope) {
            TrainScope.chapter => selection.chapter,
            TrainScope.repertoire => selection.root,
            TrainScope.book => null,
          },
        )
      : null;

  void _selectionChanged() {
    final wanted = _wantedSelection;
    if (wanted != _selected) {
      _selected = wanted;
      unawaited(_load(force: true));
    } else {
      notifyListeners();
    }
  }

  /// The lines a sitting may take: those of paused chapters never, and only
  /// the picked ones while lines are being chosen.
  List<TrainingLine> get availableLines {
    final state = _state;
    if (state is! TrainerReady) return const [];
    final paused = _pausedLines(state);
    return state.lines
        .where(
          (line) =>
              !paused.contains(line.key) &&
              (!selection.active ||
                  !selection.choosing ||
                  selection.picked.contains(line.key)),
        )
        .toList();
  }

  /// The lines of paused chapters, which no queue or due count takes.
  Set<LineKey> _pausedLines(TrainerReady state) => {
    if (selection.active)
      for (final c in state.chapters)
        if (selection.chapterPaused(c.ref))
          for (final line in c.lines) line.key,
  };

  /// How many lines of the scope are due, whichever are picked.
  int get scopeDueCount {
    final state = _state;
    if (state is! TrainerReady) return 0;
    final paused = _pausedLines(state);
    final progress = state.progress;
    return dueNow(
      [
        for (final line in state.lines)
          if (!paused.contains(line.key)) line,
      ],
      progress.reviews,
      progress.now,
    ).length;
  }

  /// Counts the due lines again: the window came back, perhaps on another
  /// day than it was left on.
  void refreshDue() {
    if (!_disposed && _state is TrainerReady) notifyListeners();
  }

  List<TrainingLine> get reviewLines {
    final state = _state;
    if (state is! TrainerReady) return const [];
    if (!options.reviewAll && selection.picked.isEmpty) {
      return dueNow(availableLines, state.progress.reviews, state.progress.now);
    }
    // Soonest due first, so a limit does not take the same lines each time.
    return soonestDue([
      for (final line in availableLines)
        if (line.yourMoves > 0 &&
            {
              LineStatus.learned,
              LineStatus.due,
            }.contains(state.progress.status(line)))
          line,
    ], state.progress.reviews);
  }

  final SettingsStore? settings;
  TrainingOptions get options => selection.options;
  void _settingsChanged() => notifyListeners();

  int sittingCount(int count, int limit) =>
      limit == 0 || count < limit ? count : limit;
  int get learnCount => sittingCount(untrainedCount, options.learnLimit);
  int get reviewCount => sittingCount(reviewLines.length, options.reviewLimit);

  final RepertoireCatalog? _catalog;
  final PendingWrites pendingWrites;
  final Books _books;

  int _catalogInputs = -1;

  /// A document under the scope was created, saved, moved or deleted, or
  /// the list was read again. The workspace's saves of the open chapter
  /// reach the lines through the session instead ([_follow], [_saved]),
  /// unless the file holds other chapters of the scope too; sections of the
  /// file outside the scope do not count.
  void _catalogChanged() {
    if (_state is TrainerIdle) return;
    final catalog = _catalog!;
    if (_catalogInputs == catalog.inputsRevision) {
      // The list read again may have named what is selected.
      if (selection.active) notifyListeners();
      return;
    }
    _catalogInputs = catalog.inputsRevision;
    final change = catalog.admittedChange;
    if (change != null) {
      if (!_inputs.any(change.touches)) return;
      if (_followedSave(change, catalog)) return;
    }
    if (_lesson case final lesson?
        when _state is TrainerReady &&
            (selection.active || (change == null && _retained))) {
      unawaited(_checkRetained(lesson, _state as TrainerReady));
      return;
    }
    unawaited(_load(force: true));
  }

  /// The files and folders the lines in scope are read from.
  Set<String> get _inputs => !selection.active
      ? {?(_retained ? _read?.ref : _session.source)?.path}
      : switch (selection.scope) {
          TrainScope.book => _books.inputs(_books.active),
          TrainScope.repertoire => {selection.root},
          TrainScope.chapter => {?selection.chapter?.path},
        };

  /// Whether [change] is the workspace's save of the open chapter, which
  /// [_saved] and [_follow] take in without reading anything again. A file
  /// that holds other chapters of the scope too is read again.
  bool _followedSave(DocumentChange change, RepertoireCatalog catalog) {
    final source = _retained && !selection.active
        ? _read?.ref
        : _session.source;
    if (source == null ||
        _session.source != source ||
        change.kind != DocumentChangeKind.saved ||
        change.path != source.path) {
      return false;
    }
    final state = _state;
    final chaptersAtPath = state is TrainerReady
        ? state.chapters.where((c) => c.ref.path == source.path).length
        : catalog.repertoires
              .expand((folder) => folder.chapters)
              .where((chapter) => chapter.path == source.path)
              .length;
    final game = _retained ? _read?.chapter?.game : _session.game;
    return game == null && chaptersAtPath <= 1;
  }

  Future<void> _checkRetained(Lesson lesson, TrainerReady state) async {
    final unchanged = await _chapters.unchanged(state.chapters);
    if (_disposed || !identical(_lesson, lesson) || unchanged) return;
    await _load(force: true);
  }

  /// The book in use as the last load saw it.
  (int, bool)? _bookSeen;

  final DocumentSession _session;
  Revision? _savedRevision;

  /// The workspace wrote the open chapter. Its progress writes against the
  /// new version from now on; a version the progress was not read against
  /// means the file changed some other way, and the scope is read again.
  void _saved() {
    final revision = _session.persistedRevision;
    // Closing the saver detaches its target before the session publishes its
    // scratch board. It is not a new source revision or a failed save.
    if (revision == null) return;
    final returning =
        _retained &&
        _lesson != null &&
        _session.source?.path == _read?.ref?.path;
    if (!returning &&
        revision == _savedRevision &&
        revision.nativeIdentity == _savedRevision?.nativeIdentity) {
      return;
    }
    _savedRevision = revision;
    final path = _session.source?.path;
    if (_read?.ref?.path != path) return;
    final state = _state;
    final receipt = _session.persistedChange;
    if (_retained &&
        _lesson != null &&
        state is TrainerReady &&
        receipt == null) {
      final original = state.chapters
          .where((c) => c.ref.path == path)
          .firstOrNull
          ?.revision;
      if (original == revision &&
          original?.nativeIdentity == revision.nativeIdentity) {
        return;
      }
    }
    if (path != null &&
        state is TrainerReady &&
        receipt != null &&
        state.progress.documentSaved(
          path,
          receipt.beforeRevision,
          receipt.committed,
        )) {
      _state = TrainerReady(
        chapters: [
          for (final c in state.chapters)
            (
              ref: c.ref,
              lines: c.lines,
              revision: c.ref.path == path ? revision : c.revision,
            ),
        ],
        progress: state.progress,
        study: state.study,
      );
      notifyListeners();
      return;
    }
    if (_state is! TrainerIdle) unawaited(_load(force: true));
  }

  final ScopeReader _chapters;
  final ProgressFiles _files;
  final EngineAnalysis _analysis;
  final TrainerTime _time;
  TrainerState _state = const TrainerIdle();

  /// Whether Study trains the whole study, or its open chapter alone.
  bool _wholeStudy = true;
  LineOrder _order = LineOrder.training;
  Lesson? _lesson;

  /// What was last read: the chapter on the board a load was for, which a
  /// later load or a newer chapter overtakes.
  ({ChapterRef? ref, bool wholeStudy, Chapter? chapter})? _read;

  /// Counts loads, so an older one that finishes late is not taken for the
  /// newest when both asked for the same thing.
  final _loads = Latest();

  /// The changes the last progress had accepted. Every load waits for them,
  /// also one that overtook the load that let that progress go.
  Future<void>? _written;

  /// Counts [trainLineThrough] requests: one that finishes after a newer
  /// one started must not replace the newer one's lesson.
  final _lineRequests = Latest();
  bool _disposed = false;

  /// The board while a sitting holds it; null otherwise.
  final board = ValueNotifier<BoardClaim?>(null);

  static const _pauseReason = 'Hidden while training';

  TrainerState get state => _state;

  /// How many lines of the scope a Review sitting takes now, and how many
  /// Learn has left to take.
  int get dueCount => _queue(dueNow).length;
  int get untrainedCount => _queue(toLearn).length;

  List<TrainingLine> _queue(
    List<TrainingLine> Function(
      List<TrainingLine>,
      Map<LineKey, Review>,
      DateTime,
    )
    queue,
  ) {
    final state = _state;
    if (state is! TrainerReady) return const [];
    final progress = state.progress;
    return queue(availableLines, progress.reviews, progress.now);
  }

  bool get wholeStudy => _wholeStudy;

  /// A study is a file opened one game at a time, independent of readiness.
  Chapter? get studyDocument =>
      !selection.active && _session.game != null ? _session.chapter : null;
  String? setStudySides(Chapter expected, Map<int, Side> sides) {
    if (!identical(expected, studyDocument)) {
      return 'The study changed. Choose the sides again.';
    }
    return _session.apply(
      (chapter) => setStudyTrainingSides(chapter, sides),
      writes: true,
    );
  }

  Lesson? get lesson => _lesson;

  /// Whether a sitting still has something to ask, running or paused.
  bool get underWay => _lesson != null && _lesson!.state is! SittingOver;

  /// The shown lesson position in its source chapter. Resolve membership by
  /// line identity, not game index: a course file can contain several sections,
  /// and an edit can remove a line while its fixed sitting is still running.
  LineToRead? get lessonToRead {
    final lesson = _lesson;
    final state = _state;
    if (lesson == null || state is! TrainerReady) return null;
    final line = state.lineOf(lesson.line.key);
    if (line == null) return null;
    return state.toRead(lesson.line, ReadIn.moves, ply: lesson.drill.shown);
  }

  /// How the tab lists the lines. Kept here, not in the list, so a sitting
  /// comes back to the order it left.
  LineOrder get order => _order;

  set order(LineOrder order) {
    if (order == _order) return;
    _order = order;
    notifyListeners();
  }

  /// Reads what the tab shows, if it has not been read for this chapter.
  void show() {
    if (_state is TrainerIdle) unawaited(_load());
  }

  /// Trains the document on the board: the whole study, or its open chapter.
  /// A sitting of Repertoires that is not over is kept until it is stopped.
  void trainStudy({bool whole = true}) {
    if (selection.active && underWay) return;
    selection.followDocument();
    if (whole == _wholeStudy) return;
    _wholeStudy = whole;
    unawaited(_load());
  }

  /// Reads the progress again: after another session changed it, or to
  /// try a file that could not be read. A book is read again with it.
  Future<void> reload() async {
    if (_trainsBook && !_disposed) {
      await (_books.canRetry ? _books.retry() : _books.load());
    }
    await _load(force: true);
    await _loadsSettled();
  }

  /// A sitting of the lines never trained, up to the configured limit: of
  /// the scope, or of the chapter [only].
  void learn({ChapterRef? only}) => _sit(SittingKind.learn, (_, progress) {
    final lines = toLearn(availableLines, progress.reviews, progress.now);
    return _limited(lines, only, options.learnLimit);
  });

  /// A sitting of the lines due now, up to the configured limit: of the
  /// scope, or of the chapter [only].
  void review({ChapterRef? only}) => _sit(
    SittingKind.review,
    (_, _) => _limited(reviewLines, only, options.reviewLimit),
  );

  List<TrainingLine> _limited(
    List<TrainingLine> lines,
    ChapterRef? only,
    int limit,
  ) {
    final state = _state;
    if (only != null && state is TrainerReady) {
      final own = {
        for (final chapter in state.chapters)
          if (chapter.ref == only)
            for (final line in chapter.lines) line.key,
      };
      lines = [
        for (final line in lines)
          if (own.contains(line.key)) line,
      ];
    }
    return lines.take(sittingCount(lines.length, limit)).toList();
  }

  /// Where the lines of [chapter] stand. Paused, it
  /// has nothing due.
  ({int learned, int due, int lines}) standing(ChapterLines chapter) {
    final state = _state;
    if (state is! TrainerReady) return (learned: 0, due: 0, lines: 0);
    final progress = state.progress;
    final counts = countsOf(chapter.lines, progress.reviews, progress.now);
    final due = counts[LineStatus.due]!;
    final learned = counts[LineStatus.learned]! + due;
    return (
      learned: learned,
      due: selection.chapterPaused(chapter.ref) ? 0 : due,
      lines: learned + counts[LineStatus.untrained]!,
    );
  }

  /// The chapter of the scope whose file has not taken every change made to
  /// it, so the lines here are not all of them; null when there is none.
  String? get unsaved {
    final state = _state;
    if (state is! TrainerReady) return null;
    for (final chapter in state.chapters) {
      final path = chapter.ref.path;
      final held = path == _session.source?.path
          ? _session.hasHeldEdits
          : _session.access.unsavedIn(path) != null;
      if (held) return chapter.ref.name;
    }
    return null;
  }

  /// What [unsaved] was when listeners last heard of it.
  String? _unsavedSaid;

  /// Starts a sitting over the opening book in use: the lines due, or with
  /// [due] false the ones never trained. False when there are none, or
  /// something else was asked for before they were read, or [wanted] no
  /// longer holds.
  Future<bool> startBook({required bool due, bool Function()? wanted}) async {
    final request = _lineRequests.begin();
    selection.showBook();
    show();
    await _loadsSettled();
    final state = _state;
    if (request.overtaken ||
        state is! TrainerReady ||
        !_trainsBook ||
        wanted?.call() == false) {
      return false;
    }
    if (!due) {
      learn();
    } else {
      _sit(SittingKind.review, (_, progress) {
        final lines = dueNow(availableLines, progress.reviews, progress.now);
        return _limited(lines, null, options.reviewLimit);
      });
    }
    return _lesson != null;
  }

  bool get _trainsBook =>
      selection.active && selection.scope == TrainScope.book;

  /// A retained row action selects its key in the current scope, never the
  /// old moves captured before a reload or document replacement.
  void trainLine(TrainingLine line) =>
      _sit(SittingKind.line, (lines, progress) {
        final current = lines
            .where((candidate) => candidate.key == line.key)
            .firstOrNull;
        return current == null || !_trainable(current, progress)
            ? const []
            : [current];
      });

  /// Whether a sitting can ask [line]: not a model game, not excluded, and
  /// with some of the user's moves in it.
  static bool _trainable(TrainingLine line, TrainingProgress progress) =>
      !line.modelGame &&
      line.yourMoves > 0 &&
      progress.status(line) != LineStatus.excluded;

  /// Trains the line of the chapter on the board that plays [sans] from its
  /// start, the shortest that can be trained when several do: a line sent
  /// from elsewhere, such as a trap from the Positions list. The chapter as
  /// it stands now is read first. False when no such line can be trained.
  Future<bool> trainLineThrough(List<String> sans) async {
    final request = _lineRequests.begin();
    if (_session.source case final open? when selection.active) {
      selection.showChapter(open);
    }
    await _load(force: true);
    await _loadsSettled();
    final state = _state;
    final open = _session.source;
    final source = open?.path;
    final start = _session.tree?.rootFen.position;
    if (request.overtaken || state is! TrainerReady || source == null) {
      return false;
    }
    if (start == null) return false;
    // A course file holds several chapters; only the open one's lines are
    // the chapter on the board. One opened by its path alone is the file.
    final chapter = state.chapters.where((c) => c.ref == open).firstOrNull;
    bool plays(TrainingLine line) =>
        line.key.source == source &&
        line.start.isAt(start) &&
        _trainable(line, state.progress) &&
        line.moves.length >= sans.length &&
        [for (final move in line.moves.take(sans.length)) move.san].join(' ') ==
            sans.join(' ');
    final holding = (chapter?.lines ?? state.lines).where(plays).toList()
      ..sort((a, b) => a.moves.length.compareTo(b.moves.length));
    if (holding.isEmpty) return false;
    trainLine(holding.first);
    return _lesson != null;
  }

  /// Waits out a read that a later change of chapter started meanwhile.
  /// Disposing the trainer ends the wait too: nothing will notify again.
  Future<void> _loadsSettled() async {
    while (!_disposed && _state is TrainerLoading) {
      final heard = Completer<void>();
      void listener() {
        if (!heard.isCompleted) heard.complete();
      }

      addListener(listener);
      _settling.add(heard);
      await heard.future;
      _settling.remove(heard);
      if (!_disposed) removeListener(listener);
    }
  }

  /// The waits [_loadsSettled] has open, which [dispose] ends.
  final _settling = <Completer<void>>{};

  bool _retained = false;

  /// What was on the board when the lesson last took it: a lesson is resumed
  /// over a scratch copy too, and only another document suspends it again.
  (int, Object?, int?)? _over;
  (int, Object?, int?) get _document =>
      (_session.generation, _session.source, _session.game);

  /// A navigation detour releases the board and pauses delays, not progress.
  void suspend() {
    final lesson = _lesson;
    if (lesson == null || lesson.suspended) return;
    _retained = true;
    lesson.suspend();
    board.value = null;
    _analysis.resume(this);
  }

  void resume() {
    final lesson = _lesson;
    if (lesson == null || !lesson.suspended) return;
    _analysis.pause(this, _pauseReason);
    _over = _document;
    lesson.resume();
  }

  /// Ends the sitting. A line not yet rated is left as it was.
  void leave() {
    final lesson = _lesson;
    if (lesson == null) return;
    lesson
      ..removeListener(_lessonChanged)
      ..dispose();
    _lesson = null;
    final retained = _retained;
    _retained = false;
    if (retained) {
      scheduleMicrotask(() {
        if (!_disposed && _lesson == null) _follow();
      });
    }
    board.value = null;
    _analysis.resume(this);
    trained.value++;
    notifyListeners();
  }

  void _sit(
    SittingKind kind,
    List<TrainingLine> Function(List<TrainingLine>, TrainingProgress) pick,
  ) {
    final state = _state;
    if (_disposed || state is! TrainerReady || state.progress.stale) return;
    // A line with none of the user's moves in it has nothing to ask.
    final lines = [
      for (final line in pick(state.lines, state.progress))
        if (line.yourMoves > 0) line,
    ];
    if (lines.isEmpty) return;
    leave();
    _lesson = Lesson(
      kind: kind,
      lines: lines,
      scope: state.lines,
      progress: state.progress,
      options: options,
    )..addListener(_lessonChanged);
    _analysis.pause(this, _pauseReason);
    _over = _document;
    _lessonChanged();
  }

  void _lessonChanged() {
    final lesson = _lesson;
    final held = board.value != null;
    board.value =
        lesson == null || lesson.suspended || lesson.state is SittingOver
        ? null
        : lesson.claim;
    if (board.value == null) _analysis.resume(this);
    if (held && lesson?.state is SittingOver) trained.value++;
    notifyListeners();
  }

  /// Keeps up with the session: another chapter reads everything again,
  /// an edit to this one works its lines out again. In Repertoires the
  /// [selection] says what is read, and an edit to a chapter of it works
  /// that chapter's lines out again. Studies retain all their
  /// training lines. With a sitting active, document detours suspend it and
  /// preserve the original source until it changes or Back to lines is chosen.
  void _follow() {
    if (unsaved case final name when name != _unsavedSaid) {
      _unsavedSaid = name;
      notifyListeners();
    }
    if (selection.active) {
      if (_lesson != null &&
          _session.source != _read?.ref &&
          _document != _over) {
        suspend();
      }
      final state = _state;
      if (state is TrainerReady &&
          _session.source != null &&
          _session.game == null &&
          state.chapters.any((c) => c.ref == _session.source) &&
          !identical(_session.savedChapter, _read?.chapter)) {
        _relined();
      }
      return;
    }
    final read = _read;
    final chapter = _session.savedChapter;
    if (_lesson != null &&
        (_session.source != read?.ref ||
            chapter?.game != read?.chapter?.game)) {
      if (_document != _over) suspend();
      return;
    }
    if (read == null ||
        _session.source != read.ref ||
        chapter?.game != read.chapter?.game) {
      if (_state is! TrainerIdle) unawaited(_load());
      return;
    }
    if (!identical(chapter, read.chapter)) {
      if (_state is TrainerReady) {
        _relined();
      } else if (_state is! TrainerIdle) {
        unawaited(_load(force: true));
      }
    }
  }

  /// Another book is in use, or the one in use was edited: a book being
  /// trained is read again.
  void _bookChanged() {
    final seen = (_books.revision, _books.current);
    if (seen == _bookSeen) return;
    _bookSeen = seen;
    if (_trainsBook && _state is! TrainerIdle) {
      unawaited(_load(force: true));
    }
  }

  /// The open chapter's lines again, after an edit: the progress stays.
  void _relined() {
    final state = _state;
    final chapter = _session.savedChapter;
    final ref = _session.source;
    if (state is! TrainerReady || chapter == null || ref == null) return;
    _read = (ref: ref, wholeStudy: _wholeStudy, chapter: chapter);
    final lines = _studyLines(chapter, ref);
    _state = TrainerReady(
      chapters: [
        for (final c in state.chapters)
          c.ref == ref
              ? (
                  ref: ref,
                  lines: lines,
                  revision: _session.trainingSourceRevision,
                )
              : c,
      ],
      progress: state.progress,
      study: state.study,
    );
    notifyListeners();
  }

  List<TrainingLine> _studyLines(Chapter chapter, ChapterRef ref) =>
      trainingLines(chapter, source: ref.path)
          .where(
            (line) =>
                selection.active || _wholeStudy || line.game == chapter.game,
          )
          .toList();

  Future<void> _load({bool force = false}) async {
    if (_disposed) return;
    final chapter = _session.savedChapter;
    final ref = _session.source;
    if (!selection.active && chapter?.game == null) _wholeStudy = true;
    final wanted = (ref: ref, wholeStudy: _wholeStudy, chapter: chapter);
    if (!force && _read == wanted && _state is! TrainerIdle) return;
    _read = wanted;
    final load = _loads.begin();
    // The sitting was over the progress this replaces; it ends with it, so
    // nothing writes through a copy the files have moved past.
    final previous = _state;
    leave();
    _become(const TrainerLoading());
    if (previous is TrainerReady) _written = previous.progress.settle();
    if (_written case final written?) await written;
    if (load.overtaken) return;
    _written = null;
    if (selection.active) return _loadSelected(load, chapter, ref);
    if (chapter == null || ref == null) {
      return _become(const TrainerEmpty(NothingToTrain.noChapter));
    }
    if (chapter.game != null &&
        !chapter.lines.any((line) => studyTrainingSide(line) != null)) {
      return _become(const TrainerEmpty(NothingToTrain.studyChapter));
    }
    final open = (
      ref: ref,
      lines: _studyLines(chapter, ref),
      revision: _session.trainingSourceRevision,
    );
    await _loaded(load, [open], study: chapter.game != null);
  }

  /// The chapters the [selection] names, the one on the board as it stands
  /// when it is one of them.
  Future<void> _loadSelected(
    Ticket load,
    Chapter? chapter,
    ChapterRef? ref,
  ) async {
    _selected = _wantedSelection;
    _bookSeen = (_books.revision, _books.current);
    final wanted = _wants();
    if (wanted == null) {
      return _become(const TrainerEmpty(NothingToTrain.noChapter));
    }
    final open = chapter != null && ref != null && chapter.game == null
        ? (
            ref: ref,
            lines: trainingLines(chapter, source: ref.path),
            revision: _session.trainingSourceRevision,
          )
        : null;
    // The chapter on the board needs no list to be trained: one that cannot
    // be read does not stand in its way.
    if (open != null &&
        selection.scope == TrainScope.chapter &&
        open.ref == selection.chapter) {
      return _loaded(load, [open]);
    }
    final (:chapters, :problem) = await _chapters.chaptersWhere(wanted, open);
    if (load.overtaken) return;
    if (problem != null) return _become(TrainerFailed.source(problem));
    if (chapters.isEmpty) {
      return _become(
        TrainerEmpty(
          _trainsBook ? NothingToTrain.emptyBook : NothingToTrain.noChapter,
        ),
      );
    }
    await _loaded(load, chapters);
  }

  /// Which chapters the [selection] takes in; null while it names none.
  bool Function(ChapterRef ref)? _wants() {
    switch (selection.scope) {
      case TrainScope.book:
        final book = _books.active;
        return (ref) => _books.contains(book, ref);
      case TrainScope.chapter:
        final chapter = selection.chapter;
        return chapter == null ? null : (ref) => ref == chapter;
      case TrainScope.repertoire:
        final root = selection.root;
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

  /// The progress of [chapters], read for the load [load] stands for.
  Future<void> _loaded(
    Ticket load,
    List<ChapterLines> chapters, {
    bool study = false,
  }) async {
    final observed = <String, Revision>{};
    for (final chapter in chapters) {
      final revision = chapter.revision;
      final previous = observed[chapter.ref.path];
      // Several course chapters may share a file. Mixing an open draft's
      // baseline with newer siblings cannot authorize either set of moves.
      if (revision == null ||
          (previous != null &&
              (previous != revision ||
                  previous.nativeIdentity != revision.nativeIdentity))) {
        if (load.current) {
          _become(
            const TrainerFailed(
              ProgressFailed(
                'The training source changed. Reopen the document before training.',
              ),
            ),
          );
        }
        return;
      }
      observed[chapter.ref.path] = revision;
    }
    final read = await _files.read({
      for (final c in chapters) c.ref.path,
    }, observed: observed);
    if (load.overtaken) return;
    _become(switch (read) {
      ProgressLoaded() => TrainerReady(
        chapters: chapters,
        study: study,
        progress: TrainingProgress(
          files: _files,
          loaded: read,
          time: _time,
          pendingWrites: pendingWrites,
        ),
      ),
      _ => TrainerFailed(read),
    });
    // An edit made while the files were read is in the lines too.
    _follow();
  }

  void _become(TrainerState state) {
    final was = _state;
    if (was is TrainerReady) was.progress.dispose();
    _state = state;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    // A load still reading is overtaken: it makes no progress to leak and
    // tells nobody.
    _loads.close();
    _lineRequests.close();
    selection.removeListener(_selectionChanged);
    selection.dispose();
    settings?.removeListener(_settingsChanged);
    _session.removeListener(_follow);
    _session.persistedChanges.removeListener(_saved);
    _books.removeListener(_bookChanged);
    _catalog?.removeListener(_catalogChanged);
    leave();
    final state = _state;
    if (state is TrainerReady) state.progress.dispose();
    board.dispose();
    trained.dispose();
    for (final waiting in _settling) {
      if (!waiting.isCompleted) waiting.complete();
    }
    super.dispose();
  }
}
