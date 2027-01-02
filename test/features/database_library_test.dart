import 'dart:async';
import 'dart:io';

import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/features/databases/database_library.dart';
import 'package:chess_auto_prep/features/databases/twic_download.dart';
import 'package:chess_auto_prep/storage/disk_usage.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import '../support/scripted_corpus.dart';
import '../support/scripted_store.dart';
import '../support/viewer_fixture.dart';

const alice = (
  id: 1,
  white: 'Alice',
  black: 'Bob',
  event: 'Club',
  date: '2026.09.27',
  eco: 'C20',
  result: '1-0',
  whiteElo: 2400,
  blackElo: 2300,
  moves: '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6',
);

class DelayedCorpus extends ScriptedCorpus {
  Completer<CorpusResult<CorpusPage>>? delayed;
  final entered = Completer<void>();
  @override
  Future<CorpusResult<CorpusSize>> size(String path) async => const CorpusRead((
    games: 1,
    unindexed: 0,
    unplaced: 0,
    bytes: 100,
    firstDate: '2026.09.27',
    lastDate: '2026.09.27',
    firstIssue: 0,
    lastIssue: 0,
    imports: 0,
  ));
  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async {
    if (filter.rules.isEmpty && delayed != null) {
      if (!entered.isCompleted) entered.complete();
      return delayed!.future;
    }
    return const CorpusRead((games: [alice], more: false));
  }

  @override
  Future<CorpusResult<String>> game(String path, int id) async =>
      const CorpusRead('[White "Alice"]\n[Black "Bob"]\n\n1. e4 e5 *');

  /// Holds every import until completed.
  Completer<void>? importing;

  /// Why imports and indexing fail, when they do.
  String? broken;
  @override
  Future<CorpusResult<(int, int)>> importPgn(String source, String path) async {
    await importing?.future;
    if (broken case final why?) return CorpusFailure(why);
    return const CorpusRead((1, 0));
  }

  @override
  Future<CorpusResult<({int indexed, int left})>> indexGames(
    String path,
  ) async {
    if (broken case final why?) return CorpusFailure(why);
    return super.indexGames(path);
  }
}

enum _Hold { search, count }

/// Reads any rules until it is overtaken, as a pattern that never ends does.
final class _HeldCorpus extends DelayedCorpus {
  _Hold holds = _Hold.search;

  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async {
    if (holds == _Hold.search && !filter.rules.isEmpty) {
      await cancel;
      return const CorpusFailure('');
    }
    return super.search(path, filter, among: among, cancel: cancel);
  }

