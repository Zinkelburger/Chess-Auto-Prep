import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../chess/fen.dart';
import '../../chess/pgn/analysis_board.dart';
import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/chapter_edit.dart' as edits;
import '../../chess/pgn/chapter_edits.dart' as edits;
import '../../chess/pgn/chapter_sections.dart';
import '../../chess/pgn/comment_edits.dart' as edits;
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/games_written.dart';
import '../../chess/pgn/line_edits.dart' as edits;
import '../../chess/pgn/tree_edit.dart';
import '../../chess/pv_text.dart';
import '../../chess/repetition.dart';
import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/compound_commit.dart';
import '../../storage/document_ref.dart';
import '../../storage/operation_id.dart';
import '../../storage/pgn_document_store.dart' as store;
import '../../storage/reference_change.dart';
import '../board/pointed_move.dart';
import '../latest.dart';
import '../reading/comment_line.dart';
import '../reading/line_folds.dart';
import 'document_access.dart';
import 'document_history.dart';
import 'document_projection.dart';
import 'document_saver.dart';
import 'parsed_files.dart';
import 'refused_notes.dart';
import 'session_results.dart';
import 'undo_history.dart';

part 'analysis_pages.dart';
part 'document_cursor.dart';
part 'document_reads.dart';
part 'document_steps.dart';
part 'external_document_edits.dart';

/// The active immutable chapter, file and edits. DocumentSaver owns
/// persistence and [DocumentCursor] where the reader is. The board, move list
/// and panels derive from here. This notifies for document changes, the cursor
/// for navigation, anyChange for both; a new chapter is in before its cursor.
final class DocumentSession extends ChangeNotifier {
  DocumentSession(this._store, this._saver) {
    _shown = (chapter: _analysis.board.chapter, view: null);
  }

  final store.PgnDocumentStore _store;
  final DocumentSaver _saver;
  final access = DocumentAccess();
  late final _reads = _DocumentReads(this);
  late final _steps = _DocumentSteps(this);
  late final _analysis = _AnalysisPages(this);
  late final externalEdits = ExternalDocumentEdits(this);

  /// What the shown draft was read from: training keeps to it, not its path.
  Revision? get persistedRevision => _saver.revision;
  Revision? get trainingSourceRevision => _saver.trainingSourceRevision;
  store.Receipt? get persistedChange => _saver.lastReceipt;
  Listenable get persistedChanges => _saver;
  SaveState get saveState => _saver.state;

  /// Active chapter and optional file/section projection, replaced atomically.
  ({Chapter chapter, SectionView? view})? _shown;

  Chapter? get _chapter => _shown?.chapter;
  SectionView? get _view => _shown?.view;

  /// The file the chapter came from and why it may not be written; null
  /// while the analysis board is up.
  ({ChapterRef ref, String? readOnly})? _file;

  ChapterRef? get _source => _file?.ref;
  String? get _readOnly => _file?.readOnly;

  /// Identity and undo history of the active temporary analysis tab.
  KeptBoard get analysisPage => _analysis.board;

  RetainedDraft? get retainedDraft => _held == null
      ? null
      : RetainedDraft(shown: _shown!, held: _held!, revision: _saver.revision!);

  /// What is on the board, and where in its file.
  ShownDocument? get shown => _shown;

  /// Restores a tab's unsaved changes against their original revision, on
  /// the part of the file that is up: a draft belongs to the whole file. A
  /// later save still checks that revision; external edits cannot be
  /// overwritten. The saves under them keep their undo while that revision
  /// is the file's. A chapter the changes left no line of gives way to one
  /// they have. The board keeps its game, or with [goThere] takes the draft's.
  void restoreDraft(RetainedDraft draft, {bool goThere = false}) {
    if (_source == null) return;
    final before = _chapter;
    final shown = _shown = _partUp(draft.shown, stay: !goThere);
    _named(shown.view);
    _held = draft.held;
    _ended = null;
    _steps.forget();
    _document++;
    _arrangement++;
    _shownTo = null;
    _clearRefusal();
    final undo = _saver.setAsideUndo();
    _saver.opened(_source!, draft.revision, readOnly: _readOnly);
    if (undo != null) _saver.restoreUndo(undo);
    // The cursor keeps its move on the game shown before, else its start.
    cursor._place(
      before != null && before.game == _chapter!.game
          ? samePathIn(before.tree, _chapter!.tree, cursor.value)
          : const NodePath.root(),
    );
    notifyListeners();
  }

  /// Takes the undo history of the file last put aside for another
  /// document, for its tab to keep; null when that file had none to keep or
  /// it was taken already. Good only for that file at that revision.
  SetAsideUndo? takeSetAsideUndo() {
    final undo = _setAsideUndo;
    _setAsideUndo = null;
    return undo;
  }

