import '../chess/bughouse/hivemind_options.dart';
import '../chess/tactics/game_ids.dart' show GameSite;
import '../features/bughouse/bughouse_lab.dart';
import '../features/bughouse/lab_engine.dart';
import '../features/library/chapter_outline.dart';
import '../features/library/library.dart';
import '../features/my_games/game_book.dart';
import '../features/my_games/my_games.dart';
import '../features/my_games/pgn_files.dart';
import '../features/my_games/puzzle_trainer.dart';
import '../features/my_games/set_additions.dart';
import '../features/my_games/source_games.dart';
import '../features/my_games/tactics_set.dart';
import '../features/pgn_viewer/auto_play.dart';
import '../features/pgn_viewer/pgn_viewer.dart';
import '../features/study/studies.dart';
import '../features/trainer/due_today.dart';
import '../features/trainer/trainer.dart';
import '../features/trainer/training_scope.dart';
import '../storage/my_accounts.dart';
import '../storage/my_games_files.dart';
import '../workspace/book/books.dart';
import '../workspace/book/repertoire_catalog.dart';
import '../workspace/document/document_saver.dart';
import '../workspace/document/document_session.dart';
import '../workspace/explorer/file_filter.dart';
import '../workspace/explorer/local_games.dart';
import '../workspace/workspace.dart';
import 'environment.dart';
import 'mode.dart';
import 'trap_training.dart';
import 'workspace_requests.dart';

/// The repertoires, the studies and the PGN Viewer.
DocumentModes wireDocumentModes(
  AppEnvironment env,
  DocumentSession session,
  DocumentSaver saver,
  Books books,
  RepertoireCatalog catalog,
) {
  final library = Library(
    files: env.chapterFiles,
    backupHistory: env.backupHistory,
    pendingWrites: env.pendingWrites,
    catalog: catalog,
    documents: env.store,
    saver: saver,
    session: session,
    picker: env.libraryPicker,
    root: env.folders.repertoires,
    books: books,
    now: env.now,
  );
  final filter = FileFilter(session);
  return DocumentModes(
    library: library,
    outline: ChapterOutline(library: library, session: session),
    studies: Studies(
      pendingWrites: env.pendingWrites,
      files: env.studyFiles,
      picker: env.viewerPicker,
      importer: env.fileImport,
      exporter: env.exportPgn,
      linkedPlayers: env.players,
      documents: env.store,
      session: session,
      saver: saver,
      lichess: env.lichessStudies,
      lichessWriter: env.lichessStudyWriter,
      openPage: env.openPage,
      root: env.folders.studies,
    ),
    viewer: PgnViewer(
      places: env.viewerPlaces,
      exporter: env.exportPgn,
      pendingWrites: env.pendingWrites,
      recent: env.recentFiles,
      picker: env.viewerPicker,
      import: env.fileImport,
      settings: env.settings,
      session: session,
      filter: filter,
      collections: env.folders.collections,
    ),
    filter: filter,
    autoplay: AutoPlay(session),
  );
}

