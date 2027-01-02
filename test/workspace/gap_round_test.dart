// Fill gaps: the strip under the moves of a chapter being written, and the
// round that takes the board from one unanswered reply to the next.

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show pathOfSans;
import 'package:chess_auto_prep/engines/move_policy.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/longest_fit.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/book/gap_round.dart';
import 'package:chess_auto_prep/workspace/book/gap_strip.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_tree.dart'
    show TreePlace;
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/book_moves_fixture.dart';
import '../support/replies_fixture.dart';
import '../support/scripted_files.dart';
import '../support/scripted_store.dart';
import '../support/session_fixture.dart';

const _open = '''
// Color: White

[Event "Open"]

1. e4 e5 2. Nf3 *
''';

/// After 1. e4 Black has four replies, and the model knows nothing else.
final class _FourReplies implements MovePolicy {
  const _FourReplies();

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) async =>
      fen.isAt(_afterE4.position)
      ? const ModelShares({
          'e7e5': 0.346,
          'c7c5': 0.3,
          'e7e6': 0.2,
          'a7a6': 0.15,
          // Too rare to need an answer unless the setting asks for it.
          'h7h6': 0.004,
        })
      : const ModelFailed('no opinion');
}

const _afterE4 = Fen(
  'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
);

void main() {
  late SessionFixture fixture;
  late SettingsStore settings;
  late ScriptedFiles files;
  late BookOver book;
  late RepliesFixture replies;
  late GapRound round;
  late List<TreePlace> opened;

  DocumentSession session() => fixture.session;

  List<String> line() => [
    for (final node in session().tree!.lineTo(session().cursor.value)) node.san,
  ];

  Future<bool> open(TreePlace place) async {
    opened.add(place);
    await session().open(place.ref);
    return true;
  }

  setUp(() async {
    fixture = await openSession(_open);
    files = ScriptedFiles();
    settings = SettingsStore(initial: const Settings(coverOnceIn: 10));
    book = BookOver(fixture.session, files: files, store: fixture.store);
    replies = RepliesFixture(
      fixture.session,
      policy: const _FourReplies(),
      settings: settings,
      book: book.moves,
    );
    round = GapRound(session: fixture.session, gaps: replies.gaps);
    opened = [];
    await pumpEventQueue();
  });

  tearDown(() {
    round.dispose();
    replies.dispose();
    book.dispose();
    settings.dispose();
    fixture.dispose();
  });

  test('plays each unanswered reply in turn, the likeliest first', () async {
    round.start(open);
    expect((round.number, round.count), (1, 3));
    expect(line(), ['e4', 'c5']);
    expect(round.stop!.reply!.share, closeTo(0.3, 1e-9));
    expect(round.answered, isFalse);
    session().playMove('g1f3');
    expect(round.answered, isTrue);
    await pumpEventQueue();
    round.next();
    expect(line(), ['e4', 'e6']);
    expect((round.number, round.answered), (2, false));
  });

  test('a reply skipped or left is taken out of the chapter again, one '
      'answered stays', () async {
    round.start(open);
    session().playMove('g1f3');
    round.next();
    round.next();
    expect(line(), ['e4', 'a6']);
    round.end();
    expect(round.stop, isNull);
    final after = session().tree!.children.single.children;
    expect([for (final node in after) node.san], ['e5', 'c5']);
  });

  test('a reply already in the chapter, or written about, stays', () async {
    session().cursor.forward();
    session().playMove('c7c5');
    await pumpEventQueue();
    round.start(open);
    expect(line(), ['e4', 'c5']);
    round.next();
    expect(line(), ['e4', 'e6']);
    session().setComment(session().cursor.value, 'Look this up.');
    round.end();
    final after = session().tree!.children.single.children;
    expect([for (final node in after) node.san], ['e5', 'c5', 'e6']);
  });

  test('ends after the last', () {
    round
      ..start(open)
      ..next()
      ..next();
    expect(round.last, isTrue);
    round.next();
    expect(round.stop, isNull);
    expect(round.canStart, isTrue);
  });

  test('goes into the chapters the gaps are in, and ends when another is '
      'opened by hand', () async {
    final ref = chapterRef('KID', 'Main/Sicilian');
    const text = '// Color: White\n// Root: 1. e4 c5\n\n';
    fixture.store.documents[ref] = Opened(text, scriptedRevision(text));
    files.listing = Repertoires([
      folder('KID', ['Main', 'Main/Sicilian']),
    ]);
    book.shelf.forget();
    await pumpEventQueue();
    round
      ..start(open)
      ..next();
    expect(round.number, 2);
    expect(opened, isEmpty);
    round.next();
    await pumpEventQueue();
    expect(opened.single.ref, ref);
    expect((round.number, round.count), (3, 3));
    expect(round.stop!.reply!.san, 'c5');
    session().playMove('g1f3');
    expect(round.answered, isTrue);
    await session().open(fixture.ref);
    expect(round.stop, isNull);
  });

  /// The round over [text] as the open chapter instead of [_open].
  Future<void> over(String text, {String? readOnly}) async {
    final ref = chapterRef('KID', 'Another');
    fixture.store.documents[ref] = Opened(
      text,
      scriptedRevision(text),
      readOnly: readOnly,
    );
    await session().open(ref);
    await pumpEventQueue();
  }

  test('a reply followed only by a pass is still to be answered', () async {
    await over(
      '// Color: White\n\n[Event "A"]\n\n1. e4 c5 (1... e5 2. Nf3) 2. -- *\n',
    );
    round.start(open);
    expect(round.stop!.reply!.san, 'c5');
    expect(line(), ['e4', 'c5']);
    expect(round.answered, isFalse);
    session().playMove('g1f3');
    expect(round.answered, isTrue);
  });

  test('at a position two lines come to, the board stays in its own', () async {
    await over(
      '// Color: White\n\n[Event "A"]\n\n1. e4 e5 2. Nf3 *\n\n'
      '[Event "B"]\n\n1. Nf3 Nf6 2. Ng1 Ng8 3. e4 *\n',
    );
    final other = pathOfSans(session().tree!, [
      'Nf3', 'Nf6', 'Ng1', 'Ng8', 'e4', //
    ]);
    session().cursor.goTo(other!);
    round.start(open);
    expect(line(), ['Nf3', 'Nf6', 'Ng1', 'Ng8', 'e4', 'c5']);
  });

  test(
    'skipping everything leaves the lines of the chapter as they were',
    () async {
      final before = session().chapter!.lines.length;
      round.start(open);
      while (round.stop != null) {
        round.next();
        await pumpEventQueue();
      }
      expect(session().chapter!.lines, hasLength(before));
      expect(fixture.onDisk, _open);
    },
  );

  test('skipping everything leaves an empty chapter as it was', () async {
    const text = '// Color: White\n// Root: 1. e4\n\n';
    await over(text);
    round.start(open);
    expect(round.count, 4);
    while (round.stop != null) {
      round.next();
    }
    await pumpEventQueue();
    expect(session().tree!.children, isEmpty);
    expect(session().chapter!.lines, isEmpty);
  });

  test('ends when the chapter is played from the other side', () {
    round.start(open);
    setSide(session(), Side.black);
    expect(round.stop, isNull);
  });

  test('the gaps of one side are not offered to the other while its own are '
      'looked for', () {
    expect(round.canStart, isTrue);
    setSide(session(), Side.black);
    expect(replies.gaps.walking, isTrue);
    expect(round.canStart, isFalse);
  });

  test('a reply it could not play costs the next chapter none of its own '
      'moves', () async {
    final ref = chapterRef('KID', 'Another/Sicilian');
    const text = '// Color: White\n\n[Event "A"]\n\n1. e4 c5 *\n';
    fixture.store.documents[ref] = Opened(text, scriptedRevision(text));
    files.listing = Repertoires([
      folder('KID', ['Another', 'Another/Sicilian']),
    ]);
    book.shelf.forget();
    await over(_open, readOnly: 'not ours to write');
    round.start(open);
    await pumpEventQueue();
    expect(session().source, ref);
    round.end();
    expect(pathOfSans(session().tree!, ['e4', 'c5']), isNotNull);
  });

  group('the strip', () {
    var made = 0;

    Future<void> pump(WidgetTester tester, {double width = 1200}) async {
      made = 0;
      // The test font is twice as wide as the app's.
      await tester.binding.setSurfaceSize(const Size(1200, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: GapStrip(
                  session: session(),
                  gaps: replies.gaps,
                  round: round,
                  atRest: true,
                  onOpen: open,
                  onMakeChapters: (_) =>
                      () => made++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('counts the gaps, and names the replies where they are', (
      tester,
    ) async {
      await pump(tester);
      expect(find.text('3 unanswered replies'), findsOneWidget);
      expect(find.text('Make chapters'), findsNothing);
      session().cursor.forward();
      await tester.pumpAndSettle();
      expect(find.text('Missing 1... c5, e6, a6'), findsOneWidget);
      await tester.tap(find.text('Make chapters'));
      expect(made, 1);
    });

    testWidgets('says how many there are where the names do not fit', (
      tester,
    ) async {
      session().cursor.forward();
      await pump(tester, width: 700);
      expect(find.text('3 unanswered here'), findsOneWidget);
    });

    testWidgets('puts the buttons under the words in a narrow card', (
      tester,
    ) async {
      session().cursor.forward();
      await pump(tester, width: 340);
      final words = tester.getBottomLeft(find.byType(LongestFit)).dy;
      expect(tester.getTopLeft(find.text('Fill gaps')).dy, greaterThan(words));
    });

    testWidgets('a reply hardly ever played is not said to be played never', (
      tester,
    ) async {
      await settings.update(const Settings(coverOnceIn: 1000));
      await pump(tester);
      round.start(open);
      while (!round.last) {
        round.next();
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('h6, played <1%'), findsOneWidget);
    });

    testWidgets('leads through the round', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Fill gaps'));
      await tester.pumpAndSettle();
      expect(
        find.text('1/3 · 1... c5, played 30% · Play your answer'),
        findsOneWidget,
      );
      expect(find.text('Skip'), findsOneWidget);
      session().playMove('g1f3');
      await tester.pumpAndSettle();
      expect(find.text('Skip'), findsNothing);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      expect(find.textContaining('3/3 · 1... a6'), findsOneWidget);
      expect(find.text('Skip'), findsNothing);
      session().playMove('d2d4');
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsNothing);
      await tester.tap(find.text('Finish'));
      await tester.pumpAndSettle();
      expect(find.text('1 unanswered reply'), findsOneWidget);
    });
  });
}
