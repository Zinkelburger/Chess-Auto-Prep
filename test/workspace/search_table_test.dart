import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/generation/sources.dart';
import 'package:chess_auto_prep/chess/generation/trap_scent.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/search/search_table.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

const _board = Fen('r4rk1/pppbqppp/2n5/8/3N4/2N5/PPP2PPP/R2QR1K1 b - - 2 13');

MoveRef _move(String san) => MoveRef(uci: san.toLowerCase(), san: san);

/// A searched leaf worth [cp] to the side the tree is for.
SearchNode _worth(String name, int cp) =>
    HorizonNode(fen: Fen(name), evalForUs: Eval(cp));

void main() {
  // Black to move. Searched for Black, the board is Black's choice of the
  // engine's best; searched for White, it is the replies Maia expects.
  final forBlack = OurNode.over(
    fen: _board,
    evalForUs: const Eval(0),
    candidates: [
      CandidateMove(move: _move('Qf6'), child: _worth('after Qf6', -10)),
      CandidateMove(move: _move('Qb4'), child: _worth('after Qb4', 20)),
      CandidateMove(
        move: _move('Qc5'),
        child: const FrontierNode(fen: Fen('after Qc5'), evalForUs: Eval(-30)),
      ),
    ],
  );
  final forWhite = OpponentNode.over(
    fen: _board,
    evalForUs: const Eval(0),
    replies: [
      // The engine has Qb4 as fine for Black, and White's search finds
      // White a pawn and a half up after it.
      ReplyMove(
        move: _move('Qb4'),
        probability: 0.25,
        child: OurNode.over(
          fen: const Fen('after Qb4'),
          evalForUs: const Eval(-20),
          candidates: [
            CandidateMove(move: _move('Nd5'), child: _worth('deeper', 150)),
          ],
        ),
      ),
      ReplyMove(
        move: _move('Qf6'),
        probability: 0.6,
        child: _worth('after Qf6', 10),
      ),
      ReplyMove(
        move: _move('Qd6'),
        probability: 0.15,
        child: _worth('after Qd6', 90),
      ),
    ],
  );

  group('searchRows', () {
    test('at our move: our candidates best first with both sides\' values, '
        'then the moves only the model expects', () {
      final rows = searchRows(
        side: Side.black,
        mine: forBlack,
        other: forWhite,
      );
      expect([for (final r in rows) r.move.san], ['Qb4', 'Qf6', 'Qc5', 'Qd6']);
      final qb4 = rows[0];
      // Black's search is worth +20 to Black here: over a half for Black.
      expect(qb4.black!.score, greaterThan(0.5));
      expect(qb4.black!.searched, isTrue);
      // White's search has White well ahead after the same move.
      expect(qb4.white!.score, greaterThan(0.6));
      expect(qb4.share, 0.25);
      expect(qb4.engineCp, -20, reason: 'from White\'s side');
      expect(qb4.trap, isFalse, reason: 'our own move is never a trap');
      final qc5 = rows[2];
      expect(qc5.black!.searched, isFalse, reason: 'not expanded yet');
      expect(qc5.white, isNull, reason: 'the model did not expect it');
      expect(qc5.share, isNull);
      final qd6 = rows[3];
      expect(qd6.black, isNull, reason: 'not among the engine\'s best');
      expect(qd6.engineCp, 90);
    });

    test('at their reply: most played first, traps marked, then our '
        'search\'s other moves', () {
      final rows = searchRows(
        side: Side.white,
        mine: forWhite,
        other: forBlack,
      );
      expect([for (final r in rows) r.move.san], ['Qf6', 'Qb4', 'Qd6', 'Qc5']);
      // Qd6 loses 1.1 against Qb4 but is played 15%, under the fifth a
      // trap needs: the Positions' rule, the table's too.
      expect([for (final r in rows) r.trap], [false, false, false, false]);
      expect(rows[1].engineCp, -20, reason: 'one score, either way up');
      expect(rows[0].share, 0.6);
    });

    test('a reply played a fifth of the time or more that loses half a '
        'pawn against their best is a trap, with what it loses', () {
      final often = OpponentNode.over(
        fen: _board,
        evalForUs: const Eval(0),
        replies: [
          for (final reply in forWhite.replies)
            ReplyMove(
              move: reply.move,
              probability: switch (reply.move.san) {
                'Qf6' => 0.45,
                'Qd6' => 0.3,
                _ => reply.probability,
              },
              child: reply.child,
            ),
        ],
      );
      final rows = searchRows(side: Side.white, mine: often);
      expect([for (final r in rows) r.move.san], ['Qf6', 'Qd6', 'Qb4']);
      expect([for (final r in rows) r.trapLossCp], [null, 110, null]);
    });

    test('a move says how many traps lie in the lines after it', () {
      // After Qb4 White's Nd5 sets a trap two replies deep.
      final deeper = OpponentNode.over(
        fen: _board,
        evalForUs: const Eval(0),
        replies: [
          ReplyMove(
            move: _move('Qb4'),
            probability: 0.5,
            child: OurNode.over(
              fen: const Fen('after Qb4'),
              evalForUs: const Eval(0),
              candidates: [
                CandidateMove(
                  move: _move('Nd5'),
                  child: OpponentNode.over(
                    fen: const Fen('after Nd5'),
                    evalForUs: const Eval(0),
                    replies: [
                      ReplyMove(
                        move: _move('Qc5'),
                        probability: 0.75,
                        child: _worth('sound', 0),
                      ),
                      ReplyMove(
                        move: _move('Qxb2'),
                        probability: 0.25,
                        child: _worth('blunder', 300),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          ReplyMove(
            move: _move('Qf6'),
            probability: 0.5,
            child: _worth('after Qf6', 10),
          ),
        ],
      );
      final rows = searchRows(side: Side.white, mine: deeper);
      final qb4 = rows.firstWhere((r) => r.move.san == 'Qb4');
      expect(qb4.below.traps, 1);
      expect(qb4.below.likeliest, 0.25);
      expect(rows.firstWhere((r) => r.move.san == 'Qf6').below.traps, 0);
      expect(
        trapsBelowTip(qb4.below),
        '1 trap in the lines after this move. '
        'The likeliest comes up in 1 of 4 games from here.',
      );
    });

    test('a move of ours says the reply it meets most and whether that is a '
        'trap; a reply says none', () {
      final ours = OurNode.over(
        fen: const Fen('8/8/8/8/8/8/8/8 w - - 0 1'),
        evalForUs: const Eval(0),
        candidates: [
          CandidateMove(move: _move('Nd4'), child: forWhite),
          CandidateMove(move: _move('Kh1'), child: _worth('leaf', 0)),
        ],
      );
      final rows = searchRows(side: Side.white, mine: ours);
      final reply = rows.firstWhere((r) => r.move.san == 'Nd4').reply!;
      expect(reply.move.san, 'Qf6');
      expect(reply.share, 0.6);
      expect(reply.trap, isFalse);
      expect(rows.firstWhere((r) => r.move.san == 'Kh1').reply, isNull);
      expect(
        searchRows(side: Side.white, mine: forWhite).map((r) => r.reply),
        everyElement(isNull),
      );
    });

    test('one search alone still fills its side', () {
      final rows = searchRows(side: Side.black, mine: forBlack);
      expect(rows, hasLength(3));
      expect(rows.every((r) => r.white == null && r.share == null), isTrue);
      expect(searchRows(side: Side.white), isEmpty);
      expect(
        searchRows(side: Side.white, mine: _worth('leaf', 0)),
        isEmpty,
        reason: 'a leaf has no moves',
      );
    });
  });

  group('who gave a share', () {
    OpponentNode replies(RepliesFrom? from) => OpponentNode.over(
      fen: _board,
      evalForUs: const Eval(0),
      repliesFrom: from,
      replies: forWhite.replies,
    );
    String tip(RepliesFrom from) => repliesFromTip(
      from,
      database: 'Lichess masters',
      elo: 2200,
      fallbackUnder: 10,
    );

    test('each row carries the source of the search that gave its share', () {
      final rows = searchRows(
        side: Side.black,
        mine: forBlack,
        other: replies(RepliesFrom.maia),
      );
      expect(
        [for (final r in rows) r.shareFrom],
        [RepliesFrom.maia, RepliesFrom.maia, null, RepliesFrom.maia],
        reason: 'Qc5 has no share, so no source',
      );
      expect(
        searchRows(side: Side.white, mine: forWhite).map((r) => r.shareFrom),
        everyElement(isNull),
        reason: 'Maia alone, or a tree saved before sources were kept',
      );
      expect(tip(RepliesFrom.games), 'From Lichess masters');
      expect(
        tip(RepliesFrom.maia),
        'Maia 2200; Lichess masters has under 10 games here',
      );
    });

    Future<void> pumpFrom(WidgetTester tester, RepliesFrom? from) =>
        tester.pumpWidget(
          MaterialApp(
            theme: darkTheme(),
            home: Scaffold(
              body: SizedBox(
                width: 480,
                height: 300,
                child: SearchTable(
                  rows: searchRows(side: Side.white, mine: replies(from)),
                  ours: false,
                  side: Side.white,
                  sides: const [Side.white, Side.black],
                  engineDepthAt: (_) => null,
                  shareTip: tip,
                  onHover: (_, _) {},
                  onLeave: () {},
                  onPlay: (_) {},
                ),
              ),
            ),
          ),
        );

    testWidgets('Maia standing in is marked ~ and named on the share', (
      tester,
    ) async {
      await pumpFrom(tester, RepliesFrom.maia);
      expect(find.text('~60%'), findsOneWidget);
      expect(find.text('60%'), findsNothing);
      expect(
        find.byTooltip('Maia 2200; Lichess masters has under 10 games here'),
        findsNWidgets(3),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the database\'s own shares are unmarked, named on hover', (
      tester,
    ) async {
      await pumpFrom(tester, RepliesFrom.games);
      expect(find.text('60%'), findsOneWidget);
      expect(find.byTooltip('From Lichess masters'), findsNWidgets(3));
      expect(
        find.descendant(of: find.byType(SearchTable), matching: find.text('')),
        findsNothing,
        reason: 'Qc5 has no share: a muted dash, never a blank cell',
      );
    });

    testWidgets('an unknown source shows nothing extra', (tester) async {
      await pumpFrom(tester, null);
      expect(find.text('60%'), findsOneWidget);
      expect(find.textContaining('~'), findsNothing);
      expect(find.byTooltip('From Lichess masters'), findsNothing);
    });
  });

  group('SearchTable', () {
    Future<void> pump(
      WidgetTester tester, {
      required double width,
      List<Side> sides = const [Side.white, Side.black],
      ValueChanged<SearchRow>? onPlay,
    }) => tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              height: 300,
              child: SearchTable(
                rows: searchRows(
                  side: Side.black,
                  mine: forBlack,
                  other: forWhite,
                ),
                ours: true,
                side: Side.black,
                sides: sides,
                engineDepthAt: (after) =>
                    after.value == 'after Qb4' ? 18 : null,
                onHover: (_, _) {},
                onLeave: () {},
                onPlay: onPlay ?? (_) {},
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets('a column for each side beside the engine, and the share', (
      tester,
    ) async {
      SearchRow? played;
      await pump(tester, width: 480, onPlay: (row) => played = row);
      for (final name in ['Your move', 'Played', 'White', 'Black', 'Engine']) {
        expect(find.text(name), findsOneWidget);
      }
      expect(
        find.byTooltip(
          'The evaluation when White plays its best moves and Black replies '
          'the way players do. Higher is better for White.',
        ),
        findsOneWidget,
      );
      expect(find.text('25%'), findsOneWidget);
      // Qb4: a pawn and a half for White against Black's likely play; with
      // best play Black's search and the engine agree, both from White's side.
      expect(find.text('+1.50'), findsOneWidget);
      expect(find.text('-0.20'), findsNWidgets(2));
      // Qf6: the two searches and the engine all say the same.
      expect(find.text('+0.10'), findsNWidgets(3));
      expect(find.textContaining('.0%'), findsNothing);
      expect(find.text('…'), findsOneWidget, reason: 'Qc5 is not searched');
      expect(find.byTooltip('Depth 18'), findsOneWidget);
      await tester.tap(find.text('Qb4'));
      expect(played?.move.san, 'Qb4');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a line that ends at a move nothing scored shows no value and '
        'no score, not a level one', (tester) async {
      // A mainline book ends so where ChessDB does not know a reply the
      // masters played.
      final book = OpponentNode.over(
        fen: _board,
        evalForUs: const Eval(20),
        replies: [
          ReplyMove(
            move: _move('Qb4'),
            probability: 1,
            child: const HorizonNode(fen: Fen('after Qb4'), evalForUs: null),
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: SearchTable(
              rows: searchRows(side: Side.white, mine: book),
              ours: false,
              side: Side.white,
              sides: const [Side.white],
              engineDepthAt: (_) => null,
              onHover: (_, _) {},
              onLeave: () {},
              onPlay: (_) {},
            ),
          ),
        ),
      );
      expect(find.textContaining('0.0'), findsNothing);
      expect(find.textContaining('0.00'), findsNothing);
      expect(find.byTooltip('Nothing has scored this move'), findsNWidgets(2));
    });

    testWidgets('a narrow pane leaves out the engine and keeps how often each '
        'move is played', (tester) async {
      await pump(tester, width: 240);
      expect(find.text('Played'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(find.text('White'), findsOneWidget);
      expect(find.text('Black'), findsOneWidget);
      expect(find.text('Engine'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('at our move a wide pane says the reply each move meets most', (
      tester,
    ) async {
      const rows = [
        SearchRow(
          move: MoveRef(uci: 'nf3', san: 'Nf3'),
          after: Fen('after Nf3'),
          engineCp: 20,
          white: (score: 0.56, searched: true),
          reply: (
            move: MoveRef(uci: 'nxe4', san: 'Nxe4'),
            share: 0.48,
            from: null,
            trap: true,
          ),
          below: (
            at: {'1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c'},
            likeliest: 0.1,
          ),
        ),
        SearchRow(
          move: MoveRef(uci: 'd3', san: 'd3'),
          after: Fen('after d3'),
          engineCp: 10,
          white: (score: null, searched: false),
        ),
      ];
      Future<void> at(double width) => tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                height: 300,
                child: SearchTable(
                  rows: rows,
                  ours: true,
                  side: Side.white,
                  sides: const [Side.white],
                  engineDepthAt: (_) => null,
                  onHover: (_, _) {},
                  onLeave: () {},
                  onPlay: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await at(360);
      expect(find.text('They play'), findsOneWidget);
      expect(find.text('Nxe4?'), findsOneWidget);
      expect(find.text('48%'), findsOneWidget);
      expect(find.text('–'), findsOneWidget, reason: 'd3 is not searched');
      expect(
        find.text('12'),
        findsOneWidget,
        reason: 'the reply is worth more',
      );
      expect(
        find.text('Traps'),
        findsOneWidget,
        reason: 'its column says of what',
      );
      expect(find.text('Played'), findsNothing);
      await at(280);
      expect(find.text('They play'), findsNothing);
      expect(find.text('12 traps'), findsOneWidget);
      expect(find.text('+0.65'), findsOneWidget);
      expect(find.text('Engine'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a long reply gives way to how often it is played', (
      tester,
    ) async {
      const long = MoveRef(uci: 'c7d8q', san: 'cxd8=Q+');
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: SearchTable(
                rows: const [
                  SearchRow(
                    move: MoveRef(uci: 'd3', san: 'd3'),
                    after: Fen('after d3'),
                    engineCp: 10,
                    white: (score: 0.5, searched: true),
                    reply: (
                      move: long,
                      share: 1,
                      from: RepliesFrom.maia,
                      trap: true,
                    ),
                  ),
                ],
                ours: true,
                side: Side.white,
                sides: const [Side.white],
                engineDepthAt: (_) => null,
                onHover: (_, _) {},
                onLeave: () {},
                onPlay: (_) {},
              ),
            ),
          ),
        ),
      );
      bool cut(String text) => tester
          .renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(text),
              matching: find.byType(RichText),
            ),
          )
          .didExceedMaxLines;
      expect(cut('cxd8=Q+?'), isTrue);
      final number = tester.renderObject<RenderBox>(find.text('~100%'));
      expect(
        number.size.width,
        greaterThanOrEqualTo(number.getMaxIntrinsicWidth(double.infinity)),
      );
      expect(
        tester.getRect(find.text('~100%')).left,
        greaterThanOrEqualTo(tester.getRect(find.text('cxd8=Q+?')).right),
      );
      expect(find.byTooltip('cxd8=Q+? ~100%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('every column ends under the end of its name, evenly apart, '
        'with ChessDB\'s word beside the engine\'s', (tester) async {
      const reply = (
        move: MoveRef(uci: 'g7g6', san: 'g6'),
        share: 0.45,
        from: null,
        trap: false,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 518,
              child: SearchTable(
                rows: const [
                  SearchRow(
                    move: MoveRef(uci: 'b1c3', san: 'Nc3'),
                    after: Fen('after Nc3'),
                    engineCp: 57,
                    white: (score: 0.561, searched: true),
                    reply: reply,
                  ),
                  SearchRow(
                    move: MoveRef(uci: 'c2c3', san: 'c3'),
                    after: Fen('after c3'),
                    engineCp: 27,
                    white: (score: 0.542, searched: true),
                    reply: reply,
                  ),
                ],
                ours: true,
                side: Side.white,
                sides: const [Side.white],
                engineDepthAt: (_) => null,
                chessDb: (scores: const {'b1c3': -12}),
                onHover: (_, _) {},
                onLeave: () {},
                onPlay: (_) {},
              ),
            ),
          ),
        ),
      );
      double end(String text) => tester.getRect(find.text(text).first).right;
      final ends = [
        for (final (name, number) in [
          ('Expected', '+0.67'),
          ('Engine', '+0.57'),
          ('ChessDB', '-0.12'),
          ('They play', '45%'),
        ])
          () {
            expect(end(name), moreOrLessEquals(end(number)), reason: name);
            return end(name);
          }(),
      ];
      expect(ends[1] - ends[0], moreOrLessEquals(ends[2] - ends[1]));
      expect(
        tester.getRect(find.text('45%').first).left -
            tester.getRect(find.text('g6').first).right,
        lessThan(Space.l),
        reason: 'a reply and how often it is played are read together',
      );
      expect(
        find.byTooltip('ChessDB has no evaluation of this move'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('one side searched has one score column', (tester) async {
      await pump(tester, width: 480, sides: const [Side.black]);
      expect(find.text('Expected'), findsOneWidget);
      expect(find.text('White'), findsNothing);
      expect(find.text('Black'), findsNothing);
    });
  });

  group('one side searched', () {
    testWidgets('one score column, saying whose it is, beside Played and '
        'the engine; a move with traps under it says how many', (tester) async {
      final rows = [
        const SearchRow(
          move: MoveRef(uci: 'qb4', san: 'Qb4'),
          after: Fen('after Qb4'),
          engineCp: 20,
          share: 0.6,
          white: (score: 0.6, searched: true),
          below: (at: {'a', 'b'}, likeliest: 0.1),
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                // What a pane of Repertoires is at a 1280-wide window.
                width: 280,
                height: 300,
                child: SearchTable(
                  rows: rows,
                  ours: false,
                  side: Side.white,
                  sides: const [Side.white],
                  valueTip: searchScoreTip(Side.white),
                  engineDepthAt: (_) => null,
                  onHover: (_, _) {},
                  onLeave: () {},
                  onPlay: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Expected'), findsOneWidget);
      expect(find.text('White'), findsNothing);
      expect(
        find.text('Played'),
        findsOneWidget,
        reason: 'one side leaves room for the share in a narrow pane',
      );
      expect(find.text('60%'), findsOneWidget);
      expect(
        find.byTooltip(
          'The evaluation when White plays its best moves and Black replies '
          'the way players do. Higher is better for White.',
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(OutlinedButton, '2'), findsOneWidget);
      expect(find.text('Traps'), findsOneWidget);
      expect(
        find.byTooltip(
          '2 traps in the lines after this move. '
          'The likeliest comes up in 1 of 10 games from here.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
