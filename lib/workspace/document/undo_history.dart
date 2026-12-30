import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';

import '../../chess/pgn/game_text.dart';
import '../../chess/pgn/games_written.dart';
import '../../storage/compound_commit.dart';
import '../../storage/document_ref.dart';
import '../../storage/edit_scope.dart';
import '../../storage/pgn_document_store.dart' as store;

/// A save that can be taken back: the store's receipt for it, and the scope
/// it was written under — which games of the version the receipt says it
/// replaced the save changed. Kept in memory with the receipt, for as long
/// as the receipt is.
///
/// One that was taken back is kept the same way, with the receipt of the
/// write that took it back: its before-text is what putting it back writes.
typedef KeptSave = ({store.Receipt receipt, EditScope scope});

/// The saves of a document that can still be taken back or put back, set
/// aside while another document is up: the file they were written to, the
/// revision the last write left it at, and the saves, the next one of each
/// last. They are good only for that file at that revision; anything else
/// wrote it since.
typedef SetAsideUndo = ({
  String path,
  Revision revision,
  List<KeptSave> saves,
  List<KeptSave> undone,
});

/// The content hash of every version taking [saves] back, or putting them
/// back, writes: what the store must keep for as long as they are held.
Iterable<String> versionsPutBack(Iterable<KeptSave> saves) sync* {
  for (final (:receipt, scope: _) in saves) {
    yield receipt.beforeRevision.contentHash;
    if (receipt.compound case PairCommit(:final secondary)) {
      yield _hashes[secondary] ??= sha256
          .convert(utf8.encode(secondary.before))
          .toString();
    }
  }
}

final _hashes = Expando<String>();

/// The saves of one document that can still be taken back, and the ones
/// taken back that can still be put back.
///
/// A receipt is the store's own record of a write: the version it replaced
/// and the version it committed. Stepping back or forward is writing that
/// earlier version again, so this keeps no text of its own and decides only
/// which receipt is next and what the rest of them mean afterwards.
final class UndoHistory {
  /// The most saves kept. Undo is for the mistakes just made, not a version
  /// history; the versions themselves are kept in Support by the store.
  static const depth = 100;

  /// Every save keeps the whole text it replaced, so the oldest go once they
  /// come to more characters than this, down to [leastDepth] of them: a
  /// hundred saves of a 5 MB file would take half a gigabyte.
  static const room = 50 * 1000 * 1000;
  static const leastDepth = 20;

  /// From this many characters on, a save under a newer one holds only what
  /// that one does not ([store.Receipt.sharedWith]): twenty whole texts of a
  /// thirty megabyte collection are more than everything else the app holds.
  static const shareFrom = 1000 * 1000;

  final _saves = <KeptSave>[];
  final _undone = <KeptSave>[];

  bool get isEmpty => _saves.isEmpty && _undone.isEmpty;

  /// The versions undo and redo can put back from here.
  Iterable<String> get reach => versionsPutBack(_saves.followedBy(_undone));

  /// The save the next undo takes back, or null when there is none.
  KeptSave? get newest => _saves.lastOrNull;

  /// The save the next redo puts back, or null when there is none.
  KeptSave? get newestUndone => _undone.lastOrNull;

  /// The history of the document that was open. A new document takes none of
  /// it: the file those receipts name is not the one being written now.
  void clear() {
    _saves.clear();
    _undone.clear();
  }

  /// Every entry, leaving this history empty.
  ({List<KeptSave> saves, List<KeptSave> undone}) takeAll() {
    final all = (saves: List.of(_saves), undone: List.of(_undone));
    clear();
    return all;
  }

  /// [saves] and [undone], taken out with [takeAll], in place of what this
  /// held.
  void putBack(List<KeptSave> saves, List<KeptSave> undone) {
    clear();
    _saves.addAll(saves);
    _undone.addAll(undone);
  }

