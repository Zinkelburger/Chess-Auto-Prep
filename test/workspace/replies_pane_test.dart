import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/engines/move_policy.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/board/preview_target.dart';
import 'package:chess_auto_prep/workspace/book/book_mark.dart';
import 'package:chess_auto_prep/workspace/book/book_moves.dart';
import 'package:chess_auto_prep/workspace/book/replies_pane.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/book_moves_fixture.dart';
import '../support/replies_fixture.dart';
import '../support/scripted_files.dart';
import '../support/scripted_policy.dart';
import '../support/scripted_store.dart';
import '../support/session_fixture.dart';

const chapter = '''
// Color: White

[Event "Open"]
[Result "*"]

1. e4 e5 *
''';

final class OneOpinion implements MovePolicy {
  @override
  Future<ModelAnswer> policy(Fen fen, int elo) async => fen.whiteToMove
      ? const ModelShares({'e2e4': 0.7, 'd2d4': 0.3})
      : const ModelShares({'e7e5': 0.6, 'c7c5': 0.4});
}

/// After 1. e4 half e5, three in ten c5 and two in ten e6; after 1. e4 e5
/// 2. Nf3 three in four Nc6.
final class Answers implements MovePolicy {
  const Answers();

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) async => ModelShares(
    fen.whiteToMove
        ? const {'e2e4': 1}
        : fen.fullMove == 1
        ? const {'e7e5': 0.5, 'c7c5': 0.3, 'e7e6': 0.2}
        : fen.fullMove == 2
        ? const {'b8c6': 0.75, 'g8f6': 0.25}
        : const {},
  );
}

/// A model that answers only after 1. e4 and fails everywhere else.
final class FirstReplyOnly implements MovePolicy {
  @override
  Future<ModelAnswer> policy(Fen fen, int elo) async =>
      fen.position == 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq -'
      ? const ModelShares({'e7e5': 0.6, 'c7c5': 0.4})
      : const ModelFailed('no opinion');
}

/// White answers 1...e5 with 2. Nf3, where the model has nothing to say.
const longerChapter = '''
// Color: White

[Event "Open"]
[Result "*"]

1. e4 e5 2. Nf3 *
''';

/// The chapter after a fill: our move carries what the search thought.
const filledChapter = '''
// Color: White

[Event "Open"]
[Result "*"]

1. e4 {[%expectimax +0.42] [%score 56.0%]} e5 *
''';

/// White opens 1. e4, 1. d4 or 1. Nf3, and meets 1. e4 e5 with 2. Nf3.
final class WhiteOpens implements MovePolicy {
  const WhiteOpens();

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) async => fen == Fen.initial
      ? const ModelShares({'e2e4': 0.5, 'd2d4': 0.3, 'g1f3': 0.2})
      : fen.fullMove == 2 && fen.value.contains('/4P3/')
      ? const ModelShares({'g1f3': 1})
      : const ModelShares({});
}

