import '../features/bughouse/bughouse_lab.dart';
import '../features/bughouse/lab_engine.dart';
import '../features/library/chapter_outline.dart';
import '../features/library/library.dart';
import '../features/my_games/game_book.dart';
import '../features/my_games/my_games.dart';
import '../features/my_games/puzzle_trainer.dart';
import '../features/my_games/set_additions.dart';
import '../features/my_games/source_games.dart';
import '../features/my_games/tactics_set.dart';
import '../features/pgn_viewer/auto_play.dart';
import '../features/pgn_viewer/pgn_viewer.dart';
import '../features/study/studies.dart';
import '../features/trainer/due_today.dart';
import '../features/trainer/trainer.dart';
import '../storage/pgn_file_import.dart';
import '../storage/pgn_file_picker.dart';
import '../workspace/explorer/file_filter.dart';
import 'trap_training.dart';

/// What a mode fills the window with: its list beside the board, a page of
/// its own, or a page whose things each open on the board.
enum ModeShape { board, page, pageAndBoard }

/// The app's modes. Each one fills the left column beside the one
/// workspace; the documents each has open are its own, so going to a mode
/// brings back what it had on the board (`DocumentTabs`).
enum Mode {
  repertoires('Repertoires'),
  pgnViewer('PGN Viewer'),
  study('Study'),
  myGames('My games'),
  players('Players', ModeShape.pageAndBoard),
  databases('Databases', ModeShape.page),
  engineTournament('Engine tournament', ModeShape.page),
  bughouse('Bughouse', ModeShape.page);

  const Mode(this.label, [this.shape = ModeShape.board]);

  final String label;

  /// Whether the mode shows the board and the document tabs, or a page,
  /// which leaves the document where it is.
  final ModeShape shape;

  /// What the settings call the mode's board: a place on it, and its layout.
  /// A page is kept by [name], so the board beside it needs another.
  String get boardName => switch (this) {
    Mode.players => 'playerAnalysis',
    _ => name,
  };

  /// What the settings call Repertoires on Train: a place there, and the
  /// layout of its card.
  static const trainingName = 'trainer';

  /// What the settings call Repertoires with an opening book up in its list.
  static const booksName = 'books';

  /// What the settings call My games on its puzzles, which were a mode of
  /// their own.
  static const puzzlesName = 'tactics';

  /// The place kept under [name]: the mode, and what of it was up. Null for
  /// a name that is no mode's.
  static KeptPlace? kept(String name) {
    if (name == trainingName) {
      return const KeptPlace(Mode.repertoires, training: true);
    }
    if (name == booksName) {
      return const KeptPlace(Mode.repertoires, books: true);
    }
    if (name == puzzlesName) {
      return const KeptPlace(Mode.myGames, puzzles: true);
    }
    for (final mode in values) {
      if (mode.name == name) {
        return KeptPlace(mode, page: mode.shape != ModeShape.board);
      }
      if (mode.boardName == name) return KeptPlace(mode);
    }
    return null;
  }
}

/// A place's mode as the settings name it: on its page, or on its board,
/// in Repertoires on Train or with an opening book up in the list, and in
/// My games on its puzzles.
final class KeptPlace {
  const KeptPlace(
    this.mode, {
    this.page = false,
    this.training = false,
    this.books = false,
    this.puzzles = false,
  });

  final Mode mode;
  final bool page;
  final bool training;
  final bool books;
  final bool puzzles;
}

/// Task groups share their names and membership across navigation surfaces.
const modeGroups = {
  'Preparation': [Mode.repertoires, Mode.players],
  'Study & games': [Mode.pgnViewer, Mode.study, Mode.myGames],
  'Data & engines': [Mode.databases, Mode.engineTournament, Mode.bughouse],
};

/// The owners behind the lists of the modes that open documents: the
/// repertoires and the open chapter's outline, the studies, the PGN
/// Viewer's files and autoplay, and the filter over the open file's games.
/// Each disposes with this.
final class DocumentModes {
  const DocumentModes({
    required this.library,
    required this.outline,
    required this.studies,
    required this.viewer,
    required this.filter,
    required this.autoplay,
  });

  final Library library;
  final ChapterOutline outline;
  final Studies studies;
  final PgnViewer viewer;

  /// Which games of the open file pass: the viewer's list and the
  /// explorer's `This file` both read it.
  final FileFilter filter;

  /// The viewer's Space: the game played forward on its own.
  final AutoPlay autoplay;

  void dispose() {
    autoplay.dispose();
    outline.dispose();
    library.dispose();
    studies.dispose();
    viewer.dispose();
    filter.dispose();
  }
}

/// The owners behind the modes that train: training, and My games — the
/// user's own games read against the repertoires, the set of puzzles made
/// of their mistakes and its sittings.
final class TrainingModes {
  const TrainingModes({
    required this.tactics,
    required this.puzzles,
    required this.lines,
    required this.due,
    required this.additions,
    required this.myGames,
    required this.book,
    required this.sources,
    required this.traps,
  });

  final TacticsSet tactics;
  final PuzzleTrainer puzzles;

  /// The games the puzzles came from: the Game tab's and the list's.
  final SourceGames sources;

  /// Training's owner: the lines in scope and the sitting.
  final Trainer lines;

  /// How many lines are due, for the list of repertoires.
  final DueToday due;

  /// The way puzzles from reviewed games get into the set.
  final SetAdditions additions;

  /// The usernames and the review that mines their games into the set.
  final MyGames myGames;

  /// The user's games read against their repertoires.
  final GameBook book;

  /// A trap's line from the Positions list, trained in Repertoires.
  final TrapTraining traps;

  void dispose() {
    sources.dispose();
    due.dispose();
    lines.dispose();
    myGames.dispose();
    book.dispose();
    tactics.dispose();
    puzzles.dispose();
  }
}

/// The owners behind the labs, the modes with a screen of their own: the
/// Bughouse mode's table and what Hivemind makes of it, and the file dialog
/// and reader its moves are opened through.
final class LabModes {
  LabModes({
    required this.lab,
    required this.engine,
    required this.picker,
    required this.files,
  });

  final BughouseLab lab;
  final LabEngine engine;
  final PgnFilePicker picker;
  final PgnFileImport files;
  bool _disposed = false;

  /// Whether the parts have closed, so late file reads drop their result.
  bool get disposed => _disposed;

  void dispose() {
    _disposed = true;
    engine.dispose();
    lab.dispose();
  }
}
