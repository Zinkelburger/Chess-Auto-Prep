import 'dart:async';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/features/books/books_panel.dart';
import 'package:chess_auto_prep/features/library/library_panel.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_files.dart';
import '../support/window_fixture.dart';

/// Opening books in the window: edited in the list column of Repertoires,
/// reached from its menu and from the pencil beside the book wherever it is
/// read, and Back to where the user came from.
void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  Finder inLibrary(Finder row) =>
      find.descendant(of: find.byType(LibraryPanel), matching: row);

  Future<void> toMode(WidgetTester tester, String label) async {
    await tester.tap(find.text(w.requests.mode.label).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).hitTestable());
    await tester.pumpAndSettle();
  }

  /// `Edit opening books` in the menu of the list.
  Future<void> editBooks(WidgetTester tester) async {
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit opening books'));
    await tester.pumpAndSettle();
  }

  testWidgets('the books take the list\'s place, a repertoire is ticked out, '
      'and the arrow brings the list back', (tester) async {
    await w.pumpShell(tester);
    await editBooks(tester);
    expect(w.requests.mode, Mode.repertoires);
    expect(find.byType(LibraryPanel), findsNothing);
    expect(find.byType(BooksPanel), findsOneWidget);
    expect(find.text('In use'), findsWidgets);
    expect(find.text('benko'), findsOneWidget);
    expect(find.text('KID'), findsOneWidget);
    expect(w.parts.books.includes(kidMain), isTrue);
    // The KID row's box takes the whole repertoire out.
    final kidRow = find.ancestor(
      of: find.text('KID'),
      matching: find.byType(InkWell),
    );
    await tester.tap(
      find.descendant(of: kidRow.first, matching: find.byType(Checkbox)),
    );
    await tester.pumpAndSettle();
    expect(w.parts.books.includes(kidMain), isFalse);
    expect(w.parts.books.includes(benkoMain), isTrue);
    await tester.tap(find.byTooltip('Back to repertoires'));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryPanel), findsOneWidget);
  });

  testWidgets(
    'removing a repertoire unticks an explicitly selected nested chapter',
    (tester) async {
      final nested = ref('KID/Classical', 'Main');
      final kid = RepertoireFolder(
        name: 'KID',
        path: '/repertoires/KID',
        modified: DateTime(2026),
        chapters: [nested],
      );
      w.chapterFiles.listing = Repertoires([
        folder('benko', ['Main']),
        kid,
      ]);
      await w.pumpShell(tester);
      final books = w.parts.books;
      books.setRepertoire(books.chosen!, kid, false);
      books.setChapter(books.chosen!, kid, nested, true);
      await editBooks(tester);
      expect(books.includes(nested), isTrue);
      final kidRow = find.ancestor(
        of: find.text('KID'),
        matching: find.byType(InkWell),
      );
      await tester.tap(
        find.descendant(of: kidRow.first, matching: find.byType(Checkbox)),
      );
      await tester.pumpAndSettle();
      expect(books.includes(nested), isFalse);
      expect(books.includes(benkoMain), isTrue);
      expect(
        tester
            .widget<Checkbox>(
              find.descendant(
                of: kidRow.first,
                matching: find.byType(Checkbox),
              ),
            )
            .value,
        isFalse,
      );
    },
  );

  testWidgets('the explorer\'s Book shows the book in use, and its pencil '
      'opens the books beside the chapter still up', (tester) async {
    await w.pumpShell(tester);
    await tester.tap(inLibrary(find.text('Main')).last); // KID
    await tester.pumpAndSettle();
    // Repertoires' book starts shut: its button shows the explorer under
    // the moves.
    expect(find.byType(ExplorerPane), findsNothing);
    await tester.tap(find.byTooltip('Show the opening book under the moves'));
    await tester.pumpAndSettle();
    expect(find.byType(ExplorerPane), findsOneWidget);
    // Under the moves the databases do not fit side by side: one box to
    // pick a database in.
    await tester.tap(
      find.descendant(
        of: find.byType(ExplorerPane),
        matching: find.byType(ChoiceField),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Book').last);
    await tester.pumpAndSettle();
    Finder inExplorer(Finder what) =>
        find.descendant(of: find.byType(ExplorerPane), matching: what);
    expect(inExplorer(find.text('Test book')), findsOneWidget);
    await tester.tap(inExplorer(find.byTooltip('Edit opening books')));
    await tester.pumpAndSettle();
    expect(find.byType(BooksPanel), findsOneWidget);
    expect(w.requests.mode, Mode.repertoires);
    expect(w.session.source, kidMain);
    expect(find.byType(ExplorerPane), findsOneWidget);
  });

  testWidgets('from another mode the books open in Repertoires, and Back '
      'comes back', (tester) async {
    await w.pumpShell(tester);
    await toMode(tester, 'My games');
    w.requests.editBooks();
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.repertoires);
    expect(find.byType(BooksPanel), findsOneWidget);
    expect(w.requests.backTo?.mode, Mode.myGames);
    unawaited(w.requests.back());
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.myGames);
    unawaited(w.requests.forward());
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.repertoires);
    expect(find.byType(BooksPanel), findsOneWidget);
  });

  testWidgets('Back returns to the file and position a jump left', (
    tester,
  ) async {
    await w.pumpShell(tester);
    await tester.tap(inLibrary(find.text('Main')).last); // KID
    await tester.pumpAndSettle();
    w.session.cursor.forward();
    await tester.pumpAndSettle();
    final at = w.session.cursor.value;
    await toMode(tester, 'My games');
    unawaited(w.requests.readInRepertoires(benkoMain, const []));
    await tester.pumpAndSettle();
    expect(w.session.source, benkoMain);
    unawaited(w.requests.back());
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.myGames);
    unawaited(w.requests.back());
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.repertoires);
    expect(w.session.source, kidMain);
    expect(w.session.cursor.value, at);
  });
}
