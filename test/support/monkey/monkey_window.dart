import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;

import 'package:chess_auto_prep/app/app.dart';
import 'package:chess_auto_prep/app/app_parts.dart';
import 'package:chess_auto_prep/app/environment.dart';
import 'package:chess_auto_prep/app/exit_guard.dart';
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/shell.dart';
import 'package:chess_auto_prep/app/window_input.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/hivemind_engine.dart';
import 'package:chess_auto_prep/engines/move_policy.dart';
import 'package:chess_auto_prep/features/settings/setting_rows.dart';
import 'package:chess_auto_prep/storage/book_file.dart';
import 'package:chess_auto_prep/storage/book_list.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_text.dart';
import 'package:chess_auto_prep/storage/eval_cache.dart';
import 'package:chess_auto_prep/storage/my_accounts.dart';
import 'package:chess_auto_prep/storage/pgn_export.dart';
import 'package:chess_auto_prep/storage/recent_pgn_files.dart';
import 'package:chess_auto_prep/storage/saved_place.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/dialog_focus.dart';
import 'package:chess_auto_prep/ui/move_notation.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/document/save_copy.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../fixtures.dart';
import '../my_games_fixture.dart';
import '../scripted_bughouse.dart';
import '../scripted_explorer.dart';
import '../scripted_progress.dart';
import '../scripted_tournaments.dart';
import '../study_fixture.dart';
import '../tactics_fixture.dart';
import '../two_games_fixture.dart';
import '../viewer_fixture.dart';
import 'memory_disk.dart';
import 'monkey_outside.dart';
import 'monkey_players.dart';
import 'monkey_puzzles.dart';
import 'monkey_sides.dart';

/// What a player has when the monkey sits down.
enum Profile {
  empty,
  repertoire,
  training,
  study,
  games,
  players,
  mine,
  broken,
}

/// The files the file dialogs pick from, outside Documents.
const _downloaded = '/Downloads/new games.pgn';
const _downloadedBroken = '/Downloads/broken.pgn';

/// A PGN no one could have written: an unclosed tag, comment and bracket, an
/// illegal move and a game with no moves.
const _brokenPgn = '''
[Event "Broken
[White "Nobody"]

1. e4 e5 2. Ke3 {never closed (3. Nf3 Nc6 *

[Event "Second"]

) 1. zz9 ( ( 2. O-O-O-O #\$ 1-0

[FEN "not a position"]
''';

Map<String, List<int>> _filesOf(Profile profile) {
  final text = switch (profile) {
    Profile.empty => const <String, String>{},
    Profile.repertoire || Profile.training => const {
      '$repertoiresAt/KID/Main.pgn': blackChapter,
      '$repertoiresAt/KID/Notes with a very long name for one chapter of the '
              'King’s Indian Defence.pgn':
          emptyChapter,
      '$repertoiresAt/Queen’s Gambit/Course.pgn': whiteChapter,
      tacticsAt: tacticsSet,
    },
    Profile.study => const {
      '$studiesAt/Endgames.pgn': twoChapterStudy,
      '$studiesAt/Openings.pgn': threeChapterStudy,
      '$repertoiresAt/KID/Main.pgn': blackChapter,
    },
    Profile.games => const {
      '$collectionsAt/tata.pgn': threeGameFile,
      '$collectionsAt/odd.pgn': oddlySpelledGame,
      '$repertoiresAt/KID/Main.pgn': blackChapter,
      tacticsAt: tacticsSet,
    },
    Profile.players => const {
      '$collectionsAt/tata.pgn': threeGameFile,
      '$studiesAt/Endgames.pgn': twoChapterStudy,
      '$studiesAt/Openings.pgn': threeChapterStudy,
      '$repertoiresAt/KID/Main.pgn': blackChapter,
    },
    Profile.mine => {
      '$repertoiresAt/KID/Main.pgn': blackChapter,
      tacticsAt: '$twoPuzzles$customPuzzle',
    },
    Profile.broken => const {
      '$repertoiresAt/Broken/Bad.pgn': _brokenPgn,
      '$repertoiresAt/Broken/Good.pgn': whiteChapter,
      '$studiesAt/Bad study.pgn': _brokenPgn,
      '$collectionsAt/bad.pgn': _brokenPgn,
      tacticsAt: _brokenPgn,
    },
  };
  return {
    for (final entry in text.entries) entry.key: utf8.encode(entry.value),
    if (profile == Profile.broken) ...{
      '$repertoiresAt/Broken/Latin.pgn': latin1.encode(
        '[Event "Zürich"]\n\n1. d4 {schön} d5 *\n',
      ),
      '$repertoiresAt/Broken/Zipped.pgn': gzip.encode(utf8.encode('1. e4 *')),
    },
    _downloaded: utf8.encode(threeGameFile),
    _downloadedBroken: utf8.encode(_brokenPgn),
  };
}

/// Everything that outlives a window: the files, the settings and the rest
/// of what the app keeps, in memory. Each [MonkeyWindow] opens on it.
final class MonkeyProfile {
  MonkeyProfile(
    this.kind, {
    required this.now,
    required this.later,
    required this.scratch,
  });

