import 'dart:async';
import 'dart:io';

import 'package:chess_auto_prep/features/databases/database_library.dart';
import 'package:chess_auto_prep/features/databases/databases_screen.dart';
import 'package:chess_auto_prep/features/databases/storage_list.dart';
import 'package:chess_auto_prep/features/databases/twic_download.dart';
import 'package:chess_auto_prep/storage/disk_usage.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/databases_page.dart';
import '../support/listed_corpus.dart';
import '../support/scripted_corpus.dart';
import '../support/scripted_store.dart';
import '../support/viewer_fixture.dart';

void main() {
  late Directory support;
  late String master;
  late String leftover;
  late String repertoire;

  setUp(() async {
    support = Directory.systemTemp.createTempSync('v2-database-storage-');
    master = p.join(support.path, 'master_games.db');
    leftover = p.join(support.path, 'master_games.db.pre-v3.bak');
    repertoire = p.join(support.path, 'repertoires', 'KID.pgn');
    File(master).writeAsBytesSync(List.filled(3000, 1));
    File('$master-wal').writeAsBytesSync(List.filled(100, 1));
    File(leftover).writeAsBytesSync(List.filled(5000, 1));
    File(repertoire)
      ..createSync(recursive: true)
      ..writeAsStringSync('1. d4 *');
  });
  tearDown(() => support.deleteSync(recursive: true));

  DatabaseLibrary library({TwicDownload? download}) => DatabaseLibrary(
    path: master,
    corpus: const SqliteMasterCorpus(),
    picker: ScriptedPicker(),
    documents: ScriptedDocumentStore(),
    collections: p.join(support.path, 'collections'),
    pending: PendingWrites(),
    download: download,
    places: (
      support: support.path,
      derived: const ['master_games.db'],
      stores: [
        (name: 'Master games', path: master, removable: true),
        (name: 'Repertoires', path: p.dirname(repertoire), removable: false),
      ],
    ),
  );

  test('deleting a store frees it and measures again; user folders are '
      'never removable', () async {
    final databases = library();
    addTearDown(databases.dispose);
    await databases.measure();
    expect(
      {for (final s in databases.storage) s.name: (s.bytes, s.removable)},
      {
        'Master games': (3100, true),
        'Repertoires': (7, false),
        'Leftover master_games.db.pre-v3.bak': (5000, true),
      },
    );
    await databases.remove(databases.storage.last);
    await databases.remove(databases.storage[1]);
    expect(File(leftover).existsSync(), isFalse);
    expect(File(repertoire).existsSync(), isTrue);
    expect(databases.message, contains('freed 4.9 KB'));
    expect(databases.storage.map((s) => s.name), [
      'Master games',
      'Repertoires',
    ]);
  });

  test('a store deleted while a measurement runs is measured again, so it '
      'does not stay in the list', () async {
    final first = Completer<List<StoreUsage>>();
    var measured = 0;
    final databases = DatabaseLibrary(
      path: master,
      corpus: const SqliteMasterCorpus(),
      picker: ScriptedPicker(),
      documents: ScriptedDocumentStore(),
      collections: p.join(support.path, 'collections'),
      pending: PendingWrites(),
      places: (
        support: support.path,
        derived: const ['master_games.db'],
        stores: [(name: 'Master games', path: master, removable: true)],
      ),
      measureWith: (places) {
        measured++;
        if (measured == 1) return first.future;
        return Future.value(const <StoreUsage>[]);
      },
    );
    addTearDown(databases.dispose);
    const old = (
      name: 'Leftover master_games.db.pre-v3.bak',
      path: '',
      bytes: 5000,
      removable: true,
    );
    final running = databases.measure();
    // Sized before the delete, published after it.
    await databases.measure();
    first.complete(const [old]);
    await running;
    expect(measured, 2);
    expect(databases.storage, isEmpty);
    expect(databases.measuring, isFalse);
  });

  test('an import measures the storage again, so the total is not the size '
      'from before it', () async {
    final databases = DatabaseLibrary(
      path: master,
      corpus: _GrowingCorpus(master),
      picker: ScriptedPicker('/games.pgn'),
      documents: ScriptedDocumentStore(),
      collections: p.join(support.path, 'collections'),
      pending: PendingWrites(),
      places: (
        support: support.path,
        derived: const ['master_games.db'],
        stores: [(name: 'Master games', path: master, removable: true)],
      ),
    );
    addTearDown(databases.dispose);
    await databases.measure();
    expect(databases.storage.first.bytes, 3100);
    await databases.importFile();
    await pumpEventQueue();
    expect(databases.storage.first.bytes, 3100 + 4000);
  });

  test('a running download keeps its database from being deleted', () async {
    final download = TwicDownload(master)..running = true;
    final databases = library(download: download);
    addTearDown(databases.dispose);
    await databases.measure();
    await databases.remove(databases.storage.first);
    expect(File(master).existsSync(), isTrue);
    download.running = false;
    await databases.remove(databases.storage.first);
    expect(File(master).existsSync(), isFalse);
    expect(File('$master-wal').existsSync(), isFalse);
  });

  testWidgets('in Storage, Delete asks first and then frees the file', (
    tester,
  ) async {
    final databases = library();
    addTearDown(databases.dispose);
    await tester.runAsync(databases.measure);
    await tester.pumpWidget(DatabasesPage(databases));
    unawaited(
      showStorage(tester.element(find.byType(DatabasesScreen)), databases),
    );
    await tester.pumpAndSettle();
    expect(find.text('Storage · 7.9 KB'), findsOneWidget);
    expect(find.byTooltip('Delete Repertoires…'), findsNothing);
    await tester.tap(find.byTooltip('Delete Master games…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(File(master).existsSync(), isTrue);
    await tester.tap(find.byTooltip('Delete Master games…'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    // The delete, the measure and the recount are real disk work: let them
    // run, pumping between, instead of settling on a progress animation.
    bool busy() =>
        databases.message == null ||
        databases.measuring ||
        databases.activity != DatabaseActivity.idle;
    await tester.pump();
    for (var i = 0; i < 300 && busy(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(busy(), isFalse);
    expect(File(master).existsSync(), isFalse);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Deleted Master games'), findsOneWidget);
  });

  /// A page of games that keeps what [measure] finds.
  DatabaseLibrary listed({
    required StoragePlaces places,
    required Future<List<StoreUsage>> Function(StoragePlaces) measure,
  }) {
    final databases = DatabaseLibrary(
      path: '/master_games.db',
      corpus: ListedCorpus(),
      picker: ScriptedPicker('/games.pgn'),
      documents: ScriptedDocumentStore(),
      collections: '/collections',
      pending: PendingWrites(),
      places: places,
      measureWith: measure,
    );
    addTearDown(databases.dispose);
    return databases;
  }

  /// The Storage dialog, which the File menu opens.
  Future<void> openStorage(WidgetTester tester, DatabaseLibrary library) async {
    final context = tester.element(find.byType(DatabasesScreen));
    unawaited(showStorage(context, library));
    await tester.pumpAndSettle();
  }

  testWidgets('Storage says it is measuring until the first sizes come, and '
      'lists only the stores that hold something', (tester) async {
    final sizes = Completer<List<StoreUsage>>();
    final databases = listed(
      places: (support: '/support', derived: const [], stores: const []),
      measure: (_) => sizes.future,
    );
    await tester.pumpWidget(DatabasesPage(databases));
    unawaited(databases.measure());
    await openStorage(tester, databases);
    expect(find.text('Storage · measuring…'), findsOneWidget);
    sizes.complete(const [
      (name: 'Master games', path: '/m', bytes: 2048, removable: true),
      (name: 'Explorer', path: '/e', bytes: 0, removable: true),
      (name: 'Repertoires', path: '/r', bytes: 1, removable: false),
    ]);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text('Storage · 2.0 KB'), findsOneWidget);
    expect(find.byKey(const ValueKey('store-Master games')), findsOneWidget);
    expect(find.byKey(const ValueKey('store-Repertoires')), findsOneWidget);
    expect(find.byKey(const ValueKey('store-Explorer')), findsNothing);
  });

  testWidgets('deleting a leftover copy and deleting a database are each '
      'explained before they are done', (tester) async {
    final databases = listed(
      places: (support: '/support', derived: const [], stores: const []),
      measure: (_) async => const [
        (name: 'Master games', path: '/m', bytes: 2048, removable: true),
        (
          name: 'Leftover master_games.db.bak',
          path: '/l',
          bytes: 1024,
          removable: true,
        ),
      ],
    );
    await tester.pumpWidget(DatabasesPage(databases));
    await tester.runAsync(databases.measure);
    await tester.pump();
    await openStorage(tester, databases);
    expect(find.text('Storage · 3.0 KB'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete Leftover master_games.db.bak…'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'A copy left beside a database the app rebuilds. '
        'Deleting it frees 1.0 KB.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Delete Master games…'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Frees 2.0 KB. Download TWIC'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('while one store is being deleted no other can be', (
    tester,
  ) async {
    final databases = listed(
      places: (support: '/support', derived: const [], stores: const []),
      measure: (_) async => const [
        (name: 'Master games', path: '/m', bytes: 2048, removable: true),
        (name: 'Explorer', path: '/e', bytes: 1024, removable: true),
      ],
    );
    await tester.pumpWidget(DatabasesPage(databases));
    await tester.runAsync(databases.measure);
    await tester.pump();
    await openStorage(tester, databases);
    expect(find.text('Storage · 3.0 KB'), findsOneWidget);
    bool deletable(String name) =>
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('Delete $name…'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed !=
        null;
    expect(deletable('Master games'), isTrue);
    await tester.tap(find.byTooltip('Delete Explorer…'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pump();
    expect(databases.removing, '/e');
    expect(deletable('Master games'), isFalse);
    for (var i = 0; i < 100 && databases.removing != null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(deletable('Master games'), isTrue);
  });
}

/// A database that reads as empty, with an import that adds 4,000 bytes to
/// its file.
final class _GrowingCorpus extends ScriptedCorpus {
  _GrowingCorpus(this.master);
  final String master;

  @override
  Future<CorpusResult<CorpusSize>> size(String path) async =>
      const CorpusRead(emptyCorpus);
  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async => const CorpusRead((games: [], more: false));
  @override
  Future<CorpusResult<String>> game(String path, int id) async =>
      const CorpusFailure('no games');
  @override
  Future<CorpusResult<(int, int)>> importPgn(String source, String path) async {
    File(master).writeAsBytesSync(List.filled(4000, 1), mode: FileMode.append);
    return const CorpusRead((1, 0));
  }
}