  @override
  Future<CorpusResult<CorpusCount>> count(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async {
    await cancel;
    return const CorpusFailure('');
  }
}

CorpusFilter _player(String name) => CorpusFilter(
  rules: GameFilter(rules: [HeaderRule(value: name)]),
);

/// Keeps whether the file was still there when its search was stopped.
final class _WatchedCorpus extends DelayedCorpus {
  bool? thereAtTheEnd;

  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async {
    if (!filter.rules.isEmpty && thereAtTheEnd == null) {
      await cancel;
      thereAtTheEnd = File(path).existsSync();
    }
    return super.search(path, filter, among: among, cancel: cancel);
  }
}

void main() {
  late DatabaseLibrary library;
  late DelayedCorpus corpus;
  late ScriptedDocumentStore documents;
  setUp(() {
    corpus = DelayedCorpus();
    documents = ScriptedDocumentStore();
    library = DatabaseLibrary(
      path: '/master_games.db',
      corpus: corpus,
      picker: ScriptedPicker(),
      documents: documents,
      collections: '/collections',
      pending: PendingWrites(),
    );
  });
  tearDown(() => library.dispose());

  group('a database on the disk', () {
    late Directory folder;
    late String path;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('database-library-');
      addTearDown(() => folder.deleteSync(recursive: true));
      path = p.join(folder.path, 'master_games.db');
    });

    // Windows deletes no file that is being read.
    test('is read by no search once it is being deleted', () async {
      File(path).writeAsStringSync('games');
      final corpus = _WatchedCorpus();
      final databases = DatabaseLibrary(
        path: path,
        corpus: corpus,
        picker: ScriptedPicker(),
        documents: documents,
        collections: '/collections',
        pending: PendingWrites(),
      );
      addTearDown(databases.dispose);
      await databases.refresh();
      unawaited(databases.search(_player('Alice')));
      await pumpEventQueue();
      expect(databases.activity, DatabaseActivity.reading);
      await databases.remove((
        name: 'Master games',
        path: path,
        bytes: 5,
        removable: true,
      ));
      expect(corpus.thereAtTheEnd, isTrue);
      expect(File(path).existsSync(), isFalse);
      expect(databases.message, 'Deleted Master games · freed 5 B.');
    });

    test('deleted as the page is closed is read no more', () async {
      final measured = Completer<List<StoreUsage>>();
      final databases = DatabaseLibrary(
        path: path,
        corpus: corpus,
        picker: ScriptedPicker(),
        documents: documents,
        collections: '/collections',
        pending: PendingWrites(),
        places: (stores: const [], support: folder.path, derived: const []),
        measureWith: (_) => measured.future,
      );
      final removed = databases.remove((
        name: 'Master games',
        path: path,
        bytes: 5,
        removable: true,
      ));
      while (!databases.measuring) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      databases.dispose();
      measured.complete(const []);
      await expectLater(removed, completes);
    });
  });

  test('rules that take long say so until they are changed', () async {
    final held = _HeldCorpus();
    final waiting = DatabaseLibrary(
      path: '/master_games.db',
      corpus: held,
      picker: ScriptedPicker(),
      documents: documents,
      collections: '/collections',
      pending: PendingWrites(),
      patience: const Duration(milliseconds: 20),
    );
    addTearDown(waiting.dispose);
    final searching = waiting.search(_player('Alice'));
    expect(waiting.slow, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(waiting.slow, isTrue);
    // Clearing the rules stops the search and the saying so.
    unawaited(waiting.search(const CorpusFilter()));
    expect(waiting.slow, isFalse);
    await searching;
    expect(waiting.page.games.single.white, 'Alice');

    // The first page may come at once and the count take for ever.
    held.holds = _Hold.count;
    await waiting.search(_player('Alice'));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(waiting.activity, DatabaseActivity.idle);
    expect(waiting.slow, isTrue);
    await waiting.search(const CorpusFilter());
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(waiting.slow, isFalse);
  });

  test('a delayed error for old filters cannot replace the new ones', () async {
    corpus.delayed = Completer();
    final reading = library.refresh();
    await corpus.entered.future;
    unawaited(library.search(_player('Alice')));
    corpus.delayed!.complete(const CorpusFailure('old filters failed'));
    await reading;
    expect(ruleValue(library.filter, playerField), 'Alice');
    expect(library.page.games.single.white, 'Alice');
    expect(library.problem, isNull);
    expect(library.activity, DatabaseActivity.idle);
  });

  test(
    'opening the same game reuses its document instead of duplicating',
    () async {
      final first = await library.keep(alice);
      final again = await library.keep(alice);
      expect(first, isNotNull);
      expect(again, first);
      expect(documents.documents.length, 1);
      expect(library.opening, isNull);
      // Named for the game, with no word or bracket cut short.
      expect(
        p.basenameWithoutExtension(first!.path),
        matches(RegExp(r'^Alice - Bob \(database [0-9a-f]{12}\)$')),
      );
    },
  );

  test(
    'a storage measurement that fails says so and keeps the page usable',
    () async {
      final measuring = DatabaseLibrary(
        path: '/master_games.db',
        corpus: corpus,
        picker: ScriptedPicker(),
        documents: documents,
        collections: '/collections',
        pending: PendingWrites(),
        places: (stores: const [], support: '/support', derived: const []),
        measureWith: (_) async => throw StateError('Isolate exited'),
      );
      addTearDown(measuring.dispose);
      await measuring.measure();
      expect(measuring.problem, 'Could not measure the storage.');
      expect(measuring.measuring, isFalse);
      await measuring.refresh();
      expect(measuring.page.games.single.white, 'Alice');
    },
  );

  group('why a job failed', () {
    late DatabaseLibrary databases;
    late Directory locked;
    setUp(() {
      corpus.broken = 'The disk is full.';
      locked = Directory.systemTemp.createTempSync('locked-store-');
      databases = DatabaseLibrary(
        path: '/master_games.db',
        corpus: corpus,
        picker: ScriptedPicker('/games.pgn'),
        documents: documents,
        collections: '/collections',
        pending: PendingWrites(),
        places: (stores: const [], support: '/support', derived: const []),
        measureWith: (_) async => const [],
      );
    });
    tearDown(() {
      databases.dispose();
      locked.deleteSync(recursive: true);
    });

    test('a deletion’s stays until the player searches', () async {
      final path = p.join(locked.path, 'old.bak');
      File(path).writeAsStringSync('kept');
      Process.runSync('chmod', ['555', locked.path]);
      addTearDown(() => Process.runSync('chmod', ['755', locked.path]));
      await databases.remove((
        name: 'Old copy',
        path: path,
        bytes: 4,
        removable: true,
      ));
      expect(databases.problem, startsWith('Could not delete Old copy:'));
      // Reading the database again is not a search of the player's.
      await databases.refresh();
      expect(databases.problem, startsWith('Could not delete Old copy:'));
      await databases.search(_player('Alice'));
      expect(databases.problem, isNull);
    }, testOn: '!windows');

    test('an import’s stays, over the games searched for meanwhile', () async {
      await databases.refresh();
      corpus.importing = Completer();
      final importing = databases.importFile();
      await pumpEventQueue();
      await databases.search(_player('Alice'));
      expect(databases.counted, isFalse);
      corpus.importing!.complete();
      await importing;
      await pumpEventQueue();
      expect(databases.problem, 'The disk is full.');
      expect(databases.counted, isTrue);
      expect(databases.activity, DatabaseActivity.idle);
    });

    test('indexing’s stays until the next job', () async {
      await databases.indexGames();
      expect(databases.problem, 'The disk is full.');
      expect(databases.message, isNull);
      corpus.broken = null;
      await databases.importFile();
      expect(databases.problem, isNull);
      expect(databases.message, 'Imported 1 game · 0 skipped.');
    });

    test('a search’s own goes with the next read', () async {
      corpus.delayed = Completer()
        ..complete(const CorpusFailure('Cannot be read.'));
      await databases.refresh();
      expect(databases.problem, 'Cannot be read.');
      corpus.delayed = null;
      await databases.refresh();
      expect(databases.problem, isNull);
    });
  });

  group('one writer to master_games.db at a time', () {
    late ScriptedPicker picker;
    late Completer<void> answered;
    late Completer<http.Response> index;
    var clients = 0;
    DatabaseLibrary withDownload() {
      clients = 0;
      answered = Completer();
      index = Completer();
      picker = ScriptedPicker('/games.pgn');
      final download = TwicDownload(
        '/master_games.db',
        client: () {
          clients++;
          return MockClient((request) {
            if (!answered.isCompleted) answered.complete();
            return index.future;
          });
        },
      );
      return DatabaseLibrary(
        path: '/master_games.db',
        corpus: corpus,
        picker: picker,
        documents: documents,
        collections: '/collections',
        pending: PendingWrites(),
        download: download,
      );
    }

    test('a TWIC download waits for a running import', () async {
      final databases = withDownload();
      addTearDown(databases.dispose);
      corpus.importing = Completer();
      final importing = databases.importFile();
      await pumpEventQueue();
      expect(databases.busy, isTrue);
      await databases.downloadTwic(1);
      expect(clients, 0);
      expect(databases.download!.running, isFalse);
      expect(databases.message, 'Wait for the import to finish.');
      corpus.importing!.complete();
      await importing;
      expect(databases.message, 'Imported 1 game · 0 skipped.');
      expect(databases.busy, isFalse);
    });

    test('an import waits for a running TWIC download', () async {
      final databases = withDownload();
      addTearDown(databases.dispose);
      final downloading = databases.downloadTwic(1);
      await answered.future;
      expect(databases.busy, isTrue);
      await databases.importFile();
      expect(picker.startedIn, isEmpty);
      expect(databases.activity, isNot(DatabaseActivity.importing));
      index.complete(http.Response('', 503));
      await downloading;
      expect(databases.download!.problem, contains('503'));
      expect(databases.busy, isFalse);
    });
  });
}
