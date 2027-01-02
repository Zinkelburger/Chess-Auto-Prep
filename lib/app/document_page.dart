part of 'document_tabs.dart';

/// One tab of [DocumentTabs]: its document, and where that was left.
final class _DocumentPage {
  _DocumentPage({
    required this.id,
    required this.title,
    required this.mode,
    this.source,
    this.board,
    this.viewedFile = false,
    this.asked = false,
  });

  /// The tab of [source], which the last run had open as [saved] says.
  factory _DocumentPage.ofLastRun(
    ChapterRef source,
    SavedPlace saved,
    Mode mode,
  ) =>
      _DocumentPage(
          id: source,
          title: source.name,
          mode: mode,
          source: source,
          viewedFile: mode == Mode.pgnViewer && saved.game != null,
        )
        ..game = saved.game
        ..opened = saved.player;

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

  /// Whether the user asked for this board with the row's `+`: it is of the
  /// mode it was made in, and no other takes it.
  final bool asked;

  /// Whether this is an empty board the user has not been shown, behind a
  /// page: it has no tab until it is.
  bool hidden = false;

  /// Whether its board, closed, gives way to the next line looked at once it
  /// is open again ([KeptBoard.passing]).
  bool passed = false;

  int? game;

  /// Where the board was left; null in a tab of the last run not yet read.
  NodePath? cursor;
  Side? side;
  RetainedDraft? draft;

  /// The undo of saves this tab's file made, while another document is up.
  SetAsideUndo? undo;

  /// Whether this is an analysis board, set aside, that nothing was done
  /// on.
  bool get isBlank => board?.isBlank() ?? false;

  static KeptBoard emptyBoard() =>
      KeptBoard(board_texts.analysisBoard(side: Side.white));

  /// Whether this, an empty board, may be taken into any mode: not one the
  /// user asked for, nor a person's.
  bool get wanders => !asked && mode.shape != ModeShape.pageAndBoard;

  /// The mode an empty board in place of this is for: its own, unless that
  /// has no board with nobody open.
  Mode get boardMode => mode.shape == ModeShape.board ? mode : Mode.repertoires;

  /// The chapter the board is looked at for is called what [now] says, if
  /// that is anything new.
  void lookedAtGoesBy(ChapterRef? Function(ChapterRef) now) {
    if (board?.lookedAt case (:final what, :final from)?) {
      if (now(from) case final to?) board!.lookedAt = (what: what, from: to);
    }
  }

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
    draft = draft?.inFile(to.fileName);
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

  final over = Completer<void>();

  /// Whether the user has asked for nothing newer.
  bool get wanted => asked?.current ?? true;
}

/// What the tabs of [DocumentTabs] are called.
final class _TabWords {
  _TabWords(this._requests, this._pages);

  final WorkspaceRequests _requests;
  final Map<Object, _DocumentPage> _pages;

  /// `Analysis`, or the first `Analysis 2` none of [pages] has.
  String boardName(Iterable<_DocumentPage> pages) {
    final taken = {for (final page in pages) _ownName(page)};
    var name = board_texts.analysisBoardName;
    for (var n = 2; taken.contains(name); n++) {
      name = '${board_texts.analysisBoardName} $n';
    }
    return name;
  }

  /// What the tab [id] may be called, the shortest first: its document's
  /// name, then with its repertoire or mode before it, then with its file or
  /// folder. A repertoire's first chapter is called by the repertoire: most
  /// have a `Main`. Beside another chapter of the same one it says both, as
  /// one inside another chapter always does; two of one name say what they are
  /// in.
  List<String> ways(Object id, _DocumentPage? page) {
    if (page == null) return [(id as Mode).label];
    if (_isViewers(page)) return _fileWays(page);
    if (page.board?.lookedAt case (:final what, :final from)?) {
      final folder = from.repertoire;
      return page.mode == Mode.repertoires
          ? ['$what · $folder', '$what · $folder · ${from.name}']
          : ['$what · ${from.name}', '$what · $folder · ${from.name}'];
    }
    final name = _ownName(page);
    final source = page.source;
    // A person's games go by the person, whichever file they are in.
    if (source != null && page.mode == Mode.players && name != page.title) {
      return [
        name,
        '$name · ${page.title}',
        '$name · ${source.repertoire} · ${page.title}',
      ];
    }
    final repertoire = page.mode == Mode.repertoires && source != null
        ? source.repertoire
        : null;
    final inside = repertoire != null && source!.fullName != source.name;
    return [
      if (repertoire == null || name != Library.firstChapter)
        name
      else if (!inside && !_besideAnother(source!))
        repertoire,
      '${repertoire ?? (page.mode == Mode.pgnViewer ? 'Viewer' : page.mode.label)} · $name',
      if (source?.section != null)
        '${source!.fileName} · $name'
      else if (source != null && repertoire == null)
        '${source.repertoire} · $name',
      if (inside) '$repertoire · ${source.fullName}',
    ];
  }