  final Profile kind;
  final DateTime Function() now;
  final Later later;

  /// A real folder for the notes the games cache keeps beside its files.
  final String scratch;

  /// How many milliseconds the disk takes to answer.
  int diskTakes = 5;

  late final disk = MemoryDisk(
    {
      ..._filesOf(kind),
      if (kind == Profile.mine)
        p.join(scratch, 'games_library', 'lichess_me.pgn'): utf8.encode(
          twoSavedGames,
        ),
    },
    now: now,
    wait: () => later(diskTakes),
  );
  late final books = MemoryBooks(
    kind == Profile.repertoire || kind == Profile.training
        ? const BookList(
            books: [
              Book(id: 'one', name: 'Test book', repertoires: {'KID'}),
            ],
            active: 'one',
          )
        : BookList.empty,
  );
  final accounts = MemoryAccounts();
  late final players = MonkeyPlayers(later);
  final progress = ScriptedProgress()..takes = const Duration(milliseconds: 5);
  final places = MemoryPlaces();
  final drafts = MemoryDrafts();
  final recent = ScriptedRecentFiles();
  final tournaments = ScriptedTournaments();

  /// The app opens on the file it was last closed on.
  late Settings settings = Settings.defaults.copyWith(
    lastPlace: switch (kind) {
      Profile.empty => null,
      Profile.repertoire => SavedPlace(
        mode: Mode.repertoires.name,
        path: '$repertoiresAt/KID/Main.pgn',
      ),
      Profile.training => const SavedPlace(
        mode: Mode.trainingName,
        path: '$repertoiresAt/KID/Main.pgn',
      ),
      Profile.study => SavedPlace(
        mode: Mode.study.name,
        path: '$studiesAt/Endgames.pgn',
      ),
      Profile.games => SavedPlace(
        mode: Mode.pgnViewer.name,
        path: '$collectionsAt/tata.pgn',
      ),
      Profile.players => SavedPlace(
        mode: Mode.players.boardName,
        player: monkeyPeople.first.id,
      ),
      Profile.mine => const SavedPlace(
        mode: Mode.puzzlesName,
        path: tacticsAt,
        game: 1,
      ),
      Profile.broken => SavedPlace(
        mode: Mode.pgnViewer.name,
        path: '$collectionsAt/bad.pgn',
      ),
    },
  );

  /// What is always so of the puzzles, through every window opened.
  late final PuzzleLaws puzzles;

  /// The puzzle set as the disk has it; null when it is no text or was
  /// never one.
  String? _set() {
    final bytes = disk.files[tacticsAt];
    if (kind == Profile.broken || bytes == null) return null;
    return switch (readDocumentText(bytes)) {
      PlainText(:final text) => text,
      _ => null,
    };
  }

  /// What is wrong with the window as it stands, or null. Something may have
  /// [deleted] a puzzle, or [edited] a file from outside.
  String? problem(AppParts parts, bool deleted, bool edited) =>
      levelProblem(parts) ??
      sideProblem(parts) ??
      puzzles.problem(
        parts,
        mayDelete: deleted,
        mayLose: disk.wasFull || edited,
      );

  void seed() {
    puzzles = PuzzleLaws(_set, text: _set());
    if (kind == Profile.empty) return;
    accounts.accounts[GameSite.lichess] = const Account('Me');
    players.seed();
    recent.listing = const RecentFilesListed([_downloaded]);
  }
}

/// The app's window over a [MonkeyProfile], put together as `ChessAutoPrep`
/// puts it: the same parts, dialogs, notation and way out, over an outside
/// that answers by itself.
final class MonkeyWindow {
  MonkeyWindow(this.profile);

  final MonkeyProfile profile;
  final navigator = GlobalKey<NavigatorState>();
  final routes = RouteDepth();
  final _dialogFocus = DialogFocus();

  Later get _later => profile.later;
  late final explorer = MonkeyExplorer(_later);
  final engines = <MonkeyEngine>[];
  final _evals = EvalCache.inMemory();

  Future<EngineStart> _launch({
    required int cores,
    required int memoryMb,
  }) async {
    await _later(120);
    final engine = MonkeyEngine(_later);
    engines.add(engine);
    return Started(engine);
  }

  late final parts = AppParts(
    _environment(),
    question: DraftDialog(navigator),
    input: DialogInput(navigator),
    copyOnLeave: _copyOnLeave,
  );

  late final exit = AppExit(
    guard: parts.exit,
    navigatorKey: navigator,
    prepare: parts.prepareToClose,
    onCancelled: parts.resumeAfterClose,
    beforeExit: parts.finishForClose,
    stopEngines: () async {
      for (final engine in engines) {
        await engine.die();
      }
    },
    closeLog: () async {},
  );

  Future<CopyResult?> _copyOnLeave(DocumentSession session) async {
    final context = navigator.currentContext;
    if (context == null) return null;
    final source = CopySource(session);
    final name = await askCopyName(context);
    if (name == null) return null;
    if (!source.matches(session)) return copyOvertaken;
    return session.copyAside(name);
  }