  SetAsideUndo? _setAsideUndo;

  /// Gives the file up now the history its tab kept, if the file is still
  /// what that history wrote; see [DocumentSaver.restoreUndo].
  bool restoreUndo(SetAsideUndo kept) =>
      _source?.path == kept.path && _saver.restoreUndo(kept);

  /// Where the reader is in the document, and a comment's line on the board.
  late final cursor = DocumentCursor._(
    () => tree,
    () => _shownTo,
    () => cursorStays,
    this,
  );

  /// Why the last edit did not happen; the standing refusal of a document
  /// opened to read comes from [_readOnly], so the two cannot disagree.
  EditRefused? _refused;
  NodePath? _shownTo;
  bool _flipped = false;

  /// Counts documents put up; a cancelled read leaves the one up, and this.
  /// A rename or move leaves it too: it is the same document under another
  /// name, and words typed for it are still its.
  int get generation => _document;
  int _document = 0;

  /// Changes whenever a game of the chapter on screen may stand elsewhere
  /// than it did: another document up or read again, another game of it
  /// shown, a line deleted, moved or put in another order, an undo. An edit
  /// that leaves every game where it was, as a move, a comment or the side
  /// does, keeps it, so what names a line by its game can tell whether it
  /// still names the same one.
  int get arrangement => _arrangement;
  int _arrangement = 0;

  bool _disposed = false;

  /// Edits to the open file shown but not written; null when there are none.
  HeldEdits? _held;

  /// Edits made while reading stay in memory; edits made while editing, and
  /// My games', autosave. Once held, all further edits join the draft
  /// until keepHeld or discardHeld, in any mode; a file this app may not
  /// write holds them too, to be kept as a copy.
  bool get holdsEdits => _handEdits == HandEdits.held;
  set holdsEdits(bool on) => handEdits = on ? HandEdits.held : HandEdits.edit;

  /// What an edit made by hand does to a file here, as the mode on screen
  /// says, and what has the board in place of the document, when it takes
  /// none in any mode. Words still in an editor when either changes go where
  /// they were typed to go.
  HandEdits get handEdits => _handEdits;
  HandEdits _handEdits = HandEdits.edit;
  set handEdits(HandEdits to) => _setRule(to, _askedRule.$2);
  BoardHold get boardHold => _boardHold;
  BoardHold _boardHold = BoardHold.none;
  set boardHold(BoardHold to) => _setRule(_askedRule.$1, to);

  /// The rule last asked for, which may be asked for again by who hears what
  /// came of the words handed over.
  (HandEdits, BoardHold) _askedRule = (HandEdits.edit, BoardHold.none);
  bool _changingRule = false;
  void _setRule(HandEdits edits, BoardHold hold) {
    _askedRule = (edits, hold);
    if (_changingRule || _askedRule == (_handEdits, _boardHold)) return;
    _changingRule = true;
    try {
      _editors.commit();
    } finally {
      _changingRule = false;
    }
    _handEdits = _askedRule.$1;
    _boardHold = _askedRule.$2;
    _forgetNotFollowed();
    notifyListeners();
  }

  /// Whether what is up takes edits made by hand at all, and whether it
  /// takes a drawing into the move's comment: while reading, only once there
  /// are changes to save, which the drawing is then one of. A document whose
  /// move is not on the board, or is shown only in part, takes neither.
  bool get takesHandEdits =>
      _boardHold == BoardHold.none && _shownTo == null && _modeTakesHandEdits;
  bool get takesDrawings =>
      takesHandEdits &&
      (isScratch ||
          (_chapter != null &&
              _readOnly == null &&
              (_handEdits == HandEdits.edit || hasHeldEdits)));
  bool get _modeTakesHandEdits => isScratch || _handEdits != HandEdits.none;

  /// Whether the document would take edits made by hand were its move on the
  /// board, as it will once what has the board lets go.
  bool get handEditsWait => _boardHold != BoardHold.none && _modeTakesHandEdits;

  /// Whether the cursor stays where it is: a lesson has the board, and a
  /// step in the document would not be seen.
  bool get cursorStays => _boardHold == BoardHold.lesson;

  /// True while a copy of what is up is on its way to a board of its own
  /// ([copyOut] until [copiedOut]). A move or an undo made meanwhile is
  /// meant for that copy, so the document takes neither: it would change
  /// the file the user just left.
  bool get copyingOut => _copiesOut > 0;
  int _copiesOut = 0;
  void copyOut() => _copiesOut++;
  void copiedOut() => _copiesOut--;

  /// Whether the file on the board has edits that are not on disk.
  bool get hasHeldEdits => _held != null;