void main() {
  late SessionFixture fixture;
  late SettingsStore settings;
  late BookMovesFixture noBook;

  setUp(() async {
    noBook = BookMovesFixture();
    fixture = await openSession(chapter);
    settings = SettingsStore(initial: const Settings(coverOnceIn: 5));
  });

  tearDown(() {
    settings.dispose();
    fixture.dispose();
    noBook.dispose();
  });

  /// The owner is made inside the test body: its walk is a chain of futures,
  /// and one started in `setUp` lives outside the test's fake clock and
  /// never runs while the test pumps.
  Future<RepliesFixture> show(
    WidgetTester tester, {
    MovePolicy? policy,
    BookMoves? answers,
    double width = 400,
    BookMovesFixture? book,
  }) async {
    final owners = RepliesFixture(
      fixture.session,
      policy: policy ?? OneOpinion(),
      settings: settings,
      book: answers ?? book?.moves,
    );
    addTearDown(owners.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: SizedBox(
            width: width,
            height: 400,
            child: RepliesPane(
              session: fixture.session,
              replies: owners.replies,
              gaps: owners.gaps,
              book: answers ?? (book ?? noBook).moves,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return owners;
  }

  testWidgets('shows their replies with shares, a tick for the one the '
      'chapter plays and the word gap for the one it does not', (tester) async {
    await tester.runAsync(loadAppFonts);
    fixture.session.cursor.forward();
    await show(tester);
    expect(find.text('Their reply'), findsOneWidget);
    // c5 is unanswered, and after 1. e4 e5 the chapter stops: two gaps.
    expect(find.text('0% covered · 2 gaps · Maia 2200'), findsOneWidget);
    expect(find.text('60%'), findsOneWidget);
    expect(find.text('40%'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.text('gap'), findsOneWidget);
  });

  /// A Black player's answers to 1... e5, and none to 1... c5 2. Nf3.
  const answered = '''
// Color: White

[Event "Open"]
[Result "*"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 *

[Event "Sicilian"]
[Result "*"]

1. e4 c5 *
''';

  testWidgets('beside each reply of theirs is how much of what they play from '
      'there is answered', (tester) async {
    fixture.dispose();
    fixture = await openSession(answered);
    settings.dispose();
    settings = SettingsStore(initial: const Settings(coverOnceIn: 20));
    fixture.session.cursor.forward();
    await show(tester, policy: const Answers());
    expect(find.text('Covered'), findsOneWidget);
    Finder at(String san) => find.ancestor(
      of: find.textContaining(san),
      matching: find.byType(PreviewTarget),
    );
    Finder says(String san, String words) =>
        find.descendant(of: at(san), matching: find.text(words));
    expect(says('e5', '75%'), findsOneWidget, reason: '2... Nf6 is a gap');
    expect(says('c5', '0%'), findsOneWidget);
    expect(says('e6', 'gap'), findsOneWidget);
    fixture.session.cursor.toStart();
    await tester.pumpAndSettle();
    expect(find.text('Covered'), findsNothing, reason: 'our move');
  });

  testWidgets('at our move a move another chapter plays has its tick, and '
      'says where it is from', (tester) async {
    fixture.dispose();
    fixture = await openSession(
      '// Color: White\n\n[Event "Queen"]\n\n1. d4 d5 *\n',
    );
    final book = BookMovesFixture({
      'Open games': '// Color: White\n\n[Event "King"]\n\n1. e4 {Mine.} *\n',
    });
    addTearDown(book.dispose);
    // Chapters are parsed off the UI isolate, outside the test's clock.
    await tester.runAsync(() async {
      book.moves.watch();
      while (book.moves.chapters(Side.white).isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await show(tester, policy: const Answers(), book: book);
    expect(find.textContaining('e4'), findsOneWidget);
    expect(
      tester.widget<BookMark>(find.byType(BookMark)).tip,
      'In Mine · Open games: Mine.',
    );
  });

  testWidgets('the line over the replies is about the position on the board, '
      'by every chapter of the book', (tester) async {
    await tester.runAsync(loadAppFonts);
    fixture.dispose();
    const open = '// Color: Black\n\n[Event "King"]\n\n1. e4 e5 2. Nf3 Nc6 *\n';
    const queens = '// Color: Black\n\n[Event "Queen"]\n\n1. d4 d5 *\n';
    fixture = await openSession(open);
    fixture.store.documents[chapterRef('KID', 'Queens')] = Opened(
      queens,
      scriptedRevision(queens),
    );
    final over = BookOver(
      fixture.session,
      files: ScriptedFiles(
        listing: Repertoires([
          folder('KID', ['Main', 'Queens']),
        ]),
      ),
      store: fixture.store,
    );
    addTearDown(over.dispose);
    await show(tester, policy: const WhiteOpens(), answers: over.moves);
    expect(find.text('80% covered · 1 gap · Maia 2200'), findsOneWidget);
    expect(find.text('Queens'), findsOneWidget, reason: '1. d4');
    expect(find.text('gap'), findsOneWidget, reason: '1. Nf3 only');
    expect(find.byType(BookMark), findsOneWidget, reason: '1. e4');
    fixture.session.flip();
    await tester.pumpAndSettle();
    expect(find.byType(BookMark), findsOneWidget);
    expect(find.text('80% covered · 1 gap · Maia 2200'), findsOneWidget);
    fixture.session.cursor.goTo(NodePath.of([0, 0]));
    await tester.pumpAndSettle();
    expect(find.text('100% covered · 0 gaps · Maia 2200'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Next gap'),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('the status line keeps its whole facts as the pane narrows', (
    tester,
  ) async {
    await tester.runAsync(loadAppFonts);
    fixture.session.cursor.forward();
    await show(tester);
    expect(find.text('0% covered · 2 gaps · Maia 2200'), findsOneWidget);
    await show(tester, width: 300);
    expect(find.text('0% covered · 2 gaps'), findsOneWidget);
    await show(tester, width: 240);
    expect(find.text('0% · 2 gaps'), findsOneWidget);
    await show(tester, width: 220);
    expect(find.text('0% covered'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a walk that failed is said, not the walk before it', (
    tester,
  ) async {
    final files = ScriptedFiles();
    final store = ScriptedDocumentStore();
    fixture.session.cursor.forward();
    final over = BookOver(fixture.session, files: files, store: store);
    addTearDown(over.dispose);
    final owners = await show(tester, answers: over.moves);
    expect(find.textContaining('0% covered · 2 gaps'), findsOneWidget);
    final other = chapterRef('KID', 'Other');
    store
      ..documents[other] = Opened(chapter, scriptedRevision(chapter))
      ..throwOnOpen = StateError('disk gone');
    files.listing = Repertoires([
      folder('KID', ['Main', 'Other']),
    ]);
    over.shelf.forget();
    owners.gaps.refreshAnswers();
    await tester.pumpAndSettle();
    expect(find.textContaining('covered'), findsNothing);
    expect(find.text('Could not find gaps · Maia 2200'), findsOneWidget);
  });

  testWidgets('a model that answered nothing finds no gaps and claims no '
      'coverage', (tester) async {
    await show(tester, policy: const NoOpinion());
    expect(find.text('Maia 2200'), findsOneWidget);
    expect(find.textContaining('covered'), findsNothing);
  });

  testWidgets('where the model answered only some positions the gaps are '
      'counted and the coverage left out', (tester) async {
    fixture.dispose();
    fixture = await openSession(longerChapter);
    fixture.session.cursor.forward();
    await show(tester, policy: FirstReplyOnly());
    expect(find.text('1 gap · Maia 2200'), findsOneWidget);
    expect(find.text('Covered'), findsNothing);
  });

  testWidgets('resting on a row draws its move on the board, until the table '
      'changes under the pointer', (tester) async {
    await show(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('70%')));
    final pointed = fixture.session.cursor.pointed;
    expect(pointed.value, (from: Fen.initial, uci: 'e2e4'));
    fixture.session.cursor.forward();
    await tester.pump();
    expect(pointed.value, isNull);
  });

  testWidgets('clicking a reply plays it into the chapter', (tester) async {
    fixture.session.cursor.forward();
    await show(tester);
    await tester.tap(find.text('40%'));
    await tester.pumpAndSettle();
    expect(fixture.session.cursor.currentMove?.san, 'c5');
    expect(fixture.onDisk, contains('1. e4 c5'));
  });

  testWidgets('at our move the rows are candidates', (tester) async {
    await show(tester);
    expect(find.text('Our move'), findsOneWidget);
    expect(find.text('gap'), findsNothing);
  });

  testWidgets('at our move each candidate shows what a fill said it is '
      'worth, read off the document, or that no run reached it', (
    tester,
  ) async {
    fixture.dispose();
    fixture = await openSession(filledChapter);
    await show(tester);
    expect(find.text('scores 56.0%'), findsOneWidget);
    expect(find.text('not searched'), findsOneWidget);
    fixture.session.cursor.forward();
    await tester.pumpAndSettle();
    expect(find.text('not searched'), findsNothing, reason: 'their move');
  });
}
