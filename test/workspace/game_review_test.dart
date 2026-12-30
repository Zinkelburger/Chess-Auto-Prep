import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edit.dart';
import 'package:chess_auto_prep/chess/pgn/comment_edits.dart';
import 'package:chess_auto_prep/chess/pgn/game_review.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/move_text.dart';
import 'package:chess_auto_prep/chess/pgn/rewrite_gate.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart';
import 'package:chess_auto_prep/engines/engine_line.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/review/game_review.dart';
import 'package:chess_auto_prep/workspace/review/game_review_pane.dart';
import 'package:dartchess/dartchess.dart' show Move;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/scripted_engine.dart';
import '../support/scripted_store.dart';
import '../support/session_fixture.dart';

/// [chapter] with [uci] played after the node at [at] of its one game.
Chapter _played(Chapter chapter, NodePath at, String uci) {
  final line = chapter.lines.single;
  final tree = line.tree!;
  final node = moveNode(tree.fenAt(at), Move.parse(uci)!)!;
  final written = rewritten(line, withChildAdded(tree, at, node));
  return withLines(chapter, [(written as LineRewritten).line]);
}

void main() {
  late SessionFixture fixture;
  late EngineAnalysis analysis;
  late EngineJobs jobs;
  late ScriptedEngine engine;
  late GameReview review;
  const pgn =
      '[Event "Review"]\n[Result "*"]\n\n1. e4 {My note [%clk 0:05:00]} e5 (1... c5 {Keep me}) *';
  setUp(() async {
    fixture = await openSession(pgn);
    fixture.session.holdsEdits = true;
    engine = ScriptedEngine();
    analysis = EngineAnalysis(
      fixture.session,
      () async => const StartFailed('off'),
    );
    jobs = EngineJobs(analysis);
    review = GameReview(
      session: fixture.session,
      jobs: jobs,
      launch: () async => Started(engine),
    );
  });
  tearDown(() {
    review.dispose();
    jobs.dispose();
    analysis.dispose();
    fixture.dispose();
  });

  test(
    'review adds evals, glyphs and PV without losing prose or variations; one undo',
    () async {
      final running = review.start();
      await pumpEventQueue();
      engine.current.emit(
        line(depth: 14, score: const Centipawns(30), pv: ['d2d4', 'd7d5']),
      );
      engine.current.end();
      await pumpEventQueue();
      engine.current.emit(
        line(depth: 14, score: const Centipawns(220), pv: ['c7c5', 'g1f3']),
      );
      engine.current.end();
      await pumpEventQueue();
      engine.current.emit(
        line(depth: 14, score: const Centipawns(20), pv: ['g1f3']),
      );
      engine.current.end();
      await running;
      expect(review.problem, isNull);
      expect(review.values.map((v) => v?.cp), [30, -220, 20]);
      final tree = fixture.session.tree!;
      expect(tree.children.first.nags, contains(4));
      expect(tree.children.first.comment, contains('My note'));
      expect(tree.children.first.comment, contains('[%clk 0:05:00]'));
      expect(tree.children[1].san, 'd4');
      expect(tree.children.first.children[1].comment, contains('Keep me'));
      expect(fixture.session.hasHeldEdits, isTrue);
      expect(fixture.onDisk, pgn);
      expect(engine.quitCalled, isTrue);
      await fixture.session.undo();
      expect(fixture.session.tree!.children.length, 1);
      expect(fixture.session.tree!.rootComment, isNull);
    },
  );

  test(
    'an edit during analysis cancels; late values cannot overwrite it',
    () async {
      final running = review.start();
      await pumpEventQueue();
      fixture.session.setComment(const NodePath.root(), 'New note');
      expect(engine.current.stopped, isTrue);
      engine.current.emit(line(depth: 14));
      engine.current.end();
      await running;
      expect(fixture.session.tree!.rootComment, 'New note');
      expect(
        fixture.session.tree!.children.first.comment,
        isNot(contains('[%eval')),
      );
      expect(engine.quitCalled, isTrue);
    },
  );

  test('stop and incomplete engine output leave source untouched', () async {
    final running = review.start();
    await pumpEventQueue();
    engine.current.emit(line(depth: 4));
    engine.current.end();
    await running;
    expect(review.problem, contains('could not finish'));
    expect(fixture.session.hasHeldEdits, isFalse);
    expect(fixture.onDisk, pgn);
  });

  test('reanalysis replaces only the glyphs generated by review', () {
    final marked =
        annotateGame(fixture.session.chapter!, const [
              ReviewValue(0, '0.00', []),
              ReviewValue(-250, '-2.50', []),
              ReviewValue(-250, '-2.50', []),
            ])
            as ChapterEdited;
    expect(marked.chapter.tree.children.first.nags, contains(4));
    final cleared =
        annotateGame(marked.chapter, const [
              ReviewValue(0, '0.00', []),
              ReviewValue(0, '0.00', []),
              ReviewValue(0, '0.00', []),
            ])
            as ChapterEdited;
    expect(cleared.chapter.tree.children.first.nags, isEmpty);
    expect(cleared.chapter.tree.children.first.comment, contains('My note'));
  });

  test("the engine's own move is never marked, however the evals moved", () {
    final tree = fixture.session.tree!;
    final e4 = tree.children.first;
    // A search of the next position can disagree with the search before
    // it; the move the engine chose is still not a mistake.
    const before = ReviewValue(1017, '+10.17', ['e2e4']);
    const after = ReviewValue(549, '+5.49', []);
    expect(moveReviewMark(tree.rootFen, e4, before, after), isNull);
    const elsewhere = ReviewValue(1017, '+10.17', ['d2d4']);
    expect(
      moveReviewMark(tree.rootFen, e4, elsewhere, after),
      ReviewMark.inaccuracy,
      reason: 'still winning: Lichess calls it an inaccuracy',
    );
  });

  test('moves are judged as Lichess judges them', () {
    ReviewMark? white(int before, int after) => judgeMove(
      ReviewValue(before, '${before / 100}', const []),
      ReviewValue(after, '${after / 100}', const []),
      whiteMoved: true,
    )?.mark;
    // From an equal game: winning chances given away, 0.1 / 0.2 / 0.3.
    expect(white(0, -40), isNull);
    expect(white(0, -100), ReviewMark.inaccuracy);
    expect(white(0, -150), ReviewMark.mistake);
    expect(white(0, -200), ReviewMark.blunder);
    // A won game stays won: the same centipawns cost far less.
    expect(white(900, 700), isNull);
    expect(white(700, 400), ReviewMark.mistake);
    // Past ±10 pawns every score counts as ten, as Lichess holds them.
    expect(white(2000, 750), isNull);
    expect(white(3000, 450), ReviewMark.mistake);
    // Black's moves are judged from Black's side.
    expect(
      judgeMove(
        const ReviewValue(0, '0.00', []),
        const ReviewValue(200, '+2.00', []),
        whiteMoved: false,
      )?.mark,
      ReviewMark.blunder,
    );
  });

  test('a mate appearing or slipping away is judged by what was left', () {
    ({ReviewMark mark, String words})? black(int before, String after) =>
        judgeMove(
          ReviewValue(before, '${before / 100}', const []),
          ReviewValue(10000, after, const []),
          whiteMoved: false,
        );
    // Black allows mate from +5.49: a blunder, in Lichess's words.
    expect(black(549, '#2'), (
      mark: ReviewMark.blunder,
      words: 'Checkmate is now unavoidable',
    ));
    expect(black(800, '#2')!.mark, ReviewMark.mistake);
    expect(black(1200, '#2')!.mark, ReviewMark.inaccuracy);
    final lost = judgeMove(
      const ReviewValue(10000, '#3', []),
      const ReviewValue(300, '+3.00', []),
      whiteMoved: true,
    );
    expect(lost, (
      mark: ReviewMark.blunder,
      words: 'Lost forced checkmate sequence',
    ));
    ReviewMark? left(int cp) => judgeMove(
      const ReviewValue(10000, '#3', []),
      ReviewValue(cp, '${cp / 100}', const []),
      whiteMoved: true,
    )!.mark;
    expect(left(1000), ReviewMark.inaccuracy);
    expect(left(999), ReviewMark.mistake);
    expect(left(701), ReviewMark.mistake);
    expect(left(700), ReviewMark.blunder);
    expect(
      judgeMove(
        const ReviewValue(10000, '#3', []),
        const ReviewValue(10000, '#4', []),
        whiteMoved: true,
      ),
      isNull,
      reason: 'a slower mate is not marked',
    );
  });

  test('marks read back from the file are the ones the review wrote', () {
    final marked =
        annotateGame(fixture.session.chapter!, const [
              ReviewValue(0, '0.00', ['d2d4']),
              ReviewValue(-250, '-2.50', []),
              ReviewValue(-250, '-2.50', []),
            ])
            as ChapterEdited;
    final tree = marked.chapter.tree;
    expect(writtenReviewMark(tree.children.first), ReviewMark.blunder);
    expect(writtenReviewMark(tree.children.first.children.first), isNull);
  });

  test('stored eval supports depth and signed mate', () {
    expect(storedReviewValue('text [%eval -0.34,18]')?.cp, -34);
    expect(storedReviewValue('[%eval 1.5]')?.cp, 150);
    expect(storedReviewValue('[%eval #-3]')?.cp, -10000);
    expect(storedReviewValue('no score'), isNull);
  });

  test('removing the review gives back the game as the file had it', () {
    final before = writeMoveText(fixture.session.tree!, terminator: '*');
    final marked =
        annotateGame(fixture.session.chapter!, const [
              ReviewValue(30, '0.30', ['d2d4', 'd7d5']),
              ReviewValue(-220, '-2.20', ['c7c5', 'g1f3']),
              ReviewValue(20, '0.20', ['g1f3']),
            ])
            as ChapterEdited;
    final tree = marked.chapter.tree;
    expect(hasReview(tree), isTrue);
    expect(tree.children.first.comment, startsWith('Blunder. d4 was best.'));
    expect(tree.children, hasLength(2));
    final removed = removeReview(marked.chapter) as ChapterEdited;
    expect(hasReview(removed.chapter.tree), isFalse);
    expect(writeMoveText(removed.chapter.tree, terminator: '*'), before);
    expect(removeReview(removed.chapter), isA<ChapterUnchanged>());
  });

  // The review adds 1. d4 d5 as the alternative to 1. e4, at path [1].
  const reviewed = [
    ReviewValue(30, '0.30', ['d2d4', 'd7d5']),
    ReviewValue(-220, '-2.20', ['c7c5', 'g1f3']),
    ReviewValue(20, '0.20', ['g1f3']),
  ];

  test('a move the user adds inside a review line survives removal', () {
    final marked =
        annotateGame(fixture.session.chapter!, reviewed) as ChapterEdited;
    expect(marked.chapter.tree.children[1].san, 'd4');
    final extended = _played(marked.chapter, NodePath.of([1, 0]), 'c2c4');
    final removed = removeReview(extended) as ChapterEdited;
    final tree = removed.chapter.tree;
    expect(hasReview(tree), isFalse);
    expect(tree.nodeAt(NodePath.of([1]))?.san, 'd4');
    expect(tree.nodeAt(NodePath.of([1]))?.comment, isNull);
    expect(tree.nodeAt(NodePath.of([1, 0]))?.san, 'd5');
    expect(tree.nodeAt(NodePath.of([1, 0, 0]))?.san, 'c4');
  });

  test("removing a review keeps the player's replacement reply", () async {
    final session = fixture.session;
    await session.open(fixture.ref, game: 0);
    expect(session.apply((chapter) => annotateGame(chapter, reviewed)), isNull);
    final d4 = NodePath.of([1]);
    final reply = d4.mainChild;
    expect(session.tree!.nodeAt(reply)?.san, 'd5');
    expect(deleteFrom(session, reply), isNull);
    session.cursor.goTo(d4);
    session.playMove('g8f6');
    expect(session.tree!.nodeAt(reply)?.san, 'Nf6');

    review.setAnnotate(false);
    final tree = session.tree!;
    expect(tree.lineTo(reply).map((node) => node.san), ['d4', 'Nf6']);
    expect(hasReview(tree), isFalse);
  });

  test("a note on the review line's first move survives removal", () {
    final marked =
        annotateGame(fixture.session.chapter!, reviewed) as ChapterEdited;
    final noted =
        setComment(marked.chapter, at: NodePath.of([1]), text: 'plan: Rad1')
            as CommentWritten;
    final removed = removeReview(noted.chapter) as ChapterEdited;
    final head = removed.chapter.tree.nodeAt(NodePath.of([1]));
    expect(head?.san, 'd4');
    expect(head?.comment, 'plan: Rad1');
    expect(hasReview(removed.chapter.tree), isFalse);
  });

  test("re-reviewing keeps the user's additions once", () {
    final marked =
        annotateGame(fixture.session.chapter!, reviewed) as ChapterEdited;
    final extended = _played(marked.chapter, NodePath.of([1, 0]), 'c2c4');
    final again = annotateGame(extended, reviewed) as ChapterEdited;
    final tree = again.chapter.tree;
    expect(tree.children.where((n) => n.san == 'd4'), hasLength(1));
    expect(tree.nodeAt(NodePath.of([1, 0]))?.children.single.san, 'c4');
    expect(
      tree.nodeAt(NodePath.of([1]))?.children,
      hasLength(1),
      reason: 'the line the review finds again is followed, not added twice',
    );
  });

  test('a note on a later move of a review line keeps the line', () {
    final marked =
        annotateGame(fixture.session.chapter!, reviewed) as ChapterEdited;
    final noted =
        setComment(marked.chapter, at: NodePath.of([1, 0]), text: 'keep this')
            as CommentWritten;
    final removed = removeReview(noted.chapter) as ChapterEdited;
    final d5 = removed.chapter.tree.nodeAt(NodePath.of([1, 0]));
    expect(d5?.san, 'd5');
    expect(d5?.comment, 'keep this');
  });

  test('the alternative a review writes is at most eight moves long', () {
    final marked =
        annotateGame(fixture.session.chapter!, const [
              ReviewValue(30, '0.30', [
                'd2d4', 'd7d5', 'c2c4', 'e7e6', 'b1c3', //
                'g8f6', 'c1g5', 'f8e7', 'e2e3', 'e8g8',
              ]),
              ReviewValue(-220, '-2.20', []),
              ReviewValue(20, '0.20', []),
            ])
            as ChapterEdited;
    var plies = 0;
    for (MoveNode? n = marked.chapter.tree.children[1]; n != null;) {
      plies++;
      n = n.children.firstOrNull;
    }
    expect(plies, 8);
  });

  test('an alternative the game already plays is followed and only its new '
      'moves added', () {
    final chapter = parseChapter(
      name: 'Side line',
      text: '[Event "G"]\n[Result "*"]\n\n1. e4 (1. d4 d5) e5 *\n',
    );
    final marked =
        annotateGame(chapter, const [
              ReviewValue(30, '0.30', ['d2d4', 'd7d5', 'c2c4']),
              ReviewValue(-220, '-2.20', []),
              ReviewValue(-220, '-2.20', []),
            ])
            as ChapterEdited;
    // The game's own tree, as the file is written: the merged view would
    // fold a duplicated branch away.
    final tree = marked.chapter.lines.single.tree!;
    expect(tree.nodeAt(NodePath.of([1]))!.children, hasLength(1));
    expect(tree.nodeAt(NodePath.of([1, 0, 0]))?.san, 'c4');
    final removed = removeReview(marked.chapter) as ChapterEdited;
    expect(removed.chapter.tree.nodeAt(NodePath.of([1, 0]))?.children, isEmpty);
  });

  test('a move with only a position glyph still gets the review\'s mark', () {
    final chapter = parseChapter(
      name: 'Glyph',
      text: '[Event "G"]\n[Result "*"]\n\n1. e4 \$14 e5 *\n',
    );
    final marked =
        annotateGame(chapter, const [
              ReviewValue(0, '0.00', []),
              ReviewValue(-250, '-2.50', []),
              ReviewValue(-250, '-2.50', []),
            ])
            as ChapterEdited;
    expect(marked.chapter.tree.children.first.nags, containsAll([14, 4]));
  });

  test('an evaluation the file had is kept and survives removal', () async {
    final withEval = await openSession(
      '[Event "E"]\n[Result "*"]\n\n1. e4 {[%eval 0.25]} *',
    );
    addTearDown(withEval.dispose);
    final marked =
        annotateGame(withEval.session.chapter!, const [
              ReviewValue(20, '0.20', []),
              ReviewValue(31, '0.31', []),
            ])
            as ChapterEdited;
    expect(marked.chapter.tree.children.first.comment, '[%eval 0.25]');
    final removed = removeReview(marked.chapter) as ChapterEdited;
    expect(removed.chapter.tree.children.first.comment, '[%eval 0.25]');
  });

  test('the switch takes the review out and puts it back', () async {
    final running = review.start();
    for (final cp in [30, 220, 20]) {
      await pumpEventQueue();
      engine.current.emit(line(depth: 14, score: Centipawns(cp)));
      engine.current.end();
    }
    await running;
    expect(review.annotated, isTrue);
    review.setAnnotate(false);
    expect(review.annotated, isFalse);
    expect(review.values.map((v) => v?.cp), [30, -220, 20]);
    expect(review.canAnnotate, isTrue);
    review.setAnnotate(true);
    expect(review.annotated, isTrue);
    expect(fixture.session.tree!.children.first.nags, contains(4));
  });

  test(
    'Analyze again writes fresh evaluations when Annotate PGN is checked',
    () async {
      fixture.session.holdsEdits = false;
      review.setAnnotate(false);
      expect(review.annotate, isFalse);

      const saved =
          '[Event "Reviewed"]\n[Result "*"]\n\n'
          '{[%eval +0.10] [%cap_review_eval]} '
          '1. d4 {[%eval +0.15] [%cap_review_eval]} *';
      final ref = chapterRef('KID', 'Reviewed');
      fixture.store.documents[ref] = Opened(saved, scriptedRevision(saved));
      await fixture.session.open(ref);
      expect(review.annotate, isTrue);

      final running = review.start();
      for (final move in ['d2d4', 'd7d5']) {
        await pumpEventQueue();
        engine.current.emit(
          line(depth: 14, score: const Centipawns(35), pv: [move]),
        );
        engine.current.end();
      }
      await running;
      expect(review.problem, isNull);
      await fixture.saver.flush();
      final pgn = (fixture.store.documents[ref] as Opened).text;
      expect(pgn, contains('[%eval -0.35]'));
    },
  );

  test(
    'turning the switch on for a game that has the review keeps it',
    () async {
      final running = review.start();
      for (final cp in [30, 220, 20]) {
        await pumpEventQueue();
        engine.current.emit(line(depth: 14, score: Centipawns(cp)));
        engine.current.end();
      }
      await running;
      expect(review.annotated, isTrue);
      review.setAnnotate(true);
      expect(review.annotated, isTrue);
      expect(review.problem, isNull);
    },
  );

  testWidgets(
    'Analyze again saves the new review when Annotate PGN is checked',
    (tester) async {
      final marked =
          annotateGame(fixture.session.chapter!, reviewed) as ChapterEdited;
      fixture.externalEdit(
        '[Event "First"]\n[Result "*"]\n\n1. d4 *\n\n'
        '${writeChapter(marked.chapter)}',
      );
      final session = fixture.session;
      session.holdsEdits = false;
      await session.open(fixture.ref, game: 0);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: GameReviewPane(review: review)),
        ),
      );
      final checkbox = find.byType(Checkbox);
      await tester.tap(find.text('Annotate PGN'));
      await tester.pump();
      expect(tester.widget<Checkbox>(checkbox).value, isFalse);

      session.showGame(1);
      await tester.pump();
      expect(tester.widget<Checkbox>(checkbox).value, isTrue);
      await tester.tap(find.text('Analyze again'));
      for (final (cp, move) in [(45, 'g1f3'), (250, 'c7c5'), (-250, 'g1f3')]) {
        await tester.pump();
        engine.current.emit(line(depth: 14, score: Centipawns(cp), pv: [move]));
        engine.current.end();
      }
      await tester.pump();
      expect(review.running, isFalse);
      expect(review.problem, isNull);
      await fixture.saver.flush();

      final saved = parseChapter(name: 'Games', text: fixture.onDisk);
      final tree = saved.lines[1].tree!;
      expect(storedReviewValue(tree.rootComment)?.cp, 45);
      expect(writtenReviewMark(tree.children.first), ReviewMark.blunder);
      expect(tree.children.map((move) => move.san), ['e4', 'Nf3']);
    },
  );

  testWidgets('in a narrow pane or large text the tick goes under the button', (
    tester,
  ) async {
    await loadAppFonts();
    for (final (width, scale) in [(270.0, 1.0), (320.0, 1.5), (320.0, 2.0)]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: GameReviewPane(review: review),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: '$width at $scale');
      expect(
        tester.getTopLeft(find.text('Annotate PGN')).dy,
        greaterThan(tester.getBottomLeft(find.text('Analyze game')).dy),
      );
    }
  });

  test(
    'a review counts from none done, and its owners hear the board move',
    () async {
      final done = <int>[];
      review.addListener(() => done.add(review.completed));
      final running = review.start();
      await pumpEventQueue();
      expect(done.first, 0);
      review.stop();
      engine.current.end();
      await running;
      final heard = done.length;
      fixture.session.cursor.forward();
      expect(done.length, greaterThan(heard));
    },
  );

  test('Stop ends a review, and nothing is written', () async {
    final running = review.start();
    await pumpEventQueue();
    review.stop();
    expect(engine.current.stopped, isTrue);
    engine.current.emit(line(depth: 14, score: const Centipawns(30)));
    engine.current.end();
    await running;
    expect(review.running, isFalse);
    expect(review.annotated, isFalse);
    expect(fixture.session.hasHeldEdits, isFalse);
  });

  test('a saved review is not put back onto a changed main line', () async {
    final running = review.start();
    for (final cp in [30, 220, 20]) {
      await pumpEventQueue();
      engine.current.emit(line(depth: 14, score: Centipawns(cp)));
      engine.current.end();
    }
    await running;
    review.setAnnotate(false);
    // 1... e5 goes; 1... c5 becomes the main line, as long as before.
    expect(deleteFrom(fixture.session, NodePath.of([0, 0])), isNull);
    expect(fixture.session.tree!.nodeAt(NodePath.of([0, 0]))?.san, 'c5');
    expect(review.positions, 3);
    expect(review.values, everyElement(isNull));
    review.setAnnotate(true);
    final tree = fixture.session.tree!;
    expect(hasReview(tree), isFalse);
    final last = tree.nodeAt(NodePath.of([0, 0]))!;
    expect(last.comment ?? '', isNot(contains('[%eval')));
    expect(last.nags.where((n) => n == 2 || n == 4 || n == 6), isEmpty);
  });

  test('opening another file ends the review of every game, even if the '
      'file comes back before the position is finished', () async {
    const placement = '7k/8/8/8/8/8/R7/6K1 w - -';
    const twins =
        '[Event "A"]\n[SetUp "1"]\n[FEN "$placement 0 1"]\n\n1. Ra3 *\n\n'
        '[Event "B"]\n[SetUp "1"]\n[FEN "$placement 0 1"]\n\n1. Ra3 *\n';
    final ref = chapterRef('Study', 'Endings');
    fixture.store.documents[ref] = Opened(twins, scriptedRevision(twins));
    final session = fixture.session;
    await session.open(ref, game: 0);
    final running = review.startAll();
    await pumpEventQueue();
    await session.open(fixture.ref);
    await session.open(ref, game: 0);
    final stopped = engine.current.stopped;
    engine.current.end();
    await running;
    expect(stopped, isTrue);
    expect(review.unreviewedGames, [0, 1]);
    expect(engine.searches, hasLength(1));
  });

  test('every game is reviewed in turn, each written into its own game, '
      'and moving between them does not stop it', () async {
    const two =
        '[Event "A"]\n[Result "*"]\n\n1. e4 e5 *\n\n'
        '[Event "B"]\n[Result "*"]\n\n1. d4 d5 *\n';
    final ref = chapterRef('Study', 'Games');
    final store = ScriptedDocumentStore()
      ..documents[ref] = Opened(two, scriptedRevision(two));
    final saver = DocumentSaver(store, delay: Duration.zero);
    final session = DocumentSession(store, saver);
    await session.open(ref, game: 0);
    final engine = ScriptedEngine();
    final analysis = EngineAnalysis(
      session,
      () async => const StartFailed('off'),
    );
    final jobs = EngineJobs(analysis);
    final review = GameReview(
      session: session,
      jobs: jobs,
      launch: () async => Started(engine),
    );
    addTearDown(() {
      review.dispose();
      jobs.dispose();
      analysis.dispose();
      session.dispose();
      saver.dispose();
    });
    expect(review.unreviewedGames, [0, 1]);
    expect(review.canReviewAll, isTrue);
    final running = review.startAll();
    for (var search = 0; search < 6; search++) {
      await pumpEventQueue();
      if (search == 1) {
        expect(review.batch, (game: 1, of: 2));
        expect(review.running, isTrue);
        expect(review.canReviewAll, isFalse);
      }
      if (search == 4) {
        // The user goes to the first game while the second is reviewed.
        session.showGame(0);
        expect(review.batch, (game: 2, of: 2));
      }
      if (search == 2) session.showGame(1);
      engine.current.emit(
        line(
          depth: 14,
          // 1. e4 throws the first game away; the rest is level.
          score: Centipawns(search == 1 ? 250 : 20),
        ),
      );
      engine.current.end();
    }
    await running;
    expect(review.problem, isNull);
    expect(review.running, isFalse);
    expect(review.batch, isNull);
    final lines = session.chapter!.lines;
    expect(lines.every((line) => hasReview(line.tree!)), isTrue);
    expect(
      lines[0].tree!.children.first.nags,
      contains(ReviewMark.blunder.nag),
    );
    expect(review.unreviewedGames, isEmpty);
    expect(review.canReviewAll, isFalse);
  });
  test('a large file lists no games to review until its moves arrive, and '
      'reads none of them here meanwhile', () async {
    final big = StringBuffer();
    for (var game = 0; game < 3000; game++) {
      big.write(
        '[Event "G$game"]\n[Result "*"]\n\n'
        '1. e4 {[%clk 0:03:00]} e5 {[%clk 0:03:00]} '
        '2. Nf3 {[%clk 0:02:58]} Nc6 {[%clk 0:02:57]} *\n\n',
      );
    }
    final text = big.toString();
    expect(text.length, greaterThan(readOffThreadFrom));
    final ref = chapterRef('Study', 'Big');
    final store = ScriptedDocumentStore()
      ..documents[ref] = Opened(text, scriptedRevision(text));
    final saver = DocumentSaver(store, delay: Duration.zero);
    final session = DocumentSession(store, saver);
    await session.open(ref, game: 0);
    final analysis = EngineAnalysis(
      session,
      () async => const StartFailed('off'),
    );
    final jobs = EngineJobs(analysis);
    final review = GameReview(
      session: session,
      jobs: jobs,
      launch: () async => const StartFailed('off'),
    );
    addTearDown(() {
      review.dispose();
      jobs.dispose();
      analysis.dispose();
      session.dispose();
      saver.dispose();
    });
    var heard = 0;
    review.addListener(() => heard++);
    final lines = session.chapter!.lines;
    final reading = movesBeingRead(lines);
    expect(reading, isNotNull);
    expect(review.unreviewedGames, isEmpty);
    expect(review.unreviewedGames, isEmpty);
    expect(lines.skip(1).where((line) => line.isRead), isEmpty);
    await reading;
    await pumpEventQueue();
    expect(heard, 1);
    final games = review.unreviewedGames;
    expect(games, hasLength(3000));
    expect(review.unreviewedGames, same(games));
  });

  test('a game whose main line changed while it was reviewed is left as it '
      'is, and a review after the batch still ends on an edit', () async {
    const two =
        '[Event "A"]\n[Result "*"]\n\n1. e4 e5 *\n\n'
        '[Event "B"]\n[Result "*"]\n\n1. d4 d5 *\n';
    final ref = chapterRef('Study', 'Games');
    final store = ScriptedDocumentStore()
      ..documents[ref] = Opened(two, scriptedRevision(two));
    final saver = DocumentSaver(store, delay: Duration.zero);
    final session = DocumentSession(store, saver);
    await session.open(ref, game: 0);
    final engine = ScriptedEngine();
    final analysis = EngineAnalysis(
      session,
      () async => const StartFailed('off'),
    );
    final jobs = EngineJobs(analysis);
    final review = GameReview(
      session: session,
      jobs: jobs,
      launch: () async => Started(engine),
    );
    addTearDown(() {
      review.dispose();
      jobs.dispose();
      analysis.dispose();
      session.dispose();
      saver.dispose();
    });
    final running = review.startAll();
    for (var search = 0; search < 6; search++) {
      await pumpEventQueue();
      if (search == 0) {
        // 1... e5 becomes 1... c5 while the first game is reviewed: as many
        // moves, other positions.
        expect(deleteFrom(session, NodePath.of([0, 0])), isNull);
        session.cursor.goTo(NodePath.of([0]));
        session.playMove('c7c5');
        expect(session.tree!.nodeAt(NodePath.of([0, 0]))?.san, 'c5');
      }
      engine.current.emit(line(depth: 14, score: const Centipawns(20)));
      engine.current.end();
    }
    await running;
    final lines = session.chapter!.lines;
    expect(hasReview(lines[0].tree!), isFalse);
    expect(hasReview(lines[1].tree!), isTrue);
    expect(
      review.problem,
      'One game changed and was not annotated. Analyze the games again.',
      reason: 'the second going well does not hide the first',
    );
    expect(review.unreviewedGames, [0]);

    final single = review.start();
    await pumpEventQueue();
    session.setComment(const NodePath.root(), 'A note');
    expect(engine.current.stopped, isTrue);
    engine.current.end();
    await single;
  });
}
