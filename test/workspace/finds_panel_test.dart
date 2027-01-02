import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/finds.dart';
import 'package:chess_auto_prep/storage/finds_store.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/search/finds.dart';
import 'package:chess_auto_prep/workspace/search/finds_panel.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/session_fixture.dart';

const _chapter = '''
// Color: White

[Event "Open"]
[Result "*"]

1. e4 e5 2. Nf3 *
''';

void main() {
  testWidgets('when the chapter\'s last find is removed the others are listed, '
      'not an empty list', (tester) async {
    final fixture = await openSession(_chapter);
    addTearDown(fixture.dispose);
    final store = FindsStore.inMemory();
    addTearDown(store.close);
    Find trap(List<String> sans, int keyPly) => Find(
      kind: FindKind.trap,
      sans: sans,
      ply: sans.length,
      keyPly: keyPly,
      fen: Fen('${sans.join()} w - - 0 1'),
      evalCp: 100,
      lossCp: 200,
      share: 0.3,
      reach: 0.5,
      worth: 1,
    );
    store.keep(
      [
        // Decided after 1. e4, which the chapter plays, and after 1. d4.
        trap(['e4', 'e5'], 1),
        trap(['d4', 'd5'], 1),
      ],
      side: Side.white,
      rootFen: Fen.initial,
      elo: 1800,
      at: DateTime(2026, 9),
    );
    final finds = Finds(store: () => store);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: FindsPanel(
            finds: finds,
            session: fixture.session,
            onOpen: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(finds.shown.single.find.sans, ['e4', 'e5']);
    finds.remove(finds.shown.single.id);
    await tester.pumpAndSettle();
    expect(finds.shown.single.find.sans, ['d4', 'd5']);
    await tester.pumpWidget(const SizedBox());
    finds.dispose();
  });

  testWidgets('Train is offered on a trap for the chapter\'s side, not on one '
      'for the other', (tester) async {
    final fixture = await openSession(_chapter);
    addTearDown(fixture.dispose);
    final store = FindsStore.inMemory();
    addTearDown(store.close);
    for (final side in Side.values) {
      store.keep(
        [
          const Find(
            kind: FindKind.trap,
            sans: ['d4', 'd5'],
            ply: 2,
            keyPly: 1,
            fen: Fen.initial,
            evalCp: 100,
            lossCp: 200,
            share: 0.3,
            reach: 0.5,
            worth: 1,
          ),
        ],
        side: side,
        rootFen: Fen.initial,
        elo: 1800,
        at: DateTime(2026, 9),
      );
    }
    final finds = Finds(store: () => store);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: FindsPanel(
            finds: finds,
            session: fixture.session,
            onOpen: (_) {},
            onTrain: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    int of(Side side) => finds.shown.singleWhere((k) => k.side == side).id;
    finds.select(of(Side.white));
    await tester.pumpAndSettle();
    expect(find.text('Train'), findsOneWidget);
    finds.select(of(Side.black));
    await tester.pumpAndSettle();
    expect(find.text('Train'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    finds.dispose();
  });

  test('a row says the moves the headings over it leave out', () {
    final kept = KeptFind(
      id: 1,
      find: const Find(
        kind: FindKind.trap,
        sans: ['e4', 'e5', 'Nf3', 'd6', 'd4', 'f6'],
        ply: 6,
        keyPly: 5,
        fen: Fen.initial,
        evalCp: 100,
        lossCp: 200,
        share: 0.3,
        reach: 0.5,
        worth: 1,
      ),
      side: Side.white,
      rootFen: Fen.initial,
      elo: 1800,
      foundAt: DateTime(2026),
    );
    expect(keyMoveText(kept), '2…d6 3.d4 f6?', reason: 'nothing over it');
    expect(keyMoveText(kept, from: 2), '2.Nf3 d6 3.d4 f6?');
    expect(keyMoveText(kept, from: 5), '3…f6?');
  });
}