  /// [receipt] is the store's answer to a save made under [scope]. A new
  /// save is not what the ones taken back followed, so none can be put back.
  /// One whose edits came to nothing is no step: taking it back would show
  /// nothing happening.
  void keep(store.Receipt receipt, EditScope scope) {
    forgetUndone();
    if (receipt.committed == receipt.beforeRevision &&
        receipt.compound == null) {
      return;
    }
    _saves.add((receipt: receipt, scope: scope));
    _shareUnder(_saves);
    var held = 0;
    for (final save in _saves) {
      held += save.receipt.beforeLength;
    }
    while (_saves.length > depth ||
        (_saves.length > leastDepth && held > room)) {
      held -= _saves.removeAt(0).receipt.beforeLength;
    }
  }

  /// A new edit was made: nothing taken back can be put back over it.
  void forgetUndone() => _undone.clear();

  /// The newest save, whose receipt was [undone], has been taken back by
  /// writing [written].
  void tookBack(store.Receipt undone, store.Receipt written) =>
      _stepped(undone, written, from: _saves, to: _undone);

  /// The save last taken back, whose receipt was [redone], has been put back
  /// by writing [written].
  void putAgain(store.Receipt redone, store.Receipt written) =>
      _stepped(redone, written, from: _undone, to: _saves);

  /// The entry below the one that moved holds content that is on disk
  /// again, but as the file [written] made, so it is pointed at that
  /// revision; what that save changed is what it always was. An entry whose
  /// revision was not the one the step replaced is left alone: something
  /// else wrote in between, and stepping to it would throw that away.
  static void _stepped(
    store.Receipt step,
    store.Receipt written, {
    required List<KeptSave> from,
    required List<KeptSave> to,
  }) {
    final moved = from.removeLast();
    to.add((receipt: written, scope: moved.scope));
    _shareUnder(to);
    final next = from.lastOrNull;
    if (next == null || next.receipt.committed != step.beforeRevision) return;
    from[from.length - 1] = (
      receipt: store.Receipt(
        committed: written.committed,
        before: next.receipt.before,
        beforeRevision: next.receipt.beforeRevision,
        compound: next.receipt.compound,
        secondaryRef: next.receipt.secondaryRef,
      ),
      scope: next.scope,
    );
    _shareUnder(from);
  }

  /// Lets every save of a large file under the newest of [saves] hold its
  /// text as what the one above it does not have. The newest holds its own
  /// whole.
  ///
  /// Each is pointed at the entry above it as that entry is now: one left
  /// sharing with a receipt since replaced would keep that one's text too.
  static void _shareUnder(List<KeptSave> saves) {
    for (var i = saves.length - 2; i >= 0; i--) {
      final (:receipt, :scope) = saves[i];
      final above = saves[i + 1].receipt;
      if (receipt.sharesWith == above) return;
      if (receipt.sharesWith == null &&
          (receipt.beforeLength < shareFrom || receipt.compound != null)) {
        continue;
      }
      saves[i] = (
        receipt: receipt.sharesWith == null
            ? receipt.sharedWith(above)
            : receipt.nowUnder(above),
        scope: scope,
      );
    }
  }
}

/// What taking [save] back changes: the scope an undo of it would declare if
/// it were an edit of the version the save left, whose text is [after]. Words
/// typed over a redo need it, to say what the file differs from them by.
EditScope scopeOfUndoing(EditScope save, {required String after}) {
  switch (save) {
    case GamesEdited(:final written) when written.appended == 0:
      return GamesEdited(GamesWritten(rewritten: written.rewritten));
    case GamesEdited(:final written):
      final games = splitChapterText(after).games.length;
      final before = games - written.appended;
      return before < 0
          ? const WholeDocument()
          : GamesRearranged(
              _inverse(GamesArranged.of(written, before: before)),
            );
    case GamesRearranged(:final arranged):
      return GamesRearranged(_inverse(arranged));
    case WholeDocument() || RestoredVersion():
      return const WholeDocument();
  }
}

GamesArranged _inverse(GamesArranged edit) {
  final places = {for (final (place, game) in edit.order.indexed) ?game: place};
  return GamesArranged(
    order: [for (var game = 0; game < edit.before; game++) places[game]],
    rewritten: {for (final game in edit.rewritten) ?places[game]},
    before: edit.order.length,
    heading: edit.heading,
  );
}
