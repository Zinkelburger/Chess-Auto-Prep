// Version history: pick a kept version, read it, and hand it back to be
// restored as a new repertoire.

import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/features/library/backup_history_dialog.dart';
import 'package:chess_auto_prep/storage/backup_history.dart';
import 'package:chess_auto_prep/storage/backups.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/list_row.dart';
import 'package:chess_auto_prep/ui/relative_time.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../storage/store_fixture.dart';

void main() {
  late StoreFixture disk;

  /// Shows the dialog over [ref]'s history; [answer] gets what it returns.
  Future<void> show(
    WidgetTester tester,
    ChapterRef ref,
    void Function(String?) answer,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final history = BackupHistory(disk.store.recovery);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                answer(await showBackupHistory(context, history, ref)),
            child: const Text('History'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('History'));
    // The list is read, then the newest version's own text.
    await settle(tester);
    await settle(tester);
  }

  testWidgets('a picked version is previewed and handed back to restore', (
    tester,
  ) async {
    late ChapterRef ref;
    late BackupVersion kept;
    final old = oneGame('1. e4');
    await tester.runAsync(() async {
      disk = await StoreFixture.create();
      final document = disk.ref('repertoires/Main/Main.pgn');
      ref = ChapterRef.at(document.path);
      final revision = await disk.put(document, old);
      await disk.edit(document, oneGame('1. d4'), revision);
      kept = (await BackupHistory(disk.store.recovery).versions(ref)).single;
    });
    addTearDown(() => tester.runAsync(disk.dispose));
    String? restored;
    var answered = false;
    await show(tester, ref, (text) {
      answered = true;
      restored = text;
    });

    final restore = find.widgetWithText(
      FilledButton,
      'Restore as new repertoire',
    );
    // The newest is shown at once, named by when it was kept.
    final when = momentOf(kept.time);
    expect(find.text(old), findsOneWidget);
    expect(
      tester.widget<ListRow>(find.widgetWithText(ListRow, when)).selected,
      isTrue,
      reason: 'the version previewed is the one marked',
    );

    await tester.tap(restore);
    await settle(tester);
    expect(answered, isTrue);
    expect(restored, old);
  });

  testWidgets('a version thinned out while the list was open is said to be '
      'gone, and the list shows what is there', (tester) async {
    late ChapterRef ref;
    late List<BackupVersion> kept;
    await tester.runAsync(() async {
      disk = await StoreFixture.create();
      final document = disk.ref('repertoires/Main/Main.pgn');
      ref = ChapterRef.at(document.path);
      var revision = await disk.put(document, oneGame('1. e4'));
      for (final move in ['d4', 'c4']) {
        final saved = await disk.edit(document, oneGame('1. $move'), revision);
        revision = (saved as Saved).receipt.committed;
      }
      kept = await BackupHistory(disk.store.recovery).versions(ref);
    });
    addTearDown(() => tester.runAsync(disk.dispose));
    await show(tester, ref, (_) {});
    expect(find.byType(ListRow), findsNWidgets(2));
    await tester.runAsync(() async {
      final folder = disk.backupFolder(DocumentRef(ref.path));
      await File(p.join(folder.path, kept.first.file)).delete();
      final index = File(p.join(folder.path, 'index.json'));
      await index.writeAsString(
        jsonEncode({
          'versions': [kept.last.toJson()],
        }),
      );
    });

    // The first is shown already: read again once another has been.
    await tester.tap(find.byType(ListRow).last);
    await settle(tester);
    await tester.tap(find.byType(ListRow).first);
    // The version is asked for, then the list again.
    await settle(tester);
    await settle(tester);
    expect(find.text('That version has since thinned out.'), findsOneWidget);
    expect(find.byType(ListRow), findsOneWidget);
    expect(find.text('Select a version to preview its PGN.'), findsOneWidget);

    await tester.tap(find.byType(ListRow));
    await settle(tester);
    expect(find.text(oneGame('1. e4')), findsOneWidget);
    expect(find.text('That version has since thinned out.'), findsNothing);
  });

  testWidgets('a file with no kept version says so, with nothing to restore', (
    tester,
  ) async {
    late ChapterRef ref;
    await tester.runAsync(() async {
      disk = await StoreFixture.create();
      final document = disk.ref('repertoires/Main/Main.pgn');
      ref = ChapterRef.at(document.path);
      await disk.put(document, oneGame('1. e4'));
    });
    addTearDown(() => tester.runAsync(disk.dispose));
    await show(tester, ref, (_) {});

    expect(find.text('No earlier versions.'), findsOneWidget);
    expect(find.text('Restore as new repertoire'), findsNothing);
    expect(
      find.text(
        'Every version from the last 2 hours is kept. Older ones thin out '
        'with age, down to one a week.',
      ),
      findsOneWidget,
    );
  });
}

/// Lets the dialog's disk reads finish and the frames they cause land. The
/// dialog's progress bar never settles while a read is out, so this pumps
/// for a while rather than until nothing is scheduled.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}
