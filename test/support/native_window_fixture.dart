import 'dart:io';

import 'package:chess_auto_prep/app/app_parts.dart';
import 'package:chess_auto_prep/app/environment.dart';
import 'package:chess_auto_prep/app/shell.dart';
import 'package:chess_auto_prep/app/window_input.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/move_policy.dart';
import 'package:chess_auto_prep/net/lichess_studies.dart';
import 'package:chess_auto_prep/storage/chapter_directory.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_file_store.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/storage/training_store.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../storage/store_fixture.dart';
import 'my_games_fixture.dart';
import 'scripted_bughouse.dart';
import 'scripted_explorer.dart';
import 'scripted_login.dart';
import 'study_fixture.dart';
import 'viewer_fixture.dart';
import 'window_fixture.dart';

/// Production composition over disposable native repertoire, book and training
/// storage. Only unavailable outside services are scripted; no model or engine
/// process is needed to observe storage ordering and derived answers.
final class NativeWindowFixture {
  NativeWindowFixture(
    this.disk, {
    required MovePolicy policy,
    TrainingStore? progress,
  }) {
    final store = PgnFileStore(
      documents: disk.documents,
      support: disk.support,
    );
    final root = p.join(disk.documents.path, 'repertoires');
    env = AppEnvironment(
      folders: (
        repertoires: root,
        studies: p.join(disk.documents.path, 'studies'),
        collections: p.join(disk.documents.path, 'pgn_collections'),
        gamesLibrary: p.join(disk.documents.path, 'games_library'),
        tacticsSet: ChapterRef.at(
          p.join(disk.documents.path, 'tactics_sets', 'Default.pgn'),
        ),
      ),
      store: store,
      settings: SettingsStore(support: disk.support),
      chapterFiles: ChapterDirectory(Directory(root), recovery: store.recovery),
      studyFiles: ScriptedStudyFiles(),
      libraryPicker: ScriptedPicker(),
      viewerPicker: ScriptedPicker(),
      recentFiles: ScriptedRecentFiles(),
      fileImport: ScriptedImport(),
      lichessLogin: ScriptedLogin(),
      readAccount: () async => null,
      writeAccount: (_) async => true,
      lichessStudies: ScriptedLichess(
        const StudyNotFetched(StudyFetchProblem.unreachable),
      ),
      lichessExplorer: ScriptedExplorerApi(),
      masterBook: ScriptedBook(),
      gameSites: const [],
      accounts: MemoryAccounts(),
      books: store.books,
      progressFiles:
          progress ?? TrainingStore(disk.documents, support: disk.support),
      models: OpponentModels.same(policy),
      launchEngine: ({required cores, required memoryMb}) async =>
          const StartFailed('offline test'),
      stopEngines: () async {},
      evalCache: () => throw StateError('No engine evaluations in this test'),
      keepTree: (_, _, {required runId}) async {},
      setFullScreen: (_) async {},
      bughouse: ScriptedBughouse().outside,
      now: () => DateTime.utc(2026, 9, 25),
      saveDelay: const Duration(days: 1),
      explorerDelay: Duration.zero,
      exitWait: const Duration(milliseconds: 20),
    );
    parts = AppParts(
      env,
      question: question,
      input: DialogInput(navigator),
      copyOnLeave: (_) async => null,
    );
  }

  final StoreFixture disk;
  final navigator = GlobalKey<NavigatorState>();
  final question = ScriptedDraftQuestion();
  late final AppEnvironment env;
  late final AppParts parts;

  Future<void> ready() async {
    await parts.start();
    await parts.books.load();
    await parts.catalog.synchronize();
  }

  /// The window over [parts].
  Widget window() => MaterialApp(
    navigatorKey: navigator,
    theme: darkTheme(),
    home: Shell(
      requests: parts.requests,
      workspace: parts.workspace,
      documents: parts.documents,
      training: parts.training,
      labs: parts.labs,
      players: parts.players,
      databases: parts.databases,
      tournaments: parts.tournaments,
      fullScreen: parts.fullScreen,
      settingRows: () => const [],
      settingsAlso: parts.settings,
    ),
  );

  void dispose() => parts.dispose();
}
