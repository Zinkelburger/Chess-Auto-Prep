part of 'document_session.dart';

/// The analysis board of a [DocumentSession]: the page that is up whenever
/// no file is, putting another one up in place of it or of a file, and the
/// edits made on it, which go no further than its memory.
final class _AnalysisPages {
  _AnalysisPages(this._session);

  final DocumentSession _session;

  /// The page up now, or to come back to when a file is; the window starts
  /// on it.
  var board = KeptBoard(analysisBoard(side: Side.white));

  /// See [DocumentSession.showAnalysisBoard].
  Future<bool> show(Chapter? fresh, CopySaved? copy, {bool passing = false}) {
    if (fresh == null) return restore(board, copy);
    final leftAsIs = _leftAsIs;
    _session._editors.commit();
    final reused =
        _session.isScratch && board.isBlank(_session._chapter) ||
        passing && board.isPassedBy;
    return _select(
      (reused ? board : KeptBoard(fresh))..passing = passing,
      fresh: fresh,
      copy: copy,
      leftAsIs: leftAsIs,
    );
  }

  Future<bool> restore(KeptBoard page, CopySaved? copy) =>
      _select(page, copy: copy, leftAsIs: _leftAsIs);

  /// Whether the file has words it has not taken before an editor hands its
  /// note over: the caller asked about those first, and the user said to
  /// leave them. A note handed over after this was not asked about.
  bool get _leftAsIs => !_session._saver.settled;

  /// [page] up, [fresh] in it if given, once the file up is all written.
  Future<bool> _select(
    KeptBoard page, {
    Chapter? fresh,
    CopySaved? copy,
    required bool leftAsIs,
  }) async {
    final session = _session;
    final saver = session._saver;
    if (session._disposed) return false;
    if (identical(page, board) && session.isScratch && fresh == null) {
      return true;
    }
    // Before the flush, which then writes what the words make of the file.
    if (!session._handedOver()) return false;
    final ticket = session._reads.begin();
    final file = !session.isScratch;
    if (file) await session._reads.switching(ticket, saver.flush);
    if (ticket.overtaken || !session.coveredBy(copy)) return false;
    // Words nobody was asked about that the file will not take keep it up,
    // where the screen says why, as they do when another file is asked for.
    if (file && !leftAsIs && !saver.settled) return false;
    session._setAsideUndo = file ? saver.setAsideUndo() : null;
    putAside();
    board = page;
    if (fresh != null) page.restart(fresh);
    putUp();
    return true;
  }

  /// Keeps the page up as it is, to be gone back to, before something else
  /// comes up in its place.
  void putAside() {
    final chapter = _session._chapter;
    if (chapter == null || !_session.isScratch) return;
    board
      ..chapter = chapter
      ..cursor = _session.cursor.value;
  }

  /// Shows [board] in place of whatever is up.
  void putUp() {
    final session = _session;
    session
      .._ended = session._held == null ? null : HeldEditsEnded.dropped
      .._held = null
      .._steps.forget()
      .._document += 1
      .._arrangement += 1
      .._shown = (chapter: board.chapter, view: null)
      .._file = null
      .._refused = null
      .._shownTo = null
      .._flipped = false
      .._saver.closed();
    session.cursor._place(board.cursor);
    session.notifyListeners();
  }

  /// An empty board in place of the file up: the one at hand when nothing
  /// was done on it, else a new one.
  void putUpEmpty() {
    if (!board.isBlank()) board = KeptBoard(analysisBoard(side: Side.white));
    putUp();
  }

  /// Takes [edited] in memory when the board is up, keeping the version it
  /// replaces for undo; nothing is written anywhere. False when a file is
  /// up and the edit is the saver's to write.
  bool takes(Chapter edited) {
    final before = _session._chapter;
    if (!_session.isScratch || before == null) return false;
    board.remember(before);
    _session._shown = (chapter: edited, view: null);
    return true;
  }
}