  /// How the last held edits ended; null when the document on screen was
  /// put up with none to drop.
  HeldEditsEnded? get heldEditsEnded => _ended;
  HeldEditsEnded? _ended;

  Chapter? get chapter => _chapter;

  /// The chapter without its held edits: what its file holds, or will once
  /// the saves under way land. On the same game or section as [chapter], and
  /// the same object until that changes. Null when the file has none.
  Chapter? get savedChapter => switch (_held) {
    final held? => held.originalOn(game: game, section: _source?.section),
    null => _chapter,
  };

  /// Why the last edit did not happen, or null: it would write a game whose
  /// reading could not finish, words a PGN file cannot hold, or a file this
  /// app may not write. The next edit clears this, as does another document,
  /// except that a document opened to read says so until it is closed.
  EditRefused? get refusedEdit =>
      _refused ??
      refusedNoteAt(cursor.value)?.why ??
      switch (_readOnly) {
        final reason? => NotEditable(reason),
        null => null,
      };

  /// The note typed for the move at [at] that the document would not take,
  /// for its field to show again; [refusedNotes] are all those typed for a
  /// file, in whatever document.
  RefusedNote? refusedNoteAt(NodePath at) => _notes.at(at);
  Iterable<({String text, String file})> get refusedNotes => _notes.inFiles;
  late final _notes = RefusedNotes(
    chapter: () => _chapter,
    source: () => _source,
    board: () => analysisPage,
  );

  /// The user has put the note at [at] back as the document has it.
  void forgetRefusedNote(NodePath at) {
    if (!_notes.forget(at)) return;
    _clearRefusal();
    notifyListeners();
  }

  /// Why this document cannot be written, or null when it can.
  String? get readOnly => _readOnly;

  /// Whether the analysis board is up: a chapter no file holds, whose edits
  /// stay in memory and are lost with the window.
  bool get isScratch => _chapter != null && _source == null;

  /// Whether an edit can be taken back now, or one taken back made again:
  /// from the saver's receipts for a file, from memory on the analysis board
  /// and for held edits.
  bool get canUndo => _steps.canUndo;
  bool get canRedo => _steps.canRedo;

  /// The file the chapter was read from, and which game of it is on the
  /// board — null when its games are merged. A repertoire chapter is the
  /// file; a study chapter is one game. [openTicket] lapses at the next read.
  ChapterRef? get source => _source;
  Ticket get openTicket => _reads.now;

  int? get game => _chapter?.game;
  GameTree? get tree => _chapter?.tree;

  /// Captures the document after inline editors submit their current text.
  /// Exporters retain this immutable value across file dialogs and navigation.
  Chapter? snapshot() {
    _editors.commit();
    return _chapter;
  }

  /// Whether a leave that [copy] was written for may drop what is up: the
  /// copy holds exactly that. A leave with no copy has nothing to check.
  bool coveredBy(CopySaved? copy) {
    final copied = copy?.of;
    if (copied == null) return true;
    final now = snapshot();
    return now != null &&
        copied.beside == _source &&
        sameWords(now, copied.chapter);
  }

  /// Takes the editors' words on the way out of the document. False when
  /// it would not take them: they stay in their field with the reason on
  /// screen, and so does the document, rather than going with it.
  bool _handedOver() => _editors.commit();

  /// Asks editors to commit their text before saving or leaving the document,
  /// while their paths still name the moves the text was typed for.
  Listenable get committingEditors => _editors;
  final _editors = _Editors();

  /// Notifies for a cursor move and for everything the session notifies
  /// for: what a view of the position, rather than of the document, needs.
  /// One object for the session's life, so a widget rebuilt with it keeps
  /// its subscription.
  late final Listenable anyChange = Listenable.merge([
    this,
    cursor,
    cursor.commentLine,
  ]);

  /// Whatever changes the document, or how it is shown, puts the board back
  /// on the file: the line was read from a position that may be gone.
  @override
  void notifyListeners() {
    cursor.closeCommentLine();
    cursor.folds.follow();
    super.notifyListeners();
  }

  /// The side at the bottom of the board: the repertoire's side, or a study
  /// chapter's own orientation tag, turned over while the user has flipped
  /// the board. Opening another document turns it back.
  Side get orientation {
    final side = _chapter?.side ?? Side.white;
    return _flipped ? side.opposite : side;
  }

  bool get flipped => _flipped;

  /// While set, the game is shown only as far as this move: later moves and
  /// every note are hidden, the cursor cannot pass it, and the board plays
  /// nothing into the document, so a puzzle's answer is not one arrow key or
  /// glance away. Null shows everything. Another document or another game
  /// shows everything again; whoever hid the rest hides it again for it.
  NodePath? get shownTo => _shownTo;