  // long: the composition root, one value naming every way out of the app.
  AppEnvironment _environment() => AppEnvironment(
    folders: (
      repertoires: repertoiresAt,
      studies: studiesAt,
      collections: collectionsAt,
      gamesLibrary: p.join(profile.scratch, 'games_library'),
      tacticsSet: ChapterRef.at(tacticsAt),
    ),
    store: profile.disk,
    settings: SettingsStore(initial: profile.settings),
    chapterFiles: profile.disk.chapters,
    studyFiles: profile.disk.studies,
    libraryPicker: MonkeyPicker(_later, const [
      _downloaded,
      null,
      _downloadedBroken,
    ]),
    viewerPicker: MonkeyPicker(_later, const [
      '$collectionsAt/tata.pgn',
      _downloadedBroken,
      null,
      _downloaded,
    ]),
    recentFiles: profile.recent,
    viewerPlaces: profile.places,
    viewerDrafts: profile.drafts,
    fileImport: profile.disk,
    exportText: (name, _) async => '/Downloads/$name',
    exportPgn: PgnExport(pickDirectory: () async => null),
    lichessLogin: MonkeyLogin(_later),
    readAccount: () async => null,
    writeAccount: (_) async => true,
    lichessStudies: MonkeyStudies(_later),
    openPage: (_) async => true,
    lichessExplorer: explorer,
    masterBook: ScriptedBook(present: true),
    masterGames: p.join(profile.scratch, 'master_games.db'),
    masterCorpus: MonkeyCorpus(_later),
    gameSites: [for (final site in GameSite.values) MonkeySite(site, _later)],
    accounts: profile.accounts,
    books: profile.books,
    progressFiles: profile.progress,
    players: profile.players,
    playerRating: (id) async => (name: 'Player $id', rating: 2100),
    models: OpponentModels.same(MonkeyPolicy(_later)),
    launchEngine: _launch,
    readProblem: (path) async =>
        profile.disk.files.containsKey(path) ? null : 'gone',
    coresAvailable: 8,
    stopEngines: () async {},
    evalCache: () => _evals,
    keepTree: (_, _, {required runId}) async {},
    setFullScreen: (_) async {},
    bughouse: (
      launch: (options, preparing) async {
        await _later(150);
        return HivemindStarted(ScriptedHivemind());
      },
      gpu: null,
      nvidia: () async => null,
      builtInProblem: () async => null,
    ),
    tournaments: profile.tournaments,
    launchTournament: (_, _) async {
      await _later(100);
      return Started(MonkeyEngine(_later));
    },
    now: profile.now,
    close: _evals.close,
  );

  List<SettingGroup> _settingRows() => settingGroups(
    store: parts.settings,
    coresAvailable: 8,
    account: parts.account,
    openLogFolder: () {},
    openLicences: () {},
    version: '2.0.8',
    copyDiagnostics: () {},
    bughouse: (
      gpu: null,
      nvidia: null,
      nvidiaKnown: true,
      builtInProblem: null,
      builtInNote: 'Ships with the app; runs on the CPU',
      pickExecutable: () async => null,
    ),
  );

  Widget widget() => MaterialApp(
    key: ValueKey(this),
    navigatorKey: navigator,
    navigatorObservers: [routes, _dialogFocus],
    theme: darkTheme(),
    debugShowCheckedModeBanner: false,
    builder: (context, child) => ListenableBuilder(
      listenable: parts.settings,
      builder: (context, _) => MoveNotation(
        figurines: parts.settings.value.figurines,
        child: child!,
      ),
    ),
    home: ValueListenableBuilder<bool>(
      valueListenable: exit.closing,
      builder: (context, closing, child) => AbsorbPointer(
        absorbing: closing,
        child: ExcludeFocus(excluding: closing, child: child!),
      ),
      child: Shell(
        requests: parts.requests,
        workspace: parts.workspace,
        documents: parts.documents,
        training: parts.training,
        labs: parts.labs,
        players: parts.players,
        databases: parts.databases,
        tournaments: parts.tournaments,
        fullScreen: parts.fullScreen,
        settingRows: _settingRows,
        settingsAlso: Listenable.merge([parts.account, ?parts.tournaments]),
      ),
    ),
  );

  void dispose() {
    profile.settings = parts.settings.value;
    parts.dispose();
    exit.closing.dispose();
  }
}

/// How many routes are over the window.
final class RouteDepth extends NavigatorObserver {
  final _over = <Route<Object?>>[];

  /// The dialogs and menus up, the last on top.
  List<Route<Object?>> get over => _over;

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) {
    if (previousRoute != null) _over.add(route);
  }

  @override
  void didPop(Route<Object?> route, Route<Object?>? previousRoute) =>
      _over.remove(route);

  @override
  void didRemove(Route<Object?> route, Route<Object?>? previousRoute) =>
      _over.remove(route);
}
