part of 'document_session.dart';

/// Undo and redo of a [DocumentSession]: one command each over whatever is
/// up — the analysis board's versions, the held edits' or the file's saves —
/// and putting what came back on screen.
///
/// Held edits lie on top of the file's saves: undo takes them back first and
/// goes on into the saves; redo goes the other way.
final class _DocumentSteps {
  _DocumentSteps(this._session);

  final DocumentSession _session;

  /// Held edits every one of which was taken back, so nothing is held: redo
  /// holds them again while the file still shows what they were made on.
  HeldEdits? _ahead;

  /// Where the cursor was before each undo and where the undo left it, so a
  /// redo comes back to the move it brings back.
  final _places = <({NodePath from, NodePath to})>[];

  /// Edits wait while a step reads the version it put back.
  bool restoring = false;

  bool get canUndo =>
      _session.takesHandEdits &&
      (_session.isScratch
          ? _session._analysis.board.canUndo
          : _session._held?.canUndo ?? _session._saver.canUndo);

  bool get canRedo {
    if (!_session.takesHandEdits) return false;
    if (_session.isScratch) return _session._analysis.board.canRedo;
    if (_session._held case final held?) return held.canRedo;
    return _session._saver.canRedo || _aheadHere;
  }

  /// Whether [_ahead] can be held now. On Edit nothing is held, so they wait
  /// for Read.
  bool get _aheadHere =>
      _ahead != null && (_session.holdsEdits || _session._readOnly != null);

  /// An edit was made, another document is up, or this one was read again:
  /// nothing taken back before can be put back.
  void forget([HeldEdits? ahead]) {
    _ahead = ahead;
    _places.clear();
  }

  /// The file is called [name] now, in every version stepped to. A chapter
  /// with a name of its own in it keeps that.
  void renamed(String name) {
    _session._held?.renamed(name);
    _ahead?.renamed(name);
  }

  /// Whether what is up may not be stepped through now: a copy of it is on
  /// its way out, or it takes no edits by hand, which the session says.
  bool _refuses() => _session.copyingOut || _session._onlyFollowed();

  Future<UndoResult> undo() async => _refuses() ? const UndoRefused() : _undo();

  Future<UndoResult> _undo() async {
    final before = _session.cursor.value;
    final result = _session.isScratch
        ? _onBoard(_session._analysis.board.takeBack)
        : _session._held == null
        ? await _saved(_session._saver.undo)
        : _undoHeld();
    if (result is Restored) {
      _places.add((from: before, to: _session.cursor.value));
    }
    return result;
  }

  Future<UndoResult> redo() async => _refuses() ? const UndoRefused() : _redo();

  Future<UndoResult> _redo() async {
    final result = _session.isScratch
        ? _onBoard(_session._analysis.board.putAgain)
        : _session._held == null && _session._saver.canRedo
        ? await _saved(_session._saver.redo)
        : _redoHeld();
    if (result is Restored && _places.isNotEmpty) {
      final place = _places.removeLast();
      if (_session.cursor.value == place.to) _session.cursor.goTo(place.from);
    }
    return result;
  }

  /// Retries a failed publication: an undo or redo that lost its answer
  /// restores the shown chapter, and an unanswered compound edit reads it
  /// again. The step was taken where edits by hand are, so it goes through
  /// in a mode that takes none.
  Future<void> retry() async {
    final saver = _session._saver;
    if (saver.retryNeedsUndo || saver.retryNeedsRedo) {
      if (_session.copyingOut) return;
      await (saver.retryNeedsUndo ? _undo() : _redo());
    } else if (saver.retryNeedsReload) {
      await _session.reloadFromDisk();
    } else {
      await saver.flush();
    }
  }

  /// Puts the file back as [step], the saver's undo or redo, says and shows
  /// what came back, on the chapter it was on. A refused step changes
  /// nothing and says so; one landing after the user left is still what its
  /// file holds, and the document on screen now is not touched.
  Future<UndoResult> _saved(Future<UndoResult> Function() step) async {
    final ref = _session._source;
    if (ref == null || _session._reads.pending != null || restoring) {
      return const UndoRefused();
    }
    final ticket = _session._reads.now;
    final result = await step();
    if (result case Restored(:final text) when _stillOn(ref, ticket)) {
      await _showRestored(_session._source!, ticket, text);
    }
    return result;
  }