  /// Shows the game only as far as [path], or all of it when null. A cursor
  /// past [path] is brought back to it.
  void showOnlyTo(NodePath? path) {
    if (path == _shownTo) return;
    if (_shownTo == null) _editors.commit();
    _shownTo = path;
    _forgetNotFollowed();
    notifyListeners();
    if (path != null && !path.startsWith(cursor.value)) cursor._place(path);
  }

  /// Turns the board over. On the analysis board, which no file says the
  /// side of, that changes sides: a search from it plays for the bottom. A
  /// lesson's board is turned to its line's side.
  void flip() {
    if (cursorStays) return;
    final chapter = _chapter;
    if (isScratch && chapter != null) {
      _shown = (chapter: withSide(chapter, chapter.side.opposite), view: null);
    } else {
      _flipped = !_flipped;
    }
    notifyListeners();
  }

  /// How many games the open file has when one of them is on the board;
  /// null for a merged chapter, which shows no one game.
  int? get gameCount => game == null ? null : _chapter?.lines.length;

  void nextGame() {
    if (game case final at?) showGame(at + 1);
  }

  void previousGame() {
    if (game case final at?) showGame(at - 1);
  }

  /// The comment on the move at [at], or the chapter's introduction at the
  /// root; machine tokens included.
  String? commentAt(NodePath at) =>
      at.isRoot ? tree?.rootComment : tree?.nodeAt(at)?.comment;

  /// The comment the file wrote before the move at [at], how a variation is
  /// introduced. Nothing edits it; it is shown so a note is not invisible.
  String? startingCommentAt(NodePath at) => tree?.nodeAt(at)?.startingComment;

  /// Reads [ref] through the store, so the session holds the revision every
  /// later save is checked against. [game] opens one game of the file as the
  /// whole document, as a study chapter is; null merges its games. Another
  /// chapter of the same file is another [open]: the draft of the one left
  /// goes to disk first, as when another file is opened. Another chapter or
  /// game of a file holding edits is shown with them in it, not read again:
  /// they are edits to the file, and stay held.
  ///
  /// Words the file has not taken are left with the document: the caller
  /// asked the user about them first, or the user said to throw them away.
  /// A [copy] written on the way out must still hold what is up when the
  /// document goes, or it stays and the user is asked again.
  Future<OpenResult> open(ChapterRef ref, {int? game, CopySaved? copy}) {
    if (_held != null && ref.path == _source!.path) {
      cancelOpening();
      return Future.value(_reads.part(ref, game));
    }
    return _reads.read(ref, game, copy);
  }

  /// [version] of the open file, on the part of it that is up.
  ShownDocument _partUp(ShownDocument version, {bool stay = true}) =>
      partLike(version, game: game, section: _source?.section, stay: stay);

  /// A newer navigation intent supersedes a read even if it stays here.
  void cancelOpening() => _reads.cancel();

  /// Throws the draft away and takes what is on disk: how a conflict ends
  /// when the user decides the other version wins. A chapter that version
  /// does not have, such as one renamed here, gives way to its nearest.
  Future<OpenResult> reloadFromDisk() async {
    final ref = _source;
    if (ref == null) return const OpenOvertaken();
    return _reads.again(ref, game);
  }

  /// The open document was renamed or moved: the same file with the same
  /// bytes, so only the name shown and the file saves go to change. A file
  /// moved takes the chapter of it that is open along.
  void relocated(ChapterRef ref) {
    final source = _source;
    if (source == null || _chapter == null) return;
    _editors.commit();
    final moved = ref.section == null && source.section != null
        ? source.inFile(ref.path)
        : ref;
    _notes.moved(source, moved);
    cursor.folds.renamed(source, moved);
    _file = (ref: moved, readOnly: _readOnly);
    _shown = renamedShown(_shown!, moved.fileName);
    _steps.renamed(moved.fileName);
    _saver.relocated(moved);
    notifyListeners();
  }

  /// The open document was deleted: an empty board comes up, not the analysis
  /// last up, which is another tab's; a document being read still arrives.
  void closed() {
    if (_source == null) return;
    _reads.drop(_source!.path);
    _editors.commit();
    _setAsideUndo = null;
    _analysis.putUpEmpty();
  }

  /// The analysis board as it was left or, given [board], [board] on a new
  /// one, or on the one up when nothing was played or edited on it. False
  /// when another document was asked for meanwhile, or the session went.
  /// [passing] is one of many positions looked at in turn: the next takes
  /// its place unless something was done on it. [into] is one passed by
  /// already whose place [board] takes when that is not the one up.
  Future<bool> showAnalysisBoard([
    Chapter? board,
    CopySaved? copy,
    bool passing = false,
    LookedAt? lookedAt,
    KeptBoard? into,
  ]) => _analysis.show(
    board,
    copy,
    passing: passing,
    lookedAt: lookedAt,
    into: into,
  );

