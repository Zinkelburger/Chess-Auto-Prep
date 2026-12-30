import 'dart:math';

import 'compound_commit.dart';
import 'document_ref.dart';
import 'edit_scope.dart';
import 'training_records.dart';

/// The one way the app writes a PGN file. The filesystem is a real boundary, so
/// this is an interface: [PgnFileStore] in the app, a scripted one in tests.
///
/// Every mutation names the [Revision] the caller last read. If the bytes on
/// disk are no longer that revision, the store refuses and says what is there
/// now; there is no flag that turns the refusal off. What the caller does with
/// the refusal — keep editing, save a copy, reload — is the workspace's
/// business, and the draft is never this store's to throw away.
abstract interface class PgnDocumentStore {
  /// Reads [ref]. A failed read is never an empty document.
  Future<DocumentRead> open(DocumentRef ref);

  /// Writes a document that does not exist yet. Replaces nothing: if the name
  /// is taken, even by a file created a moment ago, this is a [Collision].
  ///
  /// There is no [EditScope] here and nothing to compare against: a create
  /// replaces no version, so there is no game of anybody's it could damage.
  Future<CreateResult> create(DocumentRef ref, String text);

  /// Replaces [ref] with [text], having read [expected].
  ///
  /// [scope] says which games of the version on disk this save means to
  /// change. A save whose text would change any other game is refused before
  /// anything is written; a caller that cannot say passes [WholeDocument]
  /// and the store logs that it did.
  ///
  /// The heavy part — decoding, hashing and comparing two versions — runs
  /// on another isolate, so a save of a large chapter never holds the
  /// screen.
  Future<SaveResult> save(
    DocumentRef ref,
    String text, {
    required Revision expected,
    required EditScope scope,
  });

  /// Commits two existing PGNs as one recoverable operation. Both revisions
  /// and edit scopes must validate before either file is published. Retain the
  /// operation id and immutable inputs through retry; the primary receipt owns
  /// the complete guarded inverse. A retry of an operation that completed is
  /// answered [Saved] and one still unfinished an [IoFailure] ([Unfinished]
  /// when it is recorded), so any other answer means [operationId] did not
  /// and will not complete.
  Future<SaveResult> savePair(
    DocumentEdit primary,
    DocumentEdit secondary, {
    required String operationId,
  });

  /// Gives [ref] a new file name, such as `Main.pgn`, in the same folder.
  Future<MoveResult> rename(
    DocumentRef ref,
    String name, {
    required Revision expected,
    String? operationId,
  });

  /// Moves [ref] to [destination], replacing nothing. A caller retains
  /// [operationId] and the original revision to retry an unknown outcome;
  /// a completed receipt acknowledges that exact operation after reopening.
  Future<MoveResult> move(
    DocumentRef ref,
    DocumentRef destination, {
    required Revision expected,
    String? operationId,
  });

  /// Moves the folder at [from] to [to] with everything in it, in one
  /// exclusive rename.
  ///
  /// A repertoire is a folder: chapters, the raw-game sidecars written beside
  /// them and the generation bundles under it. Moving it a document at a time
  /// could stop half way and leave one repertoire in two folders with the
  /// rest of its files stranded, so this moves all of it or none of it.
  /// The store captures the source inventory; an exact retry retains its id.
  Future<FolderMoveResult> moveFolder(
    String from,
    String to, {
    String? operationId,
  });

  /// Moves [ref] into the recovery folder beside it, where earlier deletes
  /// already are, so the user has one place to look and nothing is unlinked.
  Future<DeleteResult> delete(
    DocumentRef ref, {
    required Revision expected,
    String? operationId,
  });
}

/// Frozen input for one participant of a two-document publication.
final class DocumentEdit {
  const DocumentEdit({
    required this.ref,
    required this.text,
    required this.expected,
    required this.scope,
    this.movedLines = const {},
    this.foldedLines = const {},
  });

  final DocumentRef ref;
  final String text;
  final Revision expected;
  final EditScope scope;

  /// Source training ids to destination ids, for the primary of a line move.
  final Map<String, String> movedLines;
  final Set<String> foldedLines;
}

sealed class DocumentRead {
  const DocumentRead();
}

final class Opened extends DocumentRead {
  const Opened(this.text, this.revision, {this.readOnly});

  final String text;
  final Revision revision;

  /// Why this document may be shown and not written, or null when it may be
  /// written. A file this app had to guess the encoding of is one: writing
  /// it back would re-encode every game, including the ones nobody edited.
  final String? readOnly;
}

