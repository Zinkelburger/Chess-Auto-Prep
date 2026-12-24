part of 'document_session.dart';

/// Reads another document in for a [DocumentSession]: which request is the
/// newest, the saver's handover from the file up to the one arriving, and
/// the read itself. The session puts up what this hands it.
final class _DocumentReads {
  _DocumentReads(this._session);

  final DocumentSession _session;
  final parsed = ParsedFiles();
  final _opens = Latest();

  /// Pending navigation ticket. Undo waits so it cannot restore a previous
  /// file's contents under the arriving file's identity.
  Ticket? pending;

  Ticket get now => _opens.now;
  Ticket begin() => _opens.begin();

  /// What is being read, or was last.
  String? _reading;

  /// Overtakes a read of the file at [path]; the request up stays pending.
  void drop(String path) {
    if (_reading == path) _opens.cancel();
  }

  void close() => _opens.close();

  /// A newer navigation intent supersedes a read even if it stays here.
  void cancel() {
    _opens.cancel();
    pending = null;
  }

  /// Reads [ref] in and puts it up, unless a newer request overtakes it.
  Future<OpenResult> read(ChapterRef ref, int? game, [CopySaved? copy]) {
    final ticket = _opens.begin();
    _reading = ref.path;
    return switching(ticket, () => _opened(ref, game, ticket, copy));
  }

  /// The document up read again for its own sake: when its game or chapter
  /// is no longer in the file, the one nearest it is put up.
  Future<OpenResult> again(ChapterRef ref, int? game) {
    final ticket = _opens.begin();
    _reading = ref.path;
    return switching(
      ticket,
      () => _opened(ref, game, ticket, null, nearest: true),
    );
  }

  /// Another chapter or game of the open file, whose edits are held: they
  /// are not on disk to be read, so it is shown out of the ones up.
  OpenResult part(ChapterRef ref, int? game) {
    final session = _session;
    if (!session._handedOver()) return const OpenOvertaken();
    final file = fileOf(session._shown!);
    if (noPartOf(file, ref, game) case final reason?) return OpenFailed(reason);
    final part = shownPart(file, game: game, section: ref.section);
    if (ref != session._source) {
      session._file = (ref: ref, readOnly: session._readOnly);
      session._document++;
      session._flipped = false;
    } else if (game == session.game) {
      return const DocumentOpened();
    }
    session._shown = part;
    session._arrangement++;
    session._shownTo = null;
    session._clearRefusal();
    session.cursor._place(const NodePath.root());
    session.notifyListeners();
    return const DocumentOpened();
  }

  /// Runs [change], which puts another document up, with undo held off
  /// until it is over.
  Future<T> switching<T>(Ticket ticket, Future<T> Function() change) async {
    pending = ticket;
    try {
      return await change();
    } finally {
      if (pending == ticket) pending = null;
    }
  }

  /// Why [ref] cannot come up when its file is read at [revision], or null.
  /// Its tab's unsaved changes come back on it, so a part they left nothing
  /// of is refused here as it is while they are up.
  String? _noneParked(ChapterRef ref, int? game, Revision revision) {
    if (ref.path == _session._source?.path) return null;
    final parked = _session.access.parkedIn(ref.path);
    if (parked == null || parked.revision != revision) return null;
    return noPartOf(fileOf(parked.shown), ref, game);
  }

  Future<OpenResult> _opened(
    ChapterRef ref,
    int? game,
    Ticket ticket,
    CopySaved? copy, {
    bool nearest = false,
  }) async {
    // A rename, move or delete of this document may still be running, with a
    // draft behind it that belongs to the file it was typed into: it goes out
    // before this document takes the saver over, and before the read below,
    // which must not answer with text older than that write.
    await _session._saver.flush();
    if (ticket.overtaken) return const OpenOvertaken();
    // Counted before the wait: a change that begins as it ends is then seen.
    final version = _session.access.versionOf(ref.path);
    await _session.access.settled(ref.path);
    if (ticket.overtaken) return const OpenOvertaken();
    final receipt = _session._saver.lastReceipt;
    final (leftAsIs, drafts) = (
      !_session._saver.settled,
      _session._saver.drafts,
    );
    final read = await readDocument(
      _session._store,
      ref,
      game: game,
      parsed: parsed,
      nearest: nearest,
    );
    if (ticket.overtaken) return const OpenOvertaken();
    if (_session.access.versionOf(ref.path) != version) {
      return _opened(ref, game, ticket, copy, nearest: nearest);
    }
    final DocumentShown shown;
    switch (read) {
      case DocumentUnread(:final reason, :final gone):
        log.w('open ${ref.path}', reason);
        return OpenFailed(reason, gone: gone);
      case DocumentShown():
        shown = read;
    }
    if (_noneParked(ref, game, shown.revision) case final reason?) {
      return OpenFailed(reason);
    }
    if (!_session._handedOver()) return const OpenOvertaken();
    if ((!leftAsIs || _session._saver.drafts != drafts) &&
        !_session._saver.settled) {
      // Words typed during the read, a Save among them, go to their file
      // before the handover. If the file will not take them, it stays up.
      final into = _session._saver.documentPath;
      await _session._saver.flush();
      if (ticket.overtaken || !_session._saver.settled) {
        return const OpenOvertaken();
      }
      // A flush to the file being opened supersedes the read.
      if (into == ref.path) {
        return _opened(ref, game, ticket, copy, nearest: nearest);
      }
    }
    // A same-file autosave may already have settled while the read was out.
    if (_session.access.versionOf(ref.path) != version ||
        (_session._saver.documentPath == ref.path &&
            _session._saver.lastReceipt != receipt)) {
      return _opened(ref, game, ticket, copy, nearest: nearest);
    }
    // Words written since the copy made on the way out are not its.
    if (!_session.coveredBy(copy)) return const OpenOvertaken();
    final section = shown.view?.section;
    _session._show(
      shown.chapter,
      nearest && section != ref.section
          ? ChapterRef.at(ref.path, section: section)
          : ref,
      shown.revision,
      shown.readOnly,
      view: shown.view,
    );
    return const DocumentOpened();
  }
}