  /// What the analysis board that is up was put up to look at, and for which
  /// chapter; null for any other document.
  LookedAt? get lookedAt => isScratch ? analysisPage.lookedAt : null;

  Future<bool> restoreAnalysisPage(KeptBoard page, [CopySaved? copy]) =>
      _analysis.restore(page, copy);

  /// Puts the game at [index] of the open file on the board without reading
  /// the file again: every game is in hand. Only a document shown one game
  /// at a time can do this. A waiting draft stays: it belongs to the file,
  /// not to the game on the board when it was typed.
  void showGame(int index) {
    if (!_isAnotherGame(index)) return;
    final taken = _editors.commit();
    // The words handed over are in the chapter now, so it is read again.
    if (!_isAnotherGame(index)) return;
    final chapter = _chapter!;
    _shown = (chapter: withGame(chapter, index), view: null);
    _arrangement++;
    _shownTo = null;
    if (taken) _clearRefusal();
    cursor._place(const NodePath.root());
    notifyListeners();
  }

  /// Whether [index] is another game of a file shown one game at a time.
  bool _isAnotherGame(int index) {
    final chapter = _chapter;
    if (chapter == null || chapter.game == null) return false;
    return index >= 0 && index < chapter.lines.length && index != chapter.game;
  }

  /// Plays [uci] from the cursor and follows it. A move already in the tree
  /// only moves the cursor; a new one is saved unless [existingOnly] is set.
  /// An illegal move is ignored — the board offers legal moves only — and one
  /// the chapter comes back without is logged rather than saved.
  void playMove(String uci, {bool existingOnly = false}) {
    final chapter = _chapter;
    if (chapter == null || _shownTo != null || copyingOut) return;
    // The board shows a comment's line, or what has it, not the cursor's
    // position.
    if (cursor.commentLine.value != null || _boardHold != BoardHold.none) {
      return;
    }
    // A move the chapter already holds writes nothing, so following it is
    // reading: a file this app may not write still shows its own lines.
    final here = edits.playedAlready(chapter, at: cursor.value, uci: uci);
    if (here != null) {
      cursor._place(here);
      return;
    }
    if (existingOnly) return;
    if (_editBlocked(byHand: true) != null) return;
    final added = edits.addMove(
      chapter,
      at: cursor.value,
      uci: uci,
      seed: newOperationId(),
    );
    switch (added) {
      case edits.MoveIllegal():
        return;
      case edits.MoveRefused(:final reason):
        log.w('move ${_source?.path}', reason);
        _refused = const LineNotWhole();
        notifyListeners();
        return;
      case edits.MoveNotWritten():
        log.e('move ${_source?.path}', 'the chapter came back without $uci');
        _refused = const MoveLost();
        notifyListeners();
        return;
      case edits.MoveAdded(chapter: final edited, :final path, :final written):
        _clearRefusal();
        if (!identical(edited, chapter)) _replace(edited, written);
        cursor._place(path);
        notifyListeners();
    }
  }

  /// Writes [text] as the comment on the move at [at], or as the chapter's
  /// introduction at the root. The path is the caller's, not the cursor's,
  /// so words typed under one move cannot land on another. Text that leaves
  /// the file as it is changes nothing; a game reading could not finish, or
  /// words a PGN file cannot hold, are refused and [refusedEdit] says so.
  /// False when the document did not take the words; [refusedNoteAt] has them
  /// then.
  bool setComment(NodePath at, String? text) {
    if (_disposed) return false;
    // Refused already: that this mode takes no note is not what is wrong.
    if (!takesHandEdits && refusedNoteAt(at)?.text == text) return false;
    final refused = _editors._refusals;
    _commentEdit(
      'comment',
      (chapter) => edits.setComment(chapter, at: at, text: text),
      quietWhenSame: true,
    );
    if (refused == _editors._refusals) {
      _notes.forget(at);
      return true;
    }
    if (_refused ?? refusedEdit case final why? when text != null) {
      _notes.keep(at, text, why);
    }
    return false;
  }

  /// Puts the glyph [nag] on the move at [at] in place of the one it had, or
  /// takes it away when [nag] is null: the six marks a reader prints after a
  /// move, and nothing else about it.
  void setGlyph(NodePath at, int? nag, {bool position = false}) => _commentEdit(
    'glyph',
    (chapter) => edits.setGlyph(chapter, at: at, nag: nag, position: position),
  );

  /// Puts the bare token [marker] on the move at [at], or takes it away. A
  /// marker says something about the move rather than to the reader — a quiz
  /// starts here — so the words on it are left alone; everything else is a
  /// comment edit, with the same games written and the same refusals.
  void setMarker(NodePath at, String marker, {required bool on}) =>
      _commentEdit(
        'mark $marker in',
        (chapter) => edits.setMarker(chapter, at: at, marker: marker, on: on),
      );

