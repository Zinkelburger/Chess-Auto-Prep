part of 'document_tabs.dart';

/// One tab of [DocumentTabs]: its document, and where that was left.
final class _DocumentPage {
  _DocumentPage({
    required this.id,
    required this.title,
    required this.mode,
    this.source,
    this.board,
    required this.viewedFile,
  });

  /// The document's identity: its file and chapter, by the name they have
  /// now, or the analysis board itself.
  Object id;
  String title;
  Mode mode;

  /// What [mode] had open from its page while this was up, by id.
  String? opened;
  ChapterRef? source;

  /// The chapter names this went by in its course file, the latest last.
  final formerly = <String>[];

  /// Whether the file was deleted while its document was still up.
  bool gone = false;

  /// Where the file went while its document was up under the old name,
  /// until the board follows or shows something else.
  ChapterRef? movedTo;
  final bool viewedFile;
  final KeptBoard? board;
  int? game;

  /// Where the board was left; null in a tab of the last run not yet read.
  NodePath? cursor;
  Side? side;
  RetainedDraft? draft;

  /// The undo of saves this tab's file made, while another document is up.
  SetAsideUndo? undo;

  /// Whether this is an analysis board, set aside, that nothing was done
  /// on: it is no mode's in particular.
  bool get isBlank => board?.isBlank() ?? false;

  /// The document is called [to] now: the same file with the same bytes, or
  /// the same chapter in it, so everything else here still holds.
  void goesBy(ChapterRef to) {
    final was = source;
    if (was != null && was.path == to.path && was.section != null) {
      formerly.add(was.section!);
    }
    id = source = to;
    movedTo = null;
    title = to.name;
    if (undo case final undo?) {
      this.undo = (
        path: to.path,
        revision: undo.revision,
        saves: undo.saves,
        undone: undo.undone,
      );
    }
  }

  void remember(DocumentSession session) {
    cursor = session.cursor.value;
    side = session.orientation;
    game = session.game;
    // Edits another reading of the file put away stay parked here; only
    // keeping or discarding them lets the tab forget them.
    final ended = session.heldEditsEnded;
    final retained = session.retainedDraft;
    if (retained != null ||
        ended == HeldEditsEnded.kept ||
        ended == HeldEditsEnded.discarded) {
      draft = retained;
    }
  }
}

/// A tab on its way back to the board.
final class _BringingBack {
  _BringingBack(this.page);

  _DocumentPage page;

  /// The request that brings it, once made.
  Ticket? asked;

  /// Whether the user has asked for nothing newer.
  bool get wanted => asked?.current ?? true;
}