final class Absent extends DocumentRead {
  const Absent();
}

final class Unreadable extends DocumentRead {
  const Unreadable(this.detail);

  /// For the log; the widget writes the sentence.
  final String detail;
}

/// What a completed save replaced, and what it committed.
///
/// Undo saves the before-text against the committed revision. A compound
/// receipt also supplies the inverse in RestoredVersion so its required book
/// snapshot is validated and restored together. Each returns a new receipt. If
/// something else wrote in between, that save is a [Conflict] and the entry
/// stays where it is — an undo never guesses.
final class Receipt {
  const Receipt({
    required this.committed,
    required String this._before,
    required this.beforeRevision,
    this.compound,
    this.secondaryRef,
  }) : _difference = null;

  const Receipt._from(
    this._difference, {
    required this.committed,
    required this.beforeRevision,
    required this.compound,
    required this.secondaryRef,
  }) : _before = null;

  /// The same receipt, holding of [before] only what [next], the receipt of
  /// a save made after it, does not hold already. Two versions of a large
  /// file differ by the game that was edited, and an evening's undo would
  /// otherwise keep the whole file once for each save.
  Receipt sharedWith(Receipt next) =>
      _sharing(TextDifference.between(before, next));

  /// The same receipt, sharing with [next], which has the text of the one it
  /// shared with until now.
  Receipt nowUnder(Receipt next) =>
      _difference == null ? this : _sharing(_difference._to(next));

  Receipt _sharing(TextDifference difference) => Receipt._from(
    difference,
    committed: committed,
    beforeRevision: beforeRevision,
    compound: compound,
    secondaryRef: secondaryRef,
  );

  /// How long [before] is, asked without putting it together.
  int get beforeLength => _before?.length ?? _difference!.length;

  /// The later save's receipt [before] is held as a difference from; null
  /// when this one holds it whole.
  Receipt? get sharesWith => _difference?._other;

  /// The revision the file now has.
  final Revision committed;

  /// The exact text that was replaced, as it was read from disk.
  String get before => _before ?? _difference!.text;

  final String? _before;
  final TextDifference? _difference;

  final Revision beforeRevision;

  /// Required participants for a guarded compound inverse, when present.
  final CompoundCommit? compound;

  /// The secondary participant in this caller's configured path spelling,
  /// for committed-change notifications. The journal's canonical path remains
  /// the authority for recovery and undo.
  final DocumentRef? secondaryRef;
}

/// A text as another one's start, words of its own and that other's end.
final class TextDifference {
  const TextDifference._(this._other, this._start, this.middle, this._end);

  /// [text] by what it shares with the text [other] replaced.
  factory TextDifference.between(String text, Receipt other) {
    final base = other.before;
    final most = min(text.length, base.length);
    final start = _alike(most, (at, by) {
      return text.substring(at, at + by) == base.substring(at, at + by);
    });
    final end = _alike(most - start, (at, by) {
      final (a, b) = (text.length - at, base.length - at);
      return text.substring(a - by, a) == base.substring(b - by, b);
    });
    return TextDifference._(
      other,
      start,
      text.substring(start, text.length - end),
      end,
    );
  }

  TextDifference _to(Receipt other) =>
      TextDifference._(other, _start, middle, _end);

  /// How far two texts are alike, up to [most], compared a run at a time:
  /// one character at a time takes ten times as long.
  static int _alike(int most, bool Function(int at, int by) same) {
    var at = 0;
    for (var run = 1 << 16; run > 0; run >>= 4) {
      while (at + run <= most && same(at, run)) {
        at += run;
      }
    }
    return at;
  }

  final Receipt _other;
  final int _start;
  final String middle;
  final int _end;

  int get length => _start + middle.length + _end;

  String get text {
    final base = _other.before;
    return '${base.substring(0, _start)}$middle'
        '${base.substring(base.length - _end)}';
  }
}

sealed class CreateResult {
  const CreateResult();
}

sealed class SaveResult {
  const SaveResult();
}

sealed class MoveResult {
  const MoveResult();
}

sealed class DeleteResult {
  const DeleteResult();
}

sealed class FolderMoveResult {
  const FolderMoveResult();
}

/// The folder and everything under it is at the new path.
final class FolderMoved extends FolderMoveResult {
  const FolderMoved({
    this.training = const NothingToRepoint(),
    this.files = const {},
  });

  /// Captured source PGNs, keyed by host-native relative path. These proofs
  /// identify original editors even when a completed operation is replayed.
  final Map<String, Revision> files;