  /// Makes a comment, glyph or marker edit, named [what] in the log. One
  /// that changes nothing is [quietWhenSame] unless it clears a refusal.
  void _commentEdit(
    String what,
    edits.CommentResult Function(Chapter chapter) edit, {
    bool quietWhenSame = false,
  }) {
    final chapter = _chapter;
    if (chapter == null || _editBlocked(byHand: true) != null) {
      return _editors.refuse();
    }
    final hadRefusal = refusedEdit != null;
    switch (edit(chapter)) {
      case final edits.CommentRefused refusal:
        log.w('$what ${_source?.path}', refusalDetail(refusal));
        _refused = refusalOf(refusal);
        _editors.refuse();
      case edits.CommentWritten(chapter: final edited, :final written):
        _clearRefusal();
        if (!identical(edited, chapter)) {
          _replace(edited, written);
        } else if (quietWhenSame && !hadRefusal) {
          return;
        }
    }
    notifyListeners();
  }

  /// Why an edit may not happen now, or null: one made [byHand] where the
  /// file is only followed, a read-only file, or an undo going out, which
  /// edits wait for unless Save hands them over to write.
  String? _editBlocked({bool hold = false, bool byHand = false}) {
    if (byHand && _onlyFollowed()) return 'the file is only followed here';
    if (_readOnly case final reason? when !holdsEdits) {
      // What is left is the standing refusal, which says why.
      _refused = null;
      notifyListeners();
      return reason;
    }
    if (_mustSettle) {
      return _editRefused('the chapter must finish saving or be read again');
    }
    if (_steps.restoring ||
        (_saver.undoing && (hold || holdsEdits) && !_editors.saving)) {
      return _editRefused('an undo is still putting the chapter back');
    }
    return null;
  }

  /// Whether the document takes no edit made by hand now, which it says.
  bool _onlyFollowed() {
    if (takesHandEdits) return false;
    _refused = _boardHold == BoardHold.aside && _modeTakesHandEdits
        ? const BoardOffTheFile()
        : const FileOnlyFollowed();
    notifyListeners();
    return true;
  }

  /// Drops what [_onlyFollowed] said: the rule is another one now.
  void _forgetNotFollowed() {
    if (_refused is FileOnlyFollowed || _refused is BoardOffTheFile) {
      _refused = null;
    }
  }

  /// Whether the file has a command to finish, or to be read again after,
  /// before anything more is made of the chapter on screen.
  bool get _mustSettle =>
      _saver.referencesPending || _saver.state is DocumentFollowing;

  /// Forgets the last refusal; the standing one of a document opened to
  /// read stays ([refusedEdit]).
  void _clearRefusal() => _refused = null;

  /// Takes the last edit back: a held one while there are any, else the
  /// file's last save, or the analysis board's last change. A refused undo
  /// changes nothing and says so.
  Future<UndoResult> undo() => _steps.undo();

  /// Makes the edit last taken back again, until another edit is made.
  Future<UndoResult> redo() => _steps.redo();

  /// Retries a failed publication, putting on screen what it brings back.
  Future<void> retrySave() => _steps.retry();

  /// Writes the held edits as one save; false when they stay held.
  bool keepHeld() {
    _editors.commit(saving: _readOnly == null && _saver.takesWords);
    _saveHeld();
    return _held == null;
  }

  void _saveHeld() {
    final held = _held;
    if (held == null || _readOnly != null || !_saver.takesWords) return;
    _held = null;
    _ended = HeldEditsEnded.kept;
    _steps.forget(held.onceKept());
    // An edit that gave the file a chapter took the board to it, and the
    // saver waited for the edits to be kept before going there too.
    if (_source case final ref?) _saver.relocated(ref);
    _saver.save(held.text, held.scope);
    notifyListeners();
  }

  /// Throws the held edits away and shows the file as it is on disk.
  void discardHeld() {
    _editors.commit();
    final held = _held;
    if (held == null) return;
    final before = _shown!.chapter;
    _held = null;
    _ended = HeldEditsEnded.discarded;
    _steps.forget();
    _showHeld(before, _partUp(held.original));
  }

  /// Shows [version], where a held edit was made or taken back.
  void _showHeld(Chapter before, ShownDocument version) {
    final shown = _shown = _partUp(version, stay: false);
    _arrangement++;
    _named(shown.view);
    // With nothing held any more the saver goes to the chapter up as well.
    if (_held == null) _saver.relocated(_source!);
    _clearRefusal();
    cursor._place(samePathIn(before.tree, shown.chapter.tree, cursor.value));
    notifyListeners();
  }

