import '../ui/pane_tabs.dart';

/// The tabs of the reading card: the moves, the
/// trainer, the opponent's replies, the explorer (the user's own book
/// among its sources), the search from the board and its values, the puzzle
/// being solved, what the user's book says about one of their games, and
/// the chapter's audit, and the filter over the open file's games. A new thing the card can show is a new value here, and the
/// compiler then asks for its arm in the card's body; the strip, the keys
/// know nothing about which tabs there are.
enum WorkspaceTab {
  moves('Moves'),
  notes('Notes'),
  analysis('Analysis'),
  review('Game review'),
  solitaire('Solitaire'),
  train('Train'),
  replies('Replies'),
  explorer('Explorer'),
  search('Expectimax'),
  audit('Audit'),
  puzzle('Puzzle'),
  book('Book'),
  filter('Filter'),
  player('Openings'),
  playerBook('My book'),
  about('About');

  const WorkspaceTab(this.title);

  final String title;

  PaneTab<WorkspaceTab> get tab => PaneTab(this, title);
}

/// The tabs that mean something with any document on the board; the
/// puzzle, the lesson and the book verdict belong to their modes.
List<PaneTab<WorkspaceTab>> get _documentTabs => [
  for (final tab in WorkspaceTab.values)
    if (tab != WorkspaceTab.puzzle &&
        tab != WorkspaceTab.book &&
        tab != WorkspaceTab.filter &&
        tab != WorkspaceTab.solitaire &&
        tab != WorkspaceTab.train &&
        tab != WorkspaceTab.player &&
        tab != WorkspaceTab.playerBook &&
        tab != WorkspaceTab.about)
      tab.tab,
];

/// Repertoires on Read and Edit start with the building tools;
/// `ActionLayout.startBuilding` keeps Moves and Expectimax of them, a tab
/// each.
PaneTabs<WorkspaceTab> newWorkspaceTabs() => PaneTabs(
  _documentTabs,
  open: const [WorkspaceTab.moves, WorkspaceTab.explorer, WorkspaceTab.search],
  selected: WorkspaceTab.search,
);

/// The card's tabs as the PGN Viewer and Study start: the moves, the
/// explorer.
/// Repertoire operations stay in Repertoires.
PaneTabs<WorkspaceTab> readingTabs() => PaneTabs(
  [
    WorkspaceTab.moves.tab,
    WorkspaceTab.notes.tab,
    WorkspaceTab.explorer.tab,
    WorkspaceTab.analysis.tab,
    WorkspaceTab.review.tab,
  ],
  open: const [WorkspaceTab.moves, WorkspaceTab.explorer, WorkspaceTab.review],
);

/// Study: the viewer's reading tools and Train. A chapter opens as a file
/// does in the viewer, on its moves alone; Train and the review open under
/// them when asked for.
PaneTabs<WorkspaceTab> studyTabs() => PaneTabs(
  [
    WorkspaceTab.moves.tab,
    WorkspaceTab.notes.tab,
    WorkspaceTab.train.tab,
    WorkspaceTab.explorer.tab,
    WorkspaceTab.analysis.tab,
    WorkspaceTab.review.tab,
    WorkspaceTab.solitaire.tab,
    const PaneTab(WorkspaceTab.book, 'My books'),
  ],
  open: const [WorkspaceTab.moves],
);

/// The PGN Viewer's tabs: Study's reading tools and the filter over the
/// file's games. A file opens as a book does, on its moves alone; the rest
/// are opened when wanted.
PaneTabs<WorkspaceTab> viewerTabs() => PaneTabs(
  [
    WorkspaceTab.moves.tab,
    WorkspaceTab.notes.tab,
    WorkspaceTab.explorer.tab,
    WorkspaceTab.filter.tab,
    WorkspaceTab.analysis.tab,
    WorkspaceTab.review.tab,
    WorkspaceTab.solitaire.tab,
    const PaneTab(WorkspaceTab.book, 'My books'),
  ],
  open: const [WorkspaceTab.moves],
);

/// The card's tabs in Repertoires on Train: Train first and always
/// there, the moves beside it to read a line in, and the explorer to be
/// shown when wanted.
PaneTabs<WorkspaceTab> trainerTabs() => PaneTabs(
  const [
    PaneTab(WorkspaceTab.train, 'Train', pinned: true),
    PaneTab(WorkspaceTab.analysis, 'Analysis'),
    PaneTab(WorkspaceTab.moves, 'Moves'),
    PaneTab(WorkspaceTab.explorer, 'Explorer'),
  ],
  open: const [WorkspaceTab.moves],
);

/// My games' tabs: the game on the board, the puzzle, what the user's book
/// says of the game, and its review; the explorer when wanted. While a
/// puzzle is up the Game tab is the game it came from. The repertoire's
/// tabs mean nothing here and are not offered.
PaneTabs<WorkspaceTab> myGamesTabs() => PaneTabs(
  const [
    PaneTab(WorkspaceTab.moves, 'Game'),
    PaneTab(WorkspaceTab.puzzle, 'Puzzle'),
    PaneTab(WorkspaceTab.book, 'Book'),
    PaneTab(WorkspaceTab.review, 'Review'),
    PaneTab(WorkspaceTab.explorer, 'Explorer'),
  ],
  open: const [
    WorkspaceTab.moves,
    WorkspaceTab.puzzle,
    WorkspaceTab.book,
    WorkspaceTab.review,
  ],
);