  /// Whether the document [ref], up when [ticket] was taken, is still the
  /// one on screen: nothing was asked for in its place — it may have been
  /// renamed — or what was asked for has not arrived, and may never when
  /// its read fails. Either way the screen must show what its file holds.
  bool _stillOn(ChapterRef ref, Ticket ticket) =>
      !_session._disposed && (ticket.current || _session._source == ref);

  /// Shows [text], the version a step put back into the file of [ref], on
  /// the chapter the user was on: the game they were looking at, found by
  /// its bytes, and a course file's chapter found by its games when the step
  /// took back the name they were given.
  Future<void> _showRestored(ChapterRef ref, Ticket ticket, String text) async {
    final session = _session;
    final places = session._view?.places ?? const <int>[];
    restoring = true;
    final ({Chapter file, SectionView? view}) read;
    try {
      read = await readShown(
        ref,
        text,
        game: session.game,
        parsed: session._reads.parsed,
      );
    } finally {
      restoring = false;
    }
    if (!_stillOn(ref, ticket)) return;
    // Renamed while it was read: read again, so it shows its new name.
    if (session._source != ref) {
      return _showRestored(session._source!, ticket, text);
    }
    final view = read.view;
    final shown = view == null
        ? (
            chapter: gameAfterUndo(
              read.file,
              showingGameText(session._chapter),
            ),
            view: null,
          )
        : chapterAfterUndo(read.file, view, places);
    final before = session._chapter?.tree;
    session._shown = shown;
    session._arrangement++;
    session._follow(shown.view);
    // A refusal was about the version the step replaced.
    session._clearRefusal();
    session.cursor._place(
      before == null
          ? const NodePath.root()
          : samePathIn(before, shown.chapter.tree, session.cursor.value),
    );
    session.notifyListeners();
  }

  /// The file as it was before the last held edit; the first one taken
  /// back leaves the file as it is on disk, with nothing held.
  UndoResult _undoHeld() {
    final session = _session;
    final held = session._held!;
    if (!held.canUndo) return const UndoRefused();
    final before = session._shown!;
    final restored = held.takeBack();
    if (held.isEmpty) {
      _ahead = held;
      session._held = null;
      session._ended = HeldEditsEnded.discarded;
    }
    session._showHeld(before.chapter, restored);
    return Restored(writeChapter(restored.chapter));
  }

  /// The held edit last taken back, held again.
  UndoResult _redoHeld() {
    final session = _session;
    final held = session._held ?? (_aheadHere ? _ahead : null);
    final before = session._shown;
    if (held == null ||
        before == null ||
        !held.canRedo ||
        session._reads.pending != null ||
        restoring ||
        session._saver.undoing ||
        session._mustSettle ||
        // Saves undone and redone in between read the file again: the edits
        // belong on it only while it says what they were made on.
        !sameWords(fileOf(before), fileOf(held.current))) {
      return const UndoRefused();
    }
    final again = held.putAgain();
    session._held = held;
    session._ended = null;
    _ahead = null;
    session._saver.superseded();
    session._showHeld(before.chapter, again);
    return Restored(writeChapter(again.chapter));
  }

  /// The analysis board as [step] of its history leaves it. The side it is
  /// seen from is how the board is turned, not an edit, so it stays.
  UndoResult _onBoard(Chapter? Function([Chapter?]) step) {
    final session = _session;
    final before = session._chapter;
    if (before == null) return const UndoRefused();
    final version = step(before);
    if (version == null) return const UndoRefused();
    final shown = version.side == before.side
        ? version
        : withSide(version, before.side);
    session._shown = (chapter: shown, view: null);
    session._arrangement++;
    session.cursor._place(
      samePathIn(before.tree, shown.tree, session.cursor.value),
    );
    session.notifyListeners();
    return Restored(writeChapter(shown));
  }
}