  void _show(
    Chapter chapter,
    ChapterRef ref,
    Revision revision,
    String? readOnly, {
    SectionView? view,
  }) {
    _analysis.putAside();
    // Opening the same file again (another game of a study) keeps its
    // history; the saver refuses it back when the file changed meanwhile.
    final carried = _source == ref ? _saver.setAsideUndo() : null;
    _setAsideUndo = _source != null && _source != ref
        ? _saver.setAsideUndo()
        : null;
    _putUp(
      (chapter: chapter, view: view),
      file: (ref: ref, readOnly: readOnly),
      cursor: edits.startPath(chapter),
      writer: () {
        _saver.opened(ref, revision, readOnly: readOnly);
        if (carried != null) _saver.restoreUndo(carried);
      },
    );
  }

  /// The one way another document takes the board: [shown], read from [file]
  /// or on the analysis board when that is null. What belonged to the
  /// document before it goes: held edits, steps, a refusal, how its board was
  /// turned and how far it was shown. [writer] points the saver at the new
  /// one, once the session names it and before anyone hears of it.
  void _putUp(
    ShownDocument shown, {
    required ({ChapterRef ref, String? readOnly})? file,
    required NodePath cursor,
    required VoidCallback writer,
  }) {
    _ended = _held == null ? null : HeldEditsEnded.dropped;
    _held = null;
    _steps.forget();
    _document++;
    _arrangement++;
    _shown = shown;
    _file = file;
    _flipped = false;
    _shownTo = null;
    _clearRefusal();
    writer();
    this.cursor._place(cursor);
    notifyListeners();
  }

  /// Shows [edited] and puts it on disk, saying which games the edit wrote.
  /// The scope is what the edit reported, never what the text turned out to
  /// look like: that would agree with the text, and the store would have
  /// nothing to refuse.
  void _replace(Chapter edited, GamesWritten written) {
    if (_analysis.takes(edited)) return;
    final before = _chapter!;
    _land(
      landing(
        before,
        _view,
        edited,
        GamesArranged.of(written, before: before.lines.length),
        written: written,
      ),
    );
  }

  /// Shows what [edit] made of the open chapter and writes the games it says
  /// it wrote. Answers why it did not happen, or null when it did.
  ///
  /// Public: a mode's own edits (a study's chapters are the file's games) go
  /// to disk through this one path, not a second writer. They move whole
  /// games, so the cursor follows the moves it was on, not its path, and an
  /// edit that changes which game is the chapter moves the board with it.
  ///
  /// A document change with [writes] (such as a chapter rename) takes held
  /// edits to disk with it once the change is accepted for writing. [hold]
  /// keeps the edit in the draft whatever the mode up now says: what began
  /// while reading is not written because another mode came up meanwhile.
  /// One made [byHand] is refused where the file is only followed.
  String? apply(
    edits.ChapterEdit Function(Chapter chapter) edit, {
    ReferenceChanges? references,
    bool writes = false,
    bool hold = false,
    bool byHand = false,
  }) {
    if (writes && _held != null && _readOnly == null) _editors.commit();
    final chapter = _chapter;
    if (chapter == null) return 'there is nothing open to edit';
    if (_editBlocked(hold: hold, byHand: byHand) case final reason?) {
      return reason;
    }
    switch (edit(chapter)) {
      case edits.ChapterUnchanged():
        return null;
      case edits.ChapterEditRefused(:final reason):
        return _editRefused(reason);
      case edits.ChapterEdited(chapter: final edited, :final games):
        if (!_analysis.takes(edited)) {
          final reason = _land(
            withReferenceChanges(
              landing(chapter, _view, edited, games),
              references,
            ),
            writes: writes,
            hold: hold,
          );
          if (reason != null) return reason;
        }
        if (!games.keepsPlaces) _arrangement++;
        _clearRefusal();
        cursor._place(samePathIn(chapter.tree, _chapter!.tree, cursor.value));
    }
    notifyListeners();
    return null;
  }

  /// Where the games at [games] of the open chapter sit in its file: the
  /// same indexes when the chapter is the whole file.
  Set<int> placesInFile(Set<int> games) => _view?.placesOf(games) ?? games;