  bool _isViewers(_DocumentPage page) =>
      page.mode == Mode.pgnViewer &&
      page.source != null &&
      page.source!.section == null;

  /// A file of the viewer is called what its list calls it, then with what
  /// the list says after that, then with its folder.
  List<String> _fileWays(_DocumentPage page) {
    final name = _fileTitle(page.source!.path);
    final folder = p.basename(p.dirname(page.source!.path));
    return [
      name.title,
      if (name.rest.isNotEmpty) name.whole,
      'Viewer · ${name.whole}',
      '$folder · ${name.whole}',
      '$folder · ${page.title}',
    ];
  }

  /// A file the list no longer has is told from the others in the row.
  FileTitle _fileTitle(String path) {
    final listed = _requests.viewer.fileNames;
    if (listed[path] case final name?) return name;
    final paths = {
      ...listed.keys,
      for (final page in _pages.values)
        if (_isViewers(page)) page.source!.path,
      path,
    }.toList();
    return fileTitles([for (final path in paths) p.basename(path)])[paths
        .indexOf(path)];
  }

  /// Whether another chapter of the repertoire of [chapter] has a tab.
  bool _besideAnother(ChapterRef chapter) => _pages.values.any((other) {
    final source = other.source;
    return other.mode == Mode.repertoires &&
        source != null &&
        source != chapter &&
        source.repertoire == chapter.repertoire;
  });

  /// The mode, what of it, and the document: `Repertoires · KID · Main`.
  String whole(_DocumentPage page) => [
    page.mode.label,
    if (page.mode == Mode.repertoires && page.source != null)
      page.source!.repertoire,
    if (page.mode == Mode.players)
      if (_person(page) case final person? when person != _ownName(page))
        person,
    // A chapter inside others, after theirs.
    if (page.mode == Mode.repertoires && page.source != null)
      page.source!.fullName
    else
      _ownName(page),
    if (_isPersons(page) && page.source != null && _ownName(page) != page.title)
      page.title,
  ].join(' · ');

  String _ownName(_DocumentPage page) {
    if (page.board?.lookedAt case (:final what, :final from)?) {
      return '$what · ${from.name}';
    }
    if (isPuzzles(page)) return MyGamesPart.puzzles.label;
    return _isPersons(page) ? _person(page) ?? page.title : page.title;
  }

  /// Whether [page] goes by the person open in Players: any file of their
  /// games, and the board they were opened on.
  bool _isPersons(_DocumentPage page) =>
      page.mode == Mode.players && page.source != null || _isTheirs(page);

  /// Whether [page] is the board a person was opened on: not one made since
  /// beside it.
  bool _isTheirs(_DocumentPage page) {
    bool isBoard(_DocumentPage page) =>
        page.mode == Mode.players && page.board != null && !page.asked;
    if (!isBoard(page)) return false;
    final first = _pages.values
        .where((other) => isBoard(other) && other.opened == page.opened)
        .firstOrNull;
    return first == null || first == page;
  }

  String? _person(_DocumentPage page) => switch (page.opened) {
    final id? => _requests.openedName?.call(Mode.players, id),
    null => null,
  };

  /// Whether [page] is the puzzles of My games, rather than their file read
  /// as one in another mode.
  bool isPuzzles(_DocumentPage page) =>
      page.mode == Mode.myGames && _requests.myGames.isSet(page.source);
}
