part of 'document_tabs.dart';

/// How the tabs of [DocumentTabs] are closed, one after another or while the
/// document of the next is still read: a tab the user closed goes once
/// something else is up, whatever they ask for in the meantime.
final class _TabClosing {
  _TabClosing(this._row);

  final DocumentTabs _row;
  WorkspaceRequests get _requests => _row.requests;
  PaneTabs<Object> get _tabs => _row.tabs;

  /// The documents, and the modes of the pages, whose tabs are on their way
  /// out. A document may get another name meanwhile.
  final _leaving = <Object>{};

  bool isLeaving(Object? id) => _leaving.contains(_row._pages[id] ?? id);

  /// The tab the user takes to be up: the one on its way, else the one that
  /// is.
  Object get up => _row._coming?.id ?? _tabs.selected;

  Future<bool> close(Object id) async {
    if (_row._disposed || !_tabs.isOpen(id) || !_tabs.tabOf(id).closes) {
      return false;
    }
    final page = _row._pages[id];
    final leaving = page ?? id;
    if (!_leaving.add(leaving)) return false;
    try {
      final problem = await _clear(id, page);
      final closed = !_row._disposed && await _close(id, page);
      if (closed) await _row._inSight();
      if (problem != null && !_row._disposed) _requests.status.say(problem);
      return closed;
    } finally {
      _leaving.remove(leaving);
    }
  }

  /// Whether the tab [id] of [page] is up, or its document on the board.
  bool _isUp(Object id, _DocumentPage? page) =>
      page == null ? _tabs.selected == id : _row._shown == page.id;

  /// Brings something else up in place of [id], if that is up or on its way.
  /// What the user asks for before it comes is waited for instead. Answers
  /// why the tab that was to be next did not come up.
  Future<String?> _clear(Object id, _DocumentPage? page) async {
    final coming =
        page != null &&
        (page == _row._coming ||
            page.id == _requests.opening && !_isUp(id, page));
    // A page that comes up next would let its document come up behind it.
    if (coming) _requests.cancelPending();
    var tried = coming || _tabs.selected == id;
    var problem = tried ? await _upNext(id) : null;
    while (!_row._disposed && _isUp(id, page)) {
      if (_row._arrival ?? _requests.underWay case final arrival?) {
        await arrival;
        continue;
      }
      // Kept by the user, or behind a page, where it is cleared away.
      if (tried || _requests.onPage) break;
      tried = true;
      problem = await _upNext(id);
    }
    return problem;
  }

  Future<bool> _close(Object id, _DocumentPage? page) async {
    if (page == null) {
      if (_tabs.selected == id) return false;
      _row._keepClosed(id, _tabs.open.indexOf(id));
      _tabs.remove(id);
      _row._recent.remove(id);
      _row._name();
      return true;
    }
    // Its document may still be on the board, behind a page.
    if (_row._shown == page.id && _requests.onPage) {
      await _requests.analysis.analysisBoard(
        page: _DocumentPage.emptyBoard(),
        mode: page.boardMode,
      );
    }
    bool stays() => _row._disposed || _row._shown == page.id;
    // Still up: the user kept it.
    if (stays() || !await _row._drafts.letGo(page) || stays()) return false;
    final at = _tabs.open.indexOf(page.id);
    _row._forget(page);
    _row._keepClosed(page, at);
    return true;
  }

  /// The tab that was up last before [leaving], in its mode; one whose
  /// document does not come up is passed over, as in [DocumentTabs._bringUp].
  /// With no other tab an empty board comes up where the user is, or, from a
  /// page, where they were. Answers why the first one passed over did not
  /// come up.
  Future<String?> _upNext(Object leaving) async {
    final past = {leaving};
    String? problem;
    while (true) {
      final next = _row._recent.reversed
          .where((id) => !past.contains(id) && !isLeaving(id))
          .where(_tabs.isOpen)
          .firstOrNull;
      if (next is Mode) {
        _requests.showPage(next);
        return problem;
      }
      final result = switch (_row._pages[next]) {
        final page? => await _row._goTo(page),
        null => await _nothingNext(),
      };
      if (_row._disposed) return null;
      if (next == null || result is! RequestRefused) {
        return result is RequestDone ? problem : null;
      }
      problem ??= result.sentence;
      past.add(next);
    }
  }

  Future<RequestResult> _nothingNext() async {
    final up = _row._pages[_row._shown]!;
    if (!_requests.onPage) return _row._bringUpEmpty(_requests.mode, {up});
    up
      ..mode = up.boardMode
      ..hidden = false;
    return _row._goTo(up);
  }
}