  /// Whether the training rows naming documents inside the folder followed
  /// it. One answer for the whole folder: the rows are rewritten in one pass.
  final RepointResult training;
}

/// Something of that name is already there. Nothing was moved.
final class FolderNameTaken extends FolderMoveResult {
  const FolderNameTaken();
}

/// The command needs attention. The namespace move may already have landed;
/// retry must retain the original operation id to finish its participants.
final class FolderMoveFailed extends FolderMoveResult {
  const FolderMoveFailed(this.detail);

  /// For the log; the widget writes the sentence.
  final String detail;
}

/// The folder move is recorded, and stopped by something passing: the
/// recovery gate finishes it on a later access, after a restart too.
/// Retrying is safe but not needed.
final class FolderMoveUnfinished extends FolderMoveFailed {
  const FolderMoveUnfinished(super.detail);
}

final class Created implements CreateResult {
  const Created(this.revision);

  final Revision revision;
}

final class Saved implements SaveResult {
  const Saved(this.receipt);

  final Receipt receipt;
}

final class Moved implements MoveResult {
  const Moved(this.revision, {this.training = const NothingToRepoint()});

  /// Unchanged by the move: the same bytes in the same file, under a new name.
  final Revision revision;

  /// The training result of the completed file move. Native file commands
  /// return Moved only after all required participants have committed.
  final RepointResult training;
}

final class Deleted implements DeleteResult {
  const Deleted(this.recoveredTo, {this.training = const NothingToRepoint()});

  /// Where the file now is, so the user can be told where to find it.
  final String recoveredTo;

  /// Whether the training rows followed the chapter into recovery, so a
  /// restore brings its schedule back with it.
  final RepointResult training;
}

/// The name is taken. Nothing was written.
final class Collision implements CreateResult, MoveResult {
  const Collision();
}

/// The file is not the revision the caller read.
final class Conflict implements SaveResult, MoveResult, DeleteResult {
  const Conflict(this.current);

  /// What is on disk now, or null when the document is gone.
  final Revision? current;
}

/// The second file of a pair is not the revision the caller read, or is
/// gone. The first, the one the caller has up, is as it was read.
final class OtherConflict extends Conflict {
  const OtherConflict(super.current);
}

/// A save that did not put the words on disk, for a reason that is not
/// somebody else writing the file first. The draft is still the user's and
/// the document is not saved.
sealed class SaveDidNotLand implements SaveResult {
  const SaveDidNotLand(this.detail);

  /// For the log; the widget writes the sentence.
  final String detail;
}

/// The text would have changed a game the save did not declare, so nothing
/// was written. The file and the versions kept for it are as they were.
///
/// This is a mistake in whatever produced the text rather than anything the
/// user did or can fix by trying again, so [detail] names the game that
/// would have changed and what the save said it was changing.
final class SaveRefused extends SaveDidNotLand {
  const SaveRefused(super.detail);
}

/// The save was to put a kept version back, and nothing was written, for the
/// reason [why] gives. The file and its versions are as they were.
final class RestoreRefused extends SaveDidNotLand {
  const RestoreRefused(super.detail, {this.why = RestoreProblem.notKept});

  final RestoreProblem why;
}

/// Why a version was not put back.
enum RestoreProblem {
  /// The bytes are no version of this document: nothing this store ever
  /// recorded for it hashes to them.
  notKept,

  /// The books changed since the section rename that would be taken back.
  booksChanged,

  /// The training files changed since the line move that would be taken back.
  trainingChanged,

  /// The other file of that line move changed, or is gone.
  otherFileChanged,

  /// The disk would not read or write something now; another try may do.
  notNow,
}

/// The file is not one this app may write at all, whatever it was asked to
/// write: it could only put it back in another encoding, changing games
/// nobody edited. The user is told when the document opens; this is the
/// backstop for a caller that asked anyway.
final class NotWritable extends SaveDidNotLand {
  const NotWritable(super.detail);
}

/// The operation could not be acknowledged. A durable intent may already
/// have published participants; exact retry or recovery determines completion.
final class IoFailure extends SaveDidNotLand
    implements CreateResult, MoveResult, DeleteResult {
  const IoFailure(super.detail);
}

/// Recorded, and stopped by something passing: the recovery gate finishes
/// it on a later access, after a restart too. Retrying is safe but not
/// needed. A caller that does not ask treats it as the failure it extends.
final class Unfinished extends IoFailure {
  const Unfinished(super.detail);
}