/// Builds the [TrainingModes] and keeps My games' book in step: it reads
/// the games again when the repertoires are listed anew, or when a download
/// or a new username gives the accounts a new map — which the explorer's
/// `My games` hears too.
final class TrainingWiring {
  // long: one composition, each training mode built from the parts it shares.
  TrainingWiring(
    AppEnvironment env, {
    required Workspace workspace,
    required RepertoireCatalog catalog,
    required WorkspaceRequests requests,
    required Library library,
    required this.games,
  }) : _myGamesTree = workspace.myGamesTree {
    final session = workspace.session;
    final tactics = TacticsSet(
      documents: env.store,
      session: session,
      settings: env.settings,
      ref: env.folders.tacticsSet,
      pendingWrites: env.pendingWrites,
      now: env.now,
    );
    final puzzles = PuzzleTrainer(
      answersEngine: () => env.launchEngine(cores: 1, memoryMb: 64),
      set: tactics,
      session: session,
      analysis: workspace.analysis,
      settings: env.settings,
      open: (set, game) async =>
          await requests.open(set, game: game) is RequestDone,
      now: env.now,
    );
    final reader = ScopeReader(files: env.chapterFiles, documents: env.store);
    final trainer = Trainer(
      session: session,
      settings: env.settings,
      chapters: reader,
      files: env.progressFiles,
      analysis: workspace.analysis,
      time: (now: env.now, jitter: env.jitter),
      books: workspace.books,
      catalog: catalog,
      documents: env.store,
      pendingWrites: env.pendingWrites,
    );
    final additions = SetAdditions(
      pendingWrites: env.pendingWrites,
      documents: env.store,
      session: session,
      saver: workspace.saver,
      set: tactics,
    );
    modes = TrainingModes(
      additions: additions,
      traps: TrapTraining(
        requests: requests,
        session: session,
        library: library,
        trainer: trainer,
        documents: env.store,
        now: env.now,
      ),
      tactics: tactics,
      puzzles: puzzles,
      sources: SourceGames(
        trainer: puzzles,
        set: tactics,
        cache: games,
        accounts: env.accounts,
      ),
      lines: trainer,
      due: DueToday(
        trainer: trainer,
        files: env.progressFiles,
        reader: reader,
        catalog: catalog,
        books: workspace.books,
        now: env.now,
      ),
      myGames: MyGames(
        pendingWrites: env.pendingWrites,
        accounts: env.accounts,
        sites: env.gameSites,
        cache: games,
        set: additions,
        engine: env.startJobEngine,
        jobs: workspace.jobs,
        settings: env.settings,
        now: env.now,
        files: PgnFiles(
          picker: env.viewerPicker,
          files: env.fileImport,
          cache: games,
        ),
      ),
      book: GameBook(
        accounts: env.accounts,
        cache: games,
        shelf: workspace.shelf,
        books: workspace.books,
        settings: env.settings,
        mistakes: tactics.mistakes,
        readMistakes: tactics.load,
      ),
    );
    requests.myGames.resumeSitting = puzzles.comeBack;
    _catalog = catalog;
    _catalog.addListener(_repertoiresChanged);
    modes.myGames.addListener(_gamesMayHaveChanged);
  }

  final LocalGames _myGamesTree;
  late final TrainingModes modes;
  late final RepertoireCatalog _catalog;

  /// The user's downloaded games, one file per account: what the review,
  /// the book and the explorer read.
  final GamesCache games;

  /// The user's games as the book last heard of them: whose they are, which
  /// there are, and whether new names were being saved.
  Map<GameSite, Account>? _accountsSeen;
  int? _gamesSeen;
  bool? _savingSeen;

  int _catalogInputs = -1;
  void _repertoiresChanged() {
    if (_catalogInputs == _catalog.inputsRevision) return;
    _catalogInputs = _catalog.inputsRevision;
    final change = _catalog.admittedChange;
    modes.book.repertoiresChanged([?change], all: change == null);
  }

  void _gamesMayHaveChanged() {
    final MyGames(:accounts, :gamesRevision) = modes.myGames;
    final changed =
        !identical(accounts.bySite, _accountsSeen) ||
        gamesRevision != _gamesSeen;
    if (!changed && accounts.saving == _savingSeen) return;
    _accountsSeen = accounts.bySite;
    _gamesSeen = gamesRevision;
    _savingSeen = accounts.saving;
    modes.book.recheck();
    if (changed) _myGamesTree.forget();
  }

  void dispose() {
    _catalog.removeListener(_repertoiresChanged);
    modes.myGames.removeListener(_gamesMayHaveChanged);
    modes.dispose();
  }
}

/// The Bughouse mode over the environment's engine.
LabModes wireLabModes(AppEnvironment env) {
  final lab = BughouseLab();
  return LabModes(
    lab: lab,
    engine: LabEngine(
      lab: lab,
      startEngine: env.startHivemind,
      options: () => env.settings.value.hivemind,
      settingsChanged: env.settings,
      onUseCpu: () => env.settings.update(
        env.settings.value.copyWith(
          hivemind: env.settings.value.hivemind.copyWith(
            runOn: HivemindRunOn.cpu,
          ),
        ),
      ),
    ),
    picker: env.viewerPicker,
    files: env.fileImport,
  );
}