  /// Makes [edit] to the whole file the open chapter is in — a course
  /// file's chapters named, renamed, taken out — through the one path every
  /// edit takes. [section] is the chapter to show after it, when the edit
  /// renamed the open one. Answers why it did not happen, or null.
  ///
  /// It changes what the library lists, so it is written at once, on Read
  /// too, and refused while edits are held: it would take them along.
  String? applyToFile(
    edits.ChapterEdit Function(Chapter file) edit, {
    String? section,
    ReferenceChanges? references,
  }) {
    if (_held != null) {
      return _editRefused(DocumentAccess.unsavedFirst(_source!.fileName));
    }
    if (_readOnly case final reason? when holdsEdits) {
      return _editRefused(reason);
    }
    // A file of one chapter may come out of the edit with its games naming
    // one, which the lines added after it have to name as well.
    final chapter = _chapter;
    final whole = chapter != null && chapter.game == null && !isScratch;
    final view = _view ?? (whole ? sectionView(chapter, null) : null);
    if (view == null) {
      return apply(
        (file) => onItsGame(edit(file), file.game),
        references: references,
        writes: true,
      );
    }
    if (_editBlocked() case final reason?) return reason;
    switch (edit(view.file)) {
      case edits.ChapterUnchanged():
        return null;
      case edits.ChapterEditRefused(:final reason):
        return _editRefused(reason);
      case edits.ChapterEdited(chapter: final edited, :final games):
        _clearRefusal();
        final before = view.chapter.tree;
        final from = _source;
        final landed = fileLanding(
          view.file,
          edited,
          games,
          section ?? view.section,
        );
        _land(withReferenceChanges(landed, references), writes: true);
        if (section != null && from != null) {
          _notes.moved(from, _source!);
          cursor.folds.renamed(from, _source!);
        }
        if (!games.keepsPlaces) _arrangement++;
        cursor._place(samePathIn(before, _chapter!.tree, cursor.value));
    }
    notifyListeners();
    return null;
  }

  String _editRefused(String reason) {
    log.w('edit ${_source?.path}', reason);
    _refused = EditNotWritten(reason);
    notifyListeners();
    return reason;
  }

  /// Writes [landed] and shows what it says to show, following a course
  /// file's chapter to the one shown. Answers why nothing was written, or null.
  String? _land(Landing? landed, {bool writes = false, bool hold = false}) {
    if (landed == null) {
      return _editRefused('a new line could not be given its chapter name');
    }
    if (writes) _saveHeld();
    _steps.forget();
    if (_held case final held?) {
      held.add(_shown!, landed);
      _saver.superseded();
    } else if ((hold || holdsEdits) && !(writes && _readOnly == null)) {
      _held = HeldEdits(_shown!, landed);
      _saver.superseded();
    } else {
      _saver.save(landed.text, landed.scope);
    }
    _shown = (chapter: landed.chapter, view: landed.view);
    _follow(landed.view);
    return null;
  }

  /// The chapter on the board is now [view]'s. When that is another chapter
  /// of the open file than the one the session was on, the session and the
  /// saver follow it, under its name.
  void _follow(SectionView? view) {
    if (!_named(view)) return;
    _arrangement++;
    // Held edits have not given the file that chapter yet: the saver goes
    // to it when they are kept.
    if (_held == null) _saver.relocated(_source!);
  }

  /// Names the document after [view], the chapter of its file now on the
  /// board; with none, the whole file or one game is. Whether that is
  /// another name.
  bool _named(SectionView? view) {
    final source = _source!;
    final section = view?.section;
    if (section == source.section) return false;
    _file = (
      ref: ChapterRef.at(source.path, section: section),
      readOnly: _readOnly,
    );
    return true;
  }

  /// Writes the draft on screen beside its file as `<name>.pgn`, replacing
  /// nothing; the answer is about the file the user asked for.
  ///
  /// A document frozen by a stopped save, or that this app may not write,
  /// hands the session to the copy, the only place its words can still be
  /// edited. Any other document keeps it (a conflicted one can be reloaded),
  /// as does one the user left while the copy was written. [into] is the
  /// folder to write it in instead, for a file outside Documents.
  Future<CopyResult> saveCopy(String name, {String? into}) async {
    final ticket = _reads.now;
    final ref = _source;
    final atGame = game;
    final written = await copyAside(name, into: into);
    if (written is! CopySaved || ref == null) return written;
    if (ticket.overtaken || _source != ref) return written;
    final frozen = _saver.state is SaveStopped || _readOnly != null;
    if (!frozen) return written;
    final path = p.join(into ?? p.dirname(ref.path), written.name);
    final opened = await open(ChapterRef.at(path), game: atGame, copy: written);
    return CopySaved(written.name, nowEditing: opened is DocumentOpened);
  }

  /// Writes the words on screen beside their file and leaves the session
  /// where it is: the question on the way out asks for that.
  Future<CopyResult> copyAside(String name, {String? into}) async {
    final ref = _source;
    final chapter = _chapter;
    if (ref == null || chapter == null) {
      return const CopyFailed('there is nothing open to copy');
    }
    return _saver.copies.write(chapter, beside: ref, name: name, into: into);
  }

  @override
  void dispose() {
    _disposed = true;
    _reads.close();
    cursor._dispose();
    _editors.dispose();
    super.dispose();
  }
}
