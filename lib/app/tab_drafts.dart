part of 'document_tabs.dart';

/// The unsaved changes the tabs of [DocumentTabs] hold while something else
/// is up, one set a file, and the undo of what was saved: put aside with
/// their tab, given back with it, and never lost in between.
final class _TabDrafts {
  _TabDrafts(this._row, this.drafts);

  final DocumentTabs _row;

  /// The checkpoint of held viewer edits; a tab holding edits closes only
  /// once they are in it. Null where the viewer keeps no checkpoint.
  final DraftKeeper? drafts;

  DocumentSession get session => _row.session;
  Iterable<_DocumentPage> get _all => _row._pages.values;

  /// A file has one set of unsaved changes, whichever of its chapters or
  /// games is up: those on the board now are taken off its other tabs, and
  /// when it [arrived] some other way than by its tab, or was read again
  /// over them, the ones a tab parked come back on what was asked for. Made
  /// on another version than the file now has, they stay parked and the
  /// checkpoint offers them as a copy.
  void oneDraft(_DocumentPage page, ChapterRef source, bool arrived) {
    // Kept, or taken back to where the first was made, they are no tab's.
    final ended = session.heldEditsEnded;
    final over = switch (ended) {
      HeldEditsEnded.kept || HeldEditsEnded.discarded => true,
      HeldEditsEnded.dropped || null => false,
    };
    if (session.hasHeldEdits || over) {
      for (final other in _all) {
        if (other != page && other.source?.path == source.path) {
          other.draft = null;
        }
      }
      return;
    }
    final readOver = ended == HeldEditsEnded.dropped;
    if (!(arrived || readOver) || _row._comesBack(page)) return;
    final draft = parked(source.path)?.draft;
    if (draft == null || draft.revision != session.persistedRevision) return;
    session.restoreDraft(draft);
  }

  /// The tab holding the unsaved changes to the file at [path], if one does.
  _DocumentPage? parked(String path) => _all
      .where((page) => page.draft != null && page.source?.path == path)
      .firstOrNull;

  /// What [DocumentAccess.unsavedIn] answers: the document on the board is
  /// the session's own to ask about.
  String? unsavedIn(String path) => _all
      .where(
        (page) =>
            page.draft != null &&
            page.source?.path != session.source?.path &&
            (page.source!.path == path || p.isWithin(path, page.source!.path)),
      )
      .firstOrNull
      ?.source
      ?.fileName;

  /// Whether [page] holds changes its file does not have: ones to save, or
  /// ones that could not be. An analysis board has no file to have them.
  bool unsaved(_DocumentPage page) =>
      page.source != null &&
      (page.id == _row._shown
          ? session.hasHeldEdits || session.saveState.refused
          : page.draft != null);

  /// The saves [left], whose document was just put aside, can still take
  /// back go with its tab, to be given back when it comes up again.
  void keepUndo(_DocumentPage? left) {
    final undo = session.takeSetAsideUndo();
    if (left == null || undo == null || left.source?.path != undo.path) {
      return;
    }
    left.undo = undo;
  }

  /// The game to read [source] on to come back to its game [game]: the last
  /// one its file has, when that game is only in the unsaved changes a tab
  /// parked.
  int? onFile(ChapterRef source, int? game) {
    final draft = parked(source.path)?.draft;
    if (game == null || draft == null || session.source?.path == source.path) {
      return game;
    }
    final last = fileOf(draft.held.original).lines.length - 1;
    return game > last && last >= 0 ? last : game;
  }

  /// Puts back the edits the tab of [source] parked, once Back or Forward
  /// has read its file again, as picking the tab would.
  Future<void> restoreParked(ChapterRef source) async {
    final page = parked(source.path);
    final draft = page?.draft;
    if (_row._disposed || page == null || draft == null) return;
    if (session.source == source) await restore(page, source, draft);
  }

  /// Puts the edits [page] parked back on the file just read, and answers
  /// whether the tab may carry on. A draft of a file that changed since is
  /// not put back over it when its checkpoint holds it: the keeper offers it
  /// as a copy.
  /// [wanted] answers false once something newer took the tab's place.
  Future<bool> restore(
    _DocumentPage page,
    ChapterRef source,
    RetainedDraft draft, {
    bool Function()? wanted,
  }) async {
    bool stays() =>
        !_row._disposed && session.source == source && (wanted?.call() ?? true);
    if (draft.revision != session.persistedRevision &&
        (await drafts?.keeps(source.path, draft) ?? false)) {
      page.draft = null;
      return stays();
    }
    if (!stays() || session.hasHeldEdits) return false;
    session.restoreDraft(draft);
    return true;
  }

  /// Whether the tab of [page] may close: the edits it holds, if any, are in
  /// their checkpoint. When they cannot be written the tab stays open with
  /// them, and the bar says why.
  Future<bool> letGo(_DocumentPage page) async {
    final path = page.source?.path;
    final drafts = this.drafts;
    if (page.draft == null || path == null || drafts == null) return true;
    final problem = await drafts.kept(path);
    if (problem == null) return true;
    if (!_row._disposed) {
      _row.requests.status.say('$problem Its tab stays open.');
    }
    return false;
  }
}
