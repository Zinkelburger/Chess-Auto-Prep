import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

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
import '../../storage/training_rows.dart' show reviewUnder;
import '../../storage/training_store.dart';
import '../../workspace/analysis/engine_analysis.dart';
import '../../workspace/board/board_claim.dart';
import '../../workspace/book/books.dart';
import '../../workspace/book/repertoire_catalog.dart';
import '../../workspace/document/document_session.dart';
import '../../workspace/latest.dart';
import 'lesson.dart';
import 'progress.dart';
import 'scope_source.dart';
import 'trainer_state.dart';
import 'trainer_words.dart' as words;
import 'training_queues.dart';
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
    this._documents,
    PendingWrites? pendingWrites,
    this.settings,
  }) : selection = TrainingSelection(catalog, settings),
       pendingWrites = pendingWrites ?? PendingWrites(),
       _catalog = catalog {
    _source = ScopeSource(
      session: _session,
      selection: selection,
      books: _books,
      catalog: catalog,
      reader: _chapters,
    );
    selection.addListener(_selectionChanged);
    settings?.addListener(_settingsChanged);
    _session.addListener(_follow);
    _savedRevision = _session.persistedRevision;
    _session.persistedChanges.addListener(_saved);
    _books.addListener(_bookChanged);
    _documents?.addListener(_followMove);
    _catalog?.addListener(_catalogChanged);
  }

  /// Why the last change asked for here was not saved; null once one is, or
  /// the progress is read again.
  String? get progressProblem => _progressProblem;
  String? _progressProblem;

  /// Takes [lines] out of every queue, or puts them back: one at a time,
  /// stopping at the first that is not saved.
  Future<void> setExcluded(
    List<TrainingLine> lines, {
    required bool excluded,
  }) async {
    for (final line in lines) {
      final saved = await _change({
        line.key.source,
      }, (progress) => progress.setExcluded(line, excluded: excluded));
      if (!saved) return;
    }
  }

  /// Puts [lines] on the schedule as known, or back to untrained, at once.
  Future<void> mark(List<TrainingLine> lines, {required bool known}) => _change(
    {for (final line in lines) line.key.source},
    (progress) => progress.mark(lines, known: known),
  );

  /// Makes [change] to the progress in use when it is made, not to one the
  /// caller saw before: that one may have been replaced, and a write through
  /// it would leave the screen and the file apart. When the files at [paths]
  /// are out of the scope by now, as when Undo comes after another chapter
  /// came up, their progress is read for this one change. Whether it was
  /// saved.
  Future<bool> _change(
    Set<String> paths,
    Future<ProgressWrite> Function(TrainingProgress progress) change,
  ) async {
    await _loadsSettled();
    if (_disposed) return false;
    final state = _state;
    final result = state is TrainerReady && paths.every(state.reads)
        ? await change(state.progress)
        : await _changeElsewhere(paths, change);
    if (_disposed) return false;
    _progressProblem = result is ProgressWritten
        ? null
        : words.progressProblem(result, doing: 'save training progress');
    trained.value++;
    notifyListeners();
    return result is ProgressWritten;
  }

  Future<ProgressWrite> _changeElsewhere(
    Set<String> paths,
    Future<ProgressWrite> Function(TrainingProgress progress) change,
  ) async {
    final observed = <String, Revision>{};
    for (final path in paths) {
      final file = await _chapters.linesAt(path, const []);
      if (file == null) return const ProgressFailed('its file is not there');
      observed[path] = file.revision;
    }
    final read = await _files.read(paths, observed: observed);
    if (read case final ProgressWrite failed) return failed;
    final progress = _progressOf(read as ProgressLoaded);
    final result = await change(progress);
    progress.dispose();
    // The scope may have come back to the file while this was written, with
    // rows read before it was.
    await _loadsSettled();
    if (_state case final TrainerReady ready when paths.any(ready.reads)) {
      await _readAgain();
    }
    return result;
  }

  /// Counts the times progress may have changed outside a running lesson: a
  /// sitting ended or was put down, or lines were marked by hand.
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
    if (_lesson != null && selection.following) {
      // The same chapters under new names: [_catalogChanged] follows them.
      _selected = wanted;
      notifyListeners();
    } else if (wanted != _selected) {
      _selected = wanted;
      unawaited(_load(force: true));
    } else {
      notifyListeners();
    }
  }

  /// What a sitting would take now.
  TrainingQueues get queues => TrainingQueues(_state, selection);

  /// Counts the due lines again: the window came back, perhaps on another
  /// day than it was left on.
  void refreshDue() {
    if (!_disposed && _state is TrainerReady) notifyListeners();
  }

  final SettingsStore? settings;
  TrainingOptions get options => selection.options;
  void _settingsChanged() => notifyListeners();

  final RepertoireCatalog? _catalog;
  final PendingWrites pendingWrites;
  final Books _books;

  final DocumentRepository? _documents;

  /// A file or folder went somewhere else, in or out of the scope and lesson
  /// or not: the schedules set aside for its lines go along, as the store
  /// moves the ones in use.
  void _followMove() {
    final change = _documents!.lastChange;
    if (change?.movedTo == null || _setAside.isEmpty) return;
    final moved = {
      for (final MapEntry(:key, :value) in _setAside.entries)
        if (change!.pathAfter(key.source) case final source)
          (source: source, id: key.id): reviewUnder(value, source),
    };
    _setAside
      ..clear()
      ..addAll(moved);
  }

  // How an edit of the open chapter, and then its save, arrive here. Three
  // listeners hear of it, in this order, each with the one part that is its
  // own and the field that stops it doing that part twice:
  //
  // 1. [_follow], from the session when the edit is made: the moves changed.
  //    The lines are worked out again over the same progress ([_relined]).
  //    [_read] holds the chapter they were worked out from, so the session
  //    speaking again of the same chapter does nothing.
  // 2. [_catalogChanged], from the repository when the file is written: a
  //    file under the scope changed. For the open chapter's own save there is
  //    nothing left to do ([_followedSave]); every other change reads the
  //    scope again. [_catalogInputs] is the change last handled, for the
  //    catalog speaks again when its listing comes in.
  // 3. [_saved], from the saver with the receipt: the file is at a new
  //    version. The progress writes against that one from now on.
  //    [_savedRevision] is the version last handled, for the saver speaks at
  //    every change of its state.
  //
  // A save is only the workspace's own if its receipt starts from the version
  // the progress was read against. If not, [_saved] reads the scope again.

  int _catalogInputs = -1;

  /// A document under the scope was created, saved, moved or deleted, or
  /// the list was read again. A file that holds other chapters of the scope
  /// besides the open one is read again after its save too; sections of the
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
      final inScope = switch (_state) {
        TrainerReady(:final chapters) => chapters.any(
          (chapter) => change.touches(chapter.ref.path),
        ),
        _ => false,
      };
      if (!inScope && !_inputs.any(change.touches)) return;
      if (_followedSave(change, catalog)) return;
    }
    unawaited(_readAgain(change));
  }

  /// The files and folders the lines in scope are read from.
  Set<String> get _inputs => selection.active
      ? _source.inputs
      : {?(_retained ? _read?.ref : _session.source)?.path};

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
    if (_state is! TrainerIdle) unawaited(_readAgain());
  }

  final ScopeReader _chapters;
  late final ScopeSource _source;
  final ProgressFiles _files;
  final EngineAnalysis _analysis;
  final TrainerTime _time;

  /// The schedules of the lines marked untrained since the app started,
  /// under the names their files have now ([_followMove]).
  final _setAside = <LineKey, Review>{};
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

  /// The board once a sitting is over and its recap is up: the last line's end
  /// or a missed move looked at. A step in the file gives the board back.
  final recap = ValueNotifier<BoardClaim?>(null);

  static const _pauseReason = 'Hidden while training';

  TrainerState get state => _state;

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
  void learn({ChapterRef? only}) =>
      _sit(SittingKind.learn, queues.toLearnNow(only: only));

  /// A sitting of the lines due now, up to the configured limit: of the
  /// scope, or of the chapter [only].
  void review({ChapterRef? only}) =>
      _sit(SittingKind.review, queues.toReviewNow(only: only));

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
  Future<bool> startBook({required bool due, bool Function()? wanted}) =>
      _overBook(wanted, (_) {
        due
            ? _sit(SittingKind.review, queues.toReviewNow(onlyDue: true))
            : learn();
        // What the caller counted is not there any more.
        if (_lesson == null) trained.value++;
      });

  /// Starts a sitting over the lines [pick] takes out of those of the opening
  /// book in use that can be trained, due or not, and leaves them chosen
  /// ([TrainingSelection.picked]) for another. False as for [startBook].
  Future<bool> startChosen(
    List<TrainingLine> Function(List<TrainingLine> book) pick, {
    bool Function()? wanted,
  }) => _overBook(wanted, (ready) {
    final lines = pick([
      for (final line in queues.available)
        if (_trainable(line, ready.progress)) line,
    ]);
    if (lines.isEmpty) return;
    selection
      ..chooseLines(true)
      ..pickAll([for (final line in lines) line.key]);
    _sit(SittingKind.review, byChapter(lines, scope: ready.lines));
  });

  /// Reads the opening book in use, then has [start] start a sitting over it.
  Future<bool> _overBook(
    bool Function()? wanted,
    void Function(TrainerReady ready) start,
  ) async {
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
    final before = _lesson;
    start(state);
    return _lesson != null && _lesson != before;
  }

  bool get _trainsBook =>
      selection.active && selection.scope == TrainScope.book;

  /// A retained row action selects its key in the current scope, never the
  /// old moves captured before a reload or document replacement.
  void trainLine(TrainingLine line) {
    final state = _state;
    if (state is! TrainerReady) return;
    final current = state.lineOf(line.key);
    if (current == null || !_trainable(current, state.progress)) return;
    _sit(SittingKind.line, [current]);
  }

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

  /// Whether the sitting was put down for another document at some time
  /// ([suspend]). From then until it ends the board says nothing of what is
  /// trained: that is the chapter last [_read], which what came up on the
  /// board meanwhile must not replace.
  bool _retained = false;

  /// What was on the board when the lesson last took it: a lesson is resumed
  /// over a scratch copy too, and only another document suspends it again.
  (int, Object?, int?)? _over;
  (int, Object?, int?) get _document =>
      (_session.generation, _session.source, _session.game);

  /// A navigation detour releases the board and pauses delays, not progress.
  /// A sitting that is over has nothing to come back to and is left.
  void suspend() {
    final lesson = _lesson;
    if (lesson == null || lesson.suspended) return;
    _retained = true;
    if (lesson.state is SittingOver) return leave();
    lesson.suspend();
    board.value = null;
    _analysis.resume(this);
    trained.value++;
  }

  /// The sitting goes on, over the lines as their files have them now. The
  /// chapter that came up on the board meanwhile was only looked at.
  void resume() {
    final lesson = _lesson;
    if (lesson == null || !lesson.suspended) return;
    if (_state case final TrainerReady ready) lesson.follow(ready.lines);
    if (lesson.state is SittingOver && lesson.recap.lines == 0) return leave();
    if (selection.active) selection.looksAt(_session.source);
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
    _ended = null;
    final retained = _retained;
    _retained = false;
    if (retained || _outgrown) {
      scheduleMicrotask(() {
        if (_disposed || _lesson != null) return;
        _outgrown ? unawaited(_load(force: true)) : _follow();
      });
    }
    board.value = null;
    _endRecap();
    _analysis.resume(this);
    trained.value++;
    notifyListeners();
  }

  void _sit(SittingKind kind, List<TrainingLine> lines) {
    final state = _state;
    if (_disposed || state is! TrainerReady || state.progress.stale) return;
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

  /// The sitting last seen to end.
  Lesson? _ended;

  void _lessonChanged() {
    final lesson = _lesson;
    final over = lesson?.state is SittingOver;
    // Told by the sitting, not by the board: the last line of a paused one can
    // go by as it is taken up again, before the board is held.
    final ended = over && !identical(lesson, _ended);
    if (ended) _ended = lesson;
    if (over && (ended || lesson!.looking != null)) _showRecap(lesson!.claim);
    board.value = lesson == null || lesson.suspended || over
        ? null
        : lesson.claim;
    if (board.value == null) _analysis.resume(this);
    if (ended) trained.value++;
    notifyListeners();
  }

  void _showRecap(BoardClaim claim) {
    if (recap.value == null) _session.cursor.addListener(_stepped);
    recap.value = claim;
    _analysis.show(claim);
  }

  /// The board goes back to the document; the recap itself stays up.
  void _stepped() {
    _endRecap();
    _lesson?.look(null);
  }

  void _endRecap() {
    if (recap.value == null) return;
    _session.cursor.removeListener(_stepped);
    recap.value = null;
    _analysis.show(null);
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
    if (_trainsBook && _state is! TrainerIdle) unawaited(_readAgain());
  }

  /// Whether the scope as read holds chapters only the sitting is about.
  bool _outgrown = false;

  /// The files or the book of the scope changed, by [change] when it is one
  /// the app made: they are read again. A sitting goes on over what they give
  /// now, under the names they have now, and is never ended by it; between
  /// sittings the scope is loaded afresh.
  Future<void> _readAgain([DocumentChange? change]) async {
    final lesson = _lesson;
    final state = _state;
    if (lesson == null || state is! TrainerReady) return _load(force: true);
    final scope = change == null ? state : _relocated(state, lesson, change);
    final load = _loads.begin();
    // First with the chapter on the board as it stands there. Where its file
    // is ahead of it, that is not one version of the file, so then all from
    // the files; twice, because a save can land between reading a file's
    // lines and its progress. A second miss loads the scope afresh.
    for (final board in [true, false, false]) {
      final chapters = await _sittingChapters(scope, onBoard: board);
      if (load.overtaken) return;
      final observed = _versions(chapters);
      if (chapters.isEmpty) break;
      if (observed == null) continue;
      final read = await scope.progress.readAgain(observed);
      if (load.overtaken) return;
      if (read is! ProgressLoaded) continue;
      _state = TrainerReady(
        chapters: chapters,
        progress: scope.progress,
        study: scope.study,
      );
      _progressProblem = null;
      _tookUp();
      return;
    }
    await _load(force: true);
  }

  /// The lines just read are the sitting's: at once while it runs, and when it
  /// goes on while it is paused, so an edit taken back meanwhile is as if it
  /// had never been.
  void _tookUp() {
    final lesson = _lesson;
    if (_state case final TrainerReady ready
        when lesson != null && !lesson.suspended) {
      lesson.follow(ready.lines);
    }
    notifyListeners();
  }

  /// [state] with its chapters called what [change] calls them, and the
  /// sitting and the progress with it.
  TrainerReady _relocated(
    TrainerReady state,
    Lesson lesson,
    DocumentChange change,
  ) {
    final moved = change.movedTo != null;
    if (!moved && change.renamed.isEmpty) return state;
    if (moved) {
      state.progress.relocated(change.pathAfter);
      lesson.relocated(change.pathAfter);
    }
    final read = _read;
    if (read?.ref case final ref?) {
      _read = (
        ref: change.chapterAfter(ref),
        wholeStudy: read!.wholeStudy,
        chapter: read.chapter,
      );
    }
    final now = TrainerReady(
      chapters: [
        for (final c in state.chapters)
          (
            ref: change.chapterAfter(c.ref),
            lines: [
              for (final line in c.lines)
                line.under(change.pathAfter(line.key.source)),
            ],
            revision: c.revision,
          ),
      ],
      progress: state.progress,
      study: state.study,
    );
    _state = now;
    return now;
  }

  /// What the sitting's chapters give now, and the scope's.
  Future<List<ChapterLines>> _sittingChapters(
    TrainerReady scope, {
    required bool onBoard,
  }) async {
    final read = _read;
    final chapter = _session.savedChapter;
    if (!selection.active) {
      final ref = read?.ref;
      if (ref == null) return const [];
      final up = _session.source == ref;
      final game = read!.chapter?.game;
      if (up && chapter?.game == game) {
        _read = (ref: ref, wholeStudy: read.wholeStudy, chapter: chapter);
      }
      return _source.study(
        ref,
        game: game,
        whole: read.wholeStudy,
        onBoard: onBoard,
      );
    }
    _bookSeen = (_books.revision, _books.current);
    if (onBoard && _session.source != null) {
      _read = (ref: _session.source, wholeStudy: _wholeStudy, chapter: chapter);
    }
    final (:chapters, :more) = await _source.held(
      scope.chapters,
      onBoard: onBoard,
    );
    _outgrown = more;
    return chapters;
  }

  /// The open chapter's lines again, after an edit: the progress stays.
  void _relined() {
    final state = _state;
    final chapter = _session.savedChapter;
    final ref = _session.source;
    if (state is! TrainerReady || chapter == null || ref == null) return;
    _read = (ref: ref, wholeStudy: _wholeStudy, chapter: chapter);
    final open = _source.board(whole: selection.active || _wholeStudy)!;
    _state = TrainerReady(
      chapters: [for (final c in state.chapters) c.ref == ref ? open : c],
      progress: state.progress,
      study: state.study,
    );
    _tookUp();
  }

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
    _outgrown = false;
    leave();
    _become(const TrainerLoading());
    if (previous is TrainerReady) _written = previous.progress.settle();
    if (_written case final written?) await written;
    if (load.overtaken) return;
    _written = null;
    if (selection.active) return _loadSelected(load);
    final open = _source.board(whole: _wholeStudy);
    if (chapter == null || open == null) {
      return _become(const TrainerEmpty(NothingToTrain.noChapter));
    }
    if (chapter.game != null &&
        !chapter.lines.any((line) => studyTrainingSide(line) != null)) {
      return _become(const TrainerEmpty(NothingToTrain.studyChapter));
    }
    await _loaded(load, [open], study: chapter.game != null);
  }

  /// The chapters the [selection] names, the one on the board as it stands
  /// when it is one of them.
  Future<void> _loadSelected(Ticket load) async {
    _selected = _wantedSelection;
    _bookSeen = (_books.revision, _books.current);
    final wanted = _source.wanted;
    if (wanted == null) {
      return _become(const TrainerEmpty(NothingToTrain.noChapter));
    }
    final (:chapters, :problem) = await _source.selected(wanted);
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

  /// The progress of [chapters], read for the load [load] stands for.
  Future<void> _loaded(
    Ticket load,
    List<ChapterLines> chapters, {
    bool study = false,
  }) async {
    final observed = _versions(chapters);
    if (observed == null) {
      if (load.overtaken) return;
      return _become(
        const TrainerFailed(
          ProgressFailed(
            'The training source changed. Reopen the document before training.',
          ),
        ),
      );
    }
    final read = await _files.read({
      for (final c in chapters) c.ref.path,
    }, observed: observed);
    if (load.overtaken) return;
    // What could not be saved is not in what was read.
    if (read is ProgressLoaded) _progressProblem = null;
    _become(switch (read) {
      ProgressLoaded() => TrainerReady(
        chapters: chapters,
        study: study,
        progress: _progressOf(read),
      ),
      _ => TrainerFailed(read),
    });
    // An edit made while the files were read is in the lines too.
    _follow();
  }

  TrainingProgress _progressOf(ProgressLoaded read) => TrainingProgress(
    files: _files,
    loaded: read,
    time: _time,
    pendingWrites: pendingWrites,
    setAside: _setAside,
  );

  /// The version of each file [chapters] were read from, or null when they
  /// are not of one: several course chapters may share a file, and mixing an
  /// open draft's baseline with newer siblings cannot authorize either set of
  /// moves.
  static Map<String, Revision>? _versions(List<ChapterLines> chapters) {
    final versions = <String, Revision>{};
    for (final (:ref, lines: _, :revision) in chapters) {
      final other = versions[ref.path];
      if (revision == null ||
          (other != null &&
              (other != revision ||
                  other.nativeIdentity != revision.nativeIdentity))) {
        return null;
      }
      versions[ref.path] = revision;
    }
    return versions;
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
    _documents?.removeListener(_followMove);
    leave();
    final state = _state;
    if (state is TrainerReady) state.progress.dispose();
    board.dispose();
    recap.dispose();
    trained.dispose();
    for (final waiting in _settling) {
      if (!waiting.isCompleted) waiting.complete();
    }
    super.dispose();
  }
}
