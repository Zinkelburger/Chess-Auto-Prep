/// What the session answers when it is asked to open a document, to write
/// one somewhere else, to take an edit back, or to make an edit it cannot
/// make.
///
/// Typed, because every one of these is something the screen has to say: an
/// open that failed, an open a later click overtook, a copy whose name was
/// taken, an undo refused, an edit refused. The widget writes the sentences.
library;

import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/comment_edits.dart';
import '../../storage/document_ref.dart';
import '../../storage/pgn_document_store.dart' show RestoreProblem;

/// What an edit the user makes by hand does to a file: a move played, a note
/// or a glyph, a drawing, moves deleted or put in another order, the side,
/// and undo and redo. The mode on screen says which
/// ([DocumentSession.handEdits]) and nothing else asks the mode. An analysis
/// board, which no file holds, takes them all in every mode; a command that
/// names what it changes, such as renaming a line in a list or rating a
/// puzzle, is not one of them.
enum HandEdits {
  /// Nothing. The file's own moves are followed and no more: the trainer's
  /// lesson and the puzzles.
  none,

  /// It is held off the file until saved, and a drawing stays on the board
  /// until the position changes: Read, and Players.
  held,

  /// It is written as it is made, but for a drawing, which stays on the
  /// board as on Read: a mode without `Read | Edit`, as My games.
  written,

  /// It is written as it is made, a drawing too: Edit.
  edit,
}

/// What is on the board in place of the document's own move. While anything
/// is, an edit made by hand would land where nobody sees it, so whatever the
/// mode says ([HandEdits]) the document takes none. The window says which
/// ([DocumentSession.boardHold]).
enum BoardHold {
  /// Nothing: the board shows the move the cursor is on.
  none,

  /// Another position, until the user moves in the document: the explorer
  /// Book's free board, another answer to a puzzle, the Analysis tab's board.
  aside,

  /// A lesson. The cursor stays where it is until the lesson lets go.
  lesson,
}

sealed class OpenResult {
  const OpenResult();
}

final class DocumentOpened extends OpenResult {
  const DocumentOpened();
}

final class OpenFailed extends OpenResult {
  const OpenFailed(this.reason, {this.gone = false});

  /// Whether there is no such document any more, rather than one that could
  /// not be read now.
  final bool gone;

  /// A sentence for the screen.
  final String reason;
}

/// A later open took over. This one changed nothing and has nothing to say.
final class OpenOvertaken extends OpenResult {
  const OpenOvertaken();
}

sealed class CopyResult {
  const CopyResult();
}

final class CopySaved extends CopyResult {
  const CopySaved(this.name, {this.nowEditing = false, this.of});

  /// The file the copy was made beside and the chapter it holds, when it
  /// was written on the way out of a document: the leave it was written for
  /// goes only while that is still what is up, so words written since are
  /// never dropped with it.
  final ({DocumentRef beside, Chapter chapter})? of;

  /// The file name the copy was written under.
  final String name;

  /// Whether the session is now on the copy. A document that cannot take
  /// words any more — a stopped save, a file this app may not write — has
  /// nowhere else to put them, so the copy becomes the document.
  final bool nowEditing;
}

/// The name is taken. Nothing was written and nothing was replaced.
final class CopyNameTaken extends CopyResult {
  const CopyNameTaken();
}

final class CopyFailed extends CopyResult {
  const CopyFailed(this.detail);

  final String detail;
}

sealed class UndoResult {
  const UndoResult();
}

/// The file is back at [text]; the caller reads its document from it again.
final class Restored extends UndoResult {
  const Restored(this.text);

  final String text;
}

/// Nothing was undone, and the history is as it was. [reason] is a sentence
/// for the user when there is more to say than "not now".
final class UndoRefused extends UndoResult {
  const UndoRefused([this.reason]);

  final String? reason;
}

/// An undo or a redo the store refused, for the reason [why]. No file was
/// touched, so the document is no less saved than it was.
UndoRefused undoRefusal(RestoreProblem why) => UndoRefused(switch (why) {
  RestoreProblem.notKept =>
    'Could not go back: that version is not among the ones kept for this '
        'file.',
  RestoreProblem.booksChanged =>
    'Could not do that: your books have changed since the rename.',
  RestoreProblem.trainingChanged =>
    'Could not do that: training progress has changed since the lines were '
        'moved.',
  RestoreProblem.otherFileChanged =>
    'Could not do that: the other chapter has changed since the lines were '
        'moved.',
  RestoreProblem.notNow =>
    'Could not do that just now: a file could not be read or written. Try '
        'again.',
});

/// Nothing goes back while the chapter on screen is behind its file: the
/// versions kept for it are older than what the file now holds.
const undoBehind = UndoRefused(
  'The chapter changed after it was shown. Reload it first.',
);

/// Nothing goes back while a stopped save is waiting to be dealt with: the
/// file holds a version the words on screen were never written over.
const undoFrozen = UndoRefused(
  'The last save was stopped, so there is nothing to take back yet. Save a '
  'copy or reload first.',
);

/// Why an edit to the open document did not happen.
///
/// The session answers with one of these rather than doing nothing quietly:
/// an edit that silently fails reads as a lost one. The header turns each
/// into a sentence.
sealed class EditRefused {
  const EditRefused();
}

/// The document opened to read; [detail] says why the file cannot be
/// written.
final class NotEditable extends EditRefused {
  const NotEditable(this.detail);

  final String detail;
}

/// The game holding that move was not read whole, so writing it again would
/// delete the moves reading dropped.
final class LineNotWhole extends EditRefused {
  const LineNotWhole();
}

/// The words themselves cannot go into a PGN file; [reason] says which of
/// them.
final class WordsRefused extends EditRefused {
  const WordsRefused(this.reason);

  final String reason;
}

/// The change could not be made to the file without losing something it
/// holds; [reason] says what stood in the way. The document is as it was.
final class EditNotWritten extends EditRefused {
  const EditNotWritten(this.reason);

  final String reason;
}

/// The mode up only follows the file ([HandEdits.none]), as training does,
/// or a lesson or a game being guessed has the board: what is tried there is
/// not meant for the file.
final class FileOnlyFollowed extends EditRefused {
  const FileOnlyFollowed();
}

/// The board shows a position off the file ([BoardHold.aside]).
final class BoardOffTheFile extends EditRefused {
  const BoardOffTheFile();
}

/// The chapter came back without the move that was played, so nothing was
/// written. Nothing should ever produce this.
final class MoveLost extends EditRefused {
  const MoveLost();
}

/// What a refused note is, for the screen.
EditRefused refusalOf(CommentRefused refusal) => switch (refusal) {
  GameNotWhole() => const LineNotWhole(),
  CommentUnwritable(:final reason) => WordsRefused(reason),
};

/// What the log should say about one; the screen says its own version of the
/// same thing.
String refusalDetail(CommentRefused refusal) => switch (refusal) {
  GameNotWhole() => 'the game holding that move was not read whole',
  CommentUnwritable(:final reason) => reason,
};
