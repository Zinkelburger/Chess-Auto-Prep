part of 'document_tabs.dart';

/// What the tabs of [DocumentTabs] leave for the next launch, and how those
/// of the last run come back.
final class _TabRestore {
  _TabRestore(this._row);

  final DocumentTabs _row;
  PaneTabs<Object> get _tabs => _row.tabs;
  Map<Object, _DocumentPage> get _pages => _row._pages;

  List<SavedPlace> get places => [
    for (final id in _tabs.open)
      if (id is Mode)
        SavedPlace(mode: id.name)
      else if (_pages[id] case final page? when !_row._words.isPuzzles(page))
        if (page.source case final source?)
          SavedPlace(
            mode: page.mode.boardName,
            path: source.path,
            section: source.section,
            game: page.game,
            player: page.opened,
          )
        else if (_chapterOf(page) != null)
          SavedPlace(
            mode: page.mode.boardName,
            board: page.board!.id,
            path: page.board!.lookedAt?.from.path,
            section: page.board!.lookedAt?.from.section,
            player: page.opened,
            passing: page.board!.isPassedBy,
          ),
  ];

  List<TabBoard> get boards => [
    for (final id in _tabs.open)
      if (_pages[id] case final page?)
        if (_chapterOf(page) case final chapter?)
          (
            id: page.board!.id,
            name: page.board!.lookedAt?.what ?? page.title,
            chapter: chapter,
            cursor: page.cursor ?? page.board!.cursor,
            side: page.side ?? chapter.side,
            asked: page.asked,
          ),
  ];

  /// What the analysis board of [page] holds, or null when that is nothing or
  /// it has none.
  Chapter? _chapterOf(_DocumentPage page) {
    final board = page.board;
    if (board == null) return null;
    final up = _row.session.isScratch && _row.session.analysisPage == board;
    final chapter = up ? _row.session.chapter! : board.chapter;
    return board_texts.isBlankBoard(chapter) ? null : chapter;
  }

  void bringBack(List<SavedPlace> places, List<TabBoard> kept) {
    final waiting = {for (final board in kept) board.id: board};
    final back = <Object>[];
    void add(Object id) {
      _tabs.tabs.add(PaneTab(id, _row._words.ways(id, _pages[id]).first));
      back.add(id);
    }

    for (final place in places) {
      final mode = Mode.kept(place.mode);
      if (mode == null) continue;
      if (place.board case final id?) {
        final board = waiting.remove(id);
        if (board != null) {
          final from = place.path;
          final id = _putBoard(
            board,
            mode.mode,
            place.player,
            from == null ? null : ChapterRef.at(from, section: place.section),
          );
          add(id..passing = place.passing);
        }
        continue;
      }
      final path = place.path;
      if (path == null && !mode.page) continue;
      final id = path == null
          ? mode.mode
          : ChapterRef.at(path, section: place.section);
      if (_tabs.isOpen(id) || back.contains(id)) continue;
      if (id is ChapterRef) {
        final shows = mode.mode.shape != ModeShape.page;
        _pages[id] = _DocumentPage.ofLastRun(
          id,
          place,
          shows ? mode.mode : Mode.pgnViewer,
        );
      }
      add(id);
    }
    // Settings that were lost, or older than the board, name no tab for it.
    for (final board in waiting.values) {
      add(_putBoard(board, Mode.repertoires, null));
    }
    _row._recent.insertAll(0, back);
    final open = _tabs.open;
    final at = max(0, open.indexOf(_row._shown));
    _tabs.restore([
      ...open.take(at),
      ...back,
      ...open.skip(at),
    ], _tabs.selected);
    _giveWay();
    _row._name();
  }

  /// [from] is the chapter it was looked at for, when it was.
  KeptBoard _putBoard(
    TabBoard kept,
    Mode mode,
    String? player, [
    ChapterRef? from,
  ]) {
    final board = KeptBoard(kept.chapter, id: kept.id)
      ..cursor = kept.cursor
      ..lookedAt = from == null ? null : (what: kept.name, from: from);
    _pages[board] =
        _DocumentPage(
            id: board,
            title: kept.name,
            mode: mode.shape == ModeShape.page ? Mode.repertoires : mode,
            board: board,
            asked: kept.asked,
          )
          ..cursor = kept.cursor
          ..side = kept.side
          ..opened = player;
    return board;
  }

  /// The empty board the window starts with takes a name none of those back
  /// has.
  void _giveWay() {
    final page = _pages[_row._shown];
    if (page == null || page.board == null || !_row._untouched(page)) return;
    page.title = '';
    page.title = _row._newBoardName();
  }

  /// The analysis board [id] up in [mode], where the last run was left; the
  /// empty one the window was made with when it is not among the tabs.
  Future<void> startOn(String id, Mode mode) async {
    final page = _pages.values
        .where((page) => page.board?.id == id)
        .firstOrNull;
    if (page == null) return _row.startEmpty(mode);
    final blank = _tabs.selected;
    page.mode = mode;
    await _row._select(page.id);
    if (!_row._disposed) await _row.closeIfBlank(blank);
  }
}
