import 'package:collection/collection.dart';

import '../../chess/pgn/analysis_board.dart';
import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/game_tree.dart';
import '../../storage/chapter_files.dart' show ChapterRef;
import '../../storage/document_ref.dart';
import '../../storage/edit_scope.dart';
import '../../storage/operation_id.dart';
import 'document_projection.dart';

/// One held edit: what was shown before it and after it, and what it alone
/// changes of the file it was made on.
typedef _HeldStep = ({
  ShownDocument before,
  ShownDocument after,
  EditScope scope,
});

/// Edits to a file the session shows but has not written: the file as it was
/// before them, the text and scope of all of them together, and each version
/// they replaced, for undo and redo.
final class HeldEdits {
  HeldEdits(ShownDocument original, Landing first)
    : _original = original,
      _ahead = [] {
    add(original, first);
  }

  HeldEdits._(this._original, this._ahead);

  static const undoDepth = 100;

  /// Discard always returns here, even after older undo steps were dropped.
  ShownDocument get original => _original;
  ShownDocument _original;

  /// The original on its game [game] or, with none, its chapter [section];
  /// null when it has none there. The same object until either changes.
  Chapter? originalOn({required int? game, required String? section}) {
    final on = (_original, game, section);
    if (_on case (:final asked, :final chapter) when asked == on) {
      return chapter;
    }
    final chapter = _originalOn(game, section);
    _on = (asked: on, chapter: chapter);
    return chapter;
  }

  ({(ShownDocument, int?, String?) asked, Chapter? chapter})? _on;

  Chapter? _originalOn(int? game, String? section) {
    final shown = _original.chapter;
    if (game != null) {
      if (shown.game == game) return shown;
      final file = fileOf(_original);
      return game < file.lines.length ? withGame(file, game) : null;
    }
    if (shown.game == null && _original.view?.section == section) return shown;
    final part = shownPart(fileOf(_original), section: section);
    return part.view?.section == section ? part.chapter : null;
  }

  final _steps = <_HeldStep>[];

  /// Edits taken back, the last one taken back last.
  final List<_HeldStep> _ahead;

  /// What the edits undo no longer reaches changed, all together, and what
  /// they left; null while undo reaches the first one.
  ({ShownDocument shown, EditScope scope})? _dropped;

  /// The file with every edit still made in it.
  ShownDocument get current =>
      _steps.lastOrNull?.after ?? _dropped?.shown ?? _original;

  /// What all of them together change of the file they were made on.
  EditScope get scope => [
    ?_dropped?.scope,
    for (final step in _steps) step.scope,
  ].reduce(scopeOfBoth);

  /// Serialize on demand, never once per retained undo step. Unchanged games
  /// are shared by the immutable document versions.
  String get text => writeChapter(fileOf(current));

  bool get canUndo => _steps.isNotEmpty;
  bool get canRedo => _ahead.isNotEmpty;
  bool get isEmpty => _steps.isEmpty && _dropped == null;

  void add(ShownDocument before, Landing landed) {
    _ahead.clear();
    _steps.add((
      before: before,
      after: (chapter: landed.chapter, view: landed.view),
      scope: landed.scope,
    ));
    if (_steps.length <= undoDepth) return;
    final oldest = _steps.removeAt(0);
    _dropped = (
      shown: oldest.after,
      scope: switch (_dropped) {
        final earlier? => scopeOfBoth(earlier.scope, oldest.scope),
        null => oldest.scope,
      },
    );
  }

  /// What was shown before the last edit, which is no longer made.
  ShownDocument takeBack() {
    final last = _steps.removeLast();
    _ahead.add(last);
    return last.before;
  }

  /// What was shown after the edit last taken back, made again.
  ShownDocument putAgain() {
    final again = _ahead.removeLast();
    _steps.add(again);
    return again.after;
  }

  /// The edits taken back, over a file that has now been given the ones
  /// that were not; null when there are none.
  HeldEdits? onceKept() =>
      _ahead.isEmpty ? null : HeldEdits._(current, [..._ahead]);

  /// The file is called [name] now: every version of it, so stepping to one
  /// or discarding to the original does not bring the old name back.
  void renamed(String name) {
    _HeldStep renameStep(_HeldStep step) => (
      before: renamedShown(step.before, name),
      after: renamedShown(step.after, name),
      scope: step.scope,
    );
    _original = renamedShown(_original, name);
    if (_dropped case (:final shown, :final scope)) {
      _dropped = (shown: renamedShown(shown, name), scope: scope);
    }
    _steps.setAll(0, _steps.map(renameStep).toList());
    _ahead.setAll(0, _ahead.map(renameStep).toList());
  }
}

/// What a board was put up to look at: a trap, say, for the chapter
/// [from], which is the way back.
typedef LookedAt = ({String what, ChapterRef from});

/// The analysis board as the session keeps it: its moves, where
/// the user was on it, and its earlier versions for undo. No file of the
/// user's holds any of this; a file opened in its place leaves it here to go
/// back to. The app keeps what is on it by [id] for the next launch.
///
/// Only the session touches it; it is a part of the session's state, kept
/// apart so the session's own fields stay about the document that is up.
final class KeptBoard {
  KeptBoard(this.chapter, {String? id}) : id = id ?? newOperationId();

  /// What it is kept under from one launch to the next.
  final String id;

  /// How many edits undo can take back.
  static const undoDepth = 200;

  /// The board as last seen: current while the board is up only after
  /// the session puts it aside.
  Chapter chapter;

  NodePath cursor = const NodePath.root();

  /// Whether the board was put up to look at one of many positions, so the
  /// next of them takes its place while nothing was done on it.
  bool passing = false;

  /// The chapter the board was put up from, to look at a line for it.
  LookedAt? lookedAt;

  /// Whether a search was started on the board: it is the player's then, and
  /// nothing else is put up in its place.
  bool searched = false;

  /// Earlier versions of the board, newest last, and the versions undo
  /// left, the last one left last.
  final _undo = <Chapter>[];
  final _redo = <Chapter>[];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// Whether nothing was done on this board: never searched, nothing to undo
  /// or redo, no moves, the initial position. [shown] is the chapter up, when it is not
  /// [chapter].
  bool isBlank([Chapter? shown]) =>
      !searched && !canUndo && !canRedo && isBlankBoard(shown ?? chapter);

  /// Whether the next board looked at may take this one's place.
  bool get isPassedBy => passing && !searched && !canUndo && !canRedo;

  /// A new board in place of this one, with the cursor at the end of its
  /// main line and nothing to undo or redo.
  void restart(Chapter board) {
    chapter = board;
    cursor = board.tree.endOfLineFrom(const NodePath.root());
    _undo.clear();
    _redo.clear();
  }

  /// [before] is the version an edit just replaced.
  void remember(Chapter before) {
    _redo.clear();
    _undo.add(before);
    if (_undo.length > undoDepth) _undo.removeAt(0);
  }

  /// The version before the last edit, or null when there is none. [shown]
  /// is the version up, when it is not [chapter]; redo comes back to it.
  Chapter? takeBack([Chapter? shown]) => _step(_undo, _redo, shown);

  /// The version the last undo left, or null when there is none.
  Chapter? putAgain([Chapter? shown]) => _step(_redo, _undo, shown);

  Chapter? _step(List<Chapter> from, List<Chapter> to, Chapter? shown) {
    if (from.isEmpty) return null;
    to.add(shown ?? chapter);
    return from.removeLast();
  }
}

/// How held edits left the session: written to their file, thrown away by
/// the user, or dropped when another document, or another reading of the
/// same file, was put up in their place. Only the first two retire their
/// checkpoint and their tab's copy.
enum HeldEditsEnded { kept, discarded, dropped }

/// A viewer draft parked in a document tab, including its save precondition.
final class RetainedDraft {
  const RetainedDraft({
    required this.shown,
    required this.held,
    required this.revision,
  });
  final ShownDocument shown;
  final HeldEdits held;
  final Revision revision;

  /// The same draft of its file, which is called [name] now.
  RetainedDraft inFile(String name) => RetainedDraft(
    shown: renamedShown(shown, name),
    held: held..renamed(name),
    revision: revision,
  );
}
