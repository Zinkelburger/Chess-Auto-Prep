import 'dart:io';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/chess/generation/finds.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show positionOf;
import 'package:chess_auto_prep/storage/finds_store.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:chess_auto_prep/workspace/search/find_tree.dart';
import 'package:chess_auto_prep/workspace/search/finds.dart';
import 'package:dartchess/dartchess.dart' show Move, Side;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Fen board(String name) => Fen('$name w - - 0 1');

SearchNode leaf(String name, int cp) =>
    HorizonNode(fen: board(name), evalForUs: Eval(cp));

/// Our move at [name]: one that holds and one that loses [gap].
SearchNode onlyMoveAt(String name, int gap) => OurNode.over(
  fen: board(name),
  evalForUs: const Eval(0),
  candidates: [
    CandidateMove(
      move: const MoveRef(uci: 'a', san: 'Qd1'),
      child: leaf('$name-holds', 0),
    ),
    CandidateMove(
      move: const MoveRef(uci: 'b', san: 'Qe2'),
      child: leaf('$name-loses', -gap),
    ),
  ],
);

/// The opponent's move at a position where a blunder is played half the time.
SearchNode trapTree() => OpponentNode.over(
  fen: board('asked'),
  evalForUs: const Eval(0),
  replies: [
    for (final (uci, san, cp) in [('a', 'Qd1', 0), ('b', 'Qe2', 200)])
      ReplyMove(
        move: MoveRef(uci: uci, san: san),
        probability: 0.5,
        child: leaf(san, cp),
      ),
  ],
);

Find find(String name, {double worth = 1, FindKind kind = FindKind.trap}) =>
    Find(
      kind: kind,
      sans: const ['e4', 'e5'],
      ply: 2,
      keyPly: 1,
      fen: board(name),
      evalCp: 100,
      lossCp: 200,
      share: 0.3,
      reach: 0.5,
      worth: worth,
    );

void main() {
  group('the store', () {
    late FindsStore store;
    setUp(() => store = FindsStore.inMemory());
    tearDown(() => store.close());

    void keep(List<Find> finds, {Side side = Side.white, int day = 1}) =>
        store.keep(
          finds,
          side: side,
          rootFen: Fen.initial,
          elo: 1800,
          at: DateTime(2026, 9, day),
        );

    test('keeps what it is given and reads it back', () {
      keep([find('a', worth: 3)]);

      final kept = store.all().single;
      expect(kept.find.kind, FindKind.trap);
      expect(kept.find.sans, ['e4', 'e5']);
      expect(kept.find.fen.position, board('a').position);
      expect(kept.find.worth, 3);
      expect(kept.side, Side.white);
      expect(kept.rootFen, Fen.initial);
      expect(kept.elo, 1800);
      expect(kept.foundAt, DateTime(2026, 9));
    });

    test('the same place found again replaces the older find', () {
      keep([find('a')]);
      keep([find('a', worth: 5)], day: 2);

      final kept = store.all().single;
      expect(kept.find.worth, 5);
      expect(kept.foundAt, DateTime(2026, 9, 2));
    });

    test('another side or kind at the same place is another find', () {
      keep([find('a')]);
      keep([find('a')], side: Side.black);
      keep([find('a', kind: FindKind.onlyMove)]);

      expect(store.all(), hasLength(3));
    });

    test('removes one find', () {
      keep([find('a'), find('b')]);
      final first = store.all().first;

      store.remove(first.id);

      expect(store.all().map((k) => k.id), isNot(contains(first.id)));
    });
  });

  group('the owner', () {
    late FindsStore store;
    late Finds finds;
    setUp(() {
      store = FindsStore.inMemory();
      finds = Finds(store: () => store, clock: () => DateTime(2026, 9, 23));
    });
    tearDown(() {
      finds.dispose();
      store.close();
    });

    test('narrowed to a chapter, only the finds decided in its positions '
        'are shown', () {
      Find opening(List<String> sans) => Find(
        kind: FindKind.trap,
        sans: sans,
        ply: 2,
        keyPly: 1,
        fen: board(sans.join()),
        evalCp: 100,
        lossCp: 200,
        share: 0.3,
        reach: 0.5,
        worth: 1,
      );
      store.keep(
        [
          opening(['e4', 'e5']),
          opening(['d4', 'd5']),
        ],
        side: Side.white,
        rootFen: Fen.initial,
        elo: 1800,
        at: DateTime(2026, 9),
      );
      finds.load();
      final afterE4 = Fen(
        positionOf(Fen.initial)!.play(Move.parse('e2e4')!).fen,
      ).position;

      finds.within({Fen.initial.position, afterE4});
      expect(finds.narrowed, isTrue);
      expect(finds.shown.single.find.sans, ['e4', 'e5']);

      finds.within(null);
      expect(finds.shown, hasLength(2));
    });

    test('a chapter has finds within it by the kinds shown', () {
      // After 1. e4: an only move, and no trap.
      store.keep(
        [find('a', kind: FindKind.onlyMove)],
        side: Side.white,
        rootFen: Fen.initial,
        elo: 1800,
        at: DateTime(2026, 9),
      );
      finds.load();
      final after = positionOf(Fen.initial)!.play(Move.parse('e2e4')!);
      final chapter = {Fen(after.fen).position};
      expect(finds.anyWithin(chapter), isFalse);
      finds.show(FindGroup.onlyMoves);
      expect(finds.anyWithin(chapter), isTrue);
    });

    test('records a search from where the board stood', () async {
      finds
        ..load()
        ..show(FindGroup.onlyMoves);
      final tree = onlyMoveAt('root', 300);

      await finds.record(
        tree,
        rootFen: Fen.initial,
        prefix: const ['e4', 'c5'],
        side: Side.black,
        elo: 1600,
      );

      expect(finds.recorded, isA<FindsKept>());
      final kept = finds.shown.single;
      expect(kept.find.sans, ['e4', 'c5', 'Qd1']);
      expect(kept.find.ply, 2);
      expect(kept.side, Side.black);
      expect(kept.elo, 1600);
    });

    test('a save still running offers no retry', () async {
      finds.load();
      final saving = finds.record(
        onlyMoveAt('root', 300),
        rootFen: Fen.initial,
        prefix: const ['e4'],
        side: Side.white,
        elo: 1800,
      );
      expect(finds.canRetry, isFalse);
      expect(finds.recorded, isA<FindsReading>());
      expect(await saving, isA<FindsKept>());
      expect(finds.canRetry, isFalse);
    });

    test(
      'record freezes its accepted prefix and time before awaiting',
      () async {
        var now = DateTime(2026, 9, 23);
        finds.dispose();
        finds = Finds(store: () => store, clock: () => now);
        final prefix = ['e4'];
        final recording = finds.record(
          onlyMoveAt('root', 300),
          rootFen: Fen.initial,
          prefix: prefix,
          side: Side.white,
          elo: 1800,
        );
        prefix.add('e5');
        now = DateTime(2026, 9, 24);
        await recording;
        expect(store.all().single.find.sans, ['e4', 'Qd1']);
        expect(store.all().single.foundAt, DateTime(2026, 9, 23));
      },
    );

    test('an accepted record survives owner disposal', () async {
      final recording = finds.record(
        onlyMoveAt('retained', 300),
        rootFen: Fen.initial,
        prefix: const ['e4'],
        side: Side.white,
        elo: 1800,
      );
      finds.dispose();
      finds = Finds(store: () => store);
      await recording;
      expect(store.all(), hasLength(1));
    });

    test('a failed SQLite keep is never reported as kept', () async {
      final folder = await Directory.systemTemp.createTemp('finds-failed-');
      addTearDown(() => folder.delete(recursive: true));
      await Directory(p.join(folder.path, 'finds.db')).create();
      final failed = FindsStore.open(folder);
      addTearDown(failed.close);
      finds.dispose();
      finds = Finds(store: () => failed);
      await finds.record(
        onlyMoveAt('retained', 300),
        rootFen: Fen.initial,
        prefix: const ['e4'],
        side: Side.white,
        elo: 1800,
      );
      expect(finds.recorded, isNot(isA<FindsKept>()));
    });

    test(
      'retained failed batches retry after disposal in acceptance order',
      () async {
        final folder = await Directory.systemTemp.createTemp('finds-retry-');
        addTearDown(() => folder.delete(recursive: true));
        final blocked = Directory(p.join(folder.path, 'finds.db'));
        await blocked.create();
        final disk = FindsStoreOnDemand(folder);
        addTearDown(disk.close);
        final pending = PendingWrites();
        FindsStore open() => disk.store;
        var now = DateTime(2026, 9, 23);
        finds.dispose();
        finds = Finds(store: open, pendingWrites: pending, clock: () => now);
        await finds.record(
          onlyMoveAt('root', 300),
          rootFen: Fen.initial,
          prefix: const ['e4'],
          side: Side.white,
          elo: 1800,
        );
        now = DateTime(2026, 9, 24);
        await finds.record(
          onlyMoveAt('root', 200),
          rootFen: Fen.initial,
          prefix: const ['d4'],
          side: Side.white,
          elo: 1900,
        );
        expect(await pending.settle(), contains('Search positions'));
        finds.dispose();
        finds = Finds(store: open, pendingWrites: pending);
        expect(finds.canRetry, isTrue);
        await blocked.delete();
        expect(await finds.retry(), isTrue);
        expect(await pending.settle(), isNull);
        expect(disk.store.all(), hasLength(1));
        final kept = disk.store.all().single;
        expect(kept.foundAt, DateTime(2026, 9, 24));
        expect(kept.find.sans, ['d4', 'Qd1']);
        expect(kept.elo, 1900);
        disk.close();
        expect(
          disk.store.all().single.foundAt,
          kept.foundAt,
          reason: 'committed values survive a native reopen',
        );
      },
    );

    test('is loaded once the store has been read', () {
      expect(finds.loaded, isFalse);
      finds.load();
      expect(finds.loaded, isTrue);
    });

    test('narrowed to fewer positions shows fewer; the same positions again '
        'change nothing', () {
      Find opening(List<String> sans, int keyPly) => Find(
        kind: FindKind.trap,
        sans: sans,
        ply: 2,
        keyPly: keyPly,
        fen: board(sans.join()),
        evalCp: 100,
        lossCp: 200,
        share: 0.3,
        reach: 0.5,
        worth: 1,
      );
      store.keep(
        [
          opening(['e4', 'e5'], 1),
          opening(['d4', 'd5'], 0),
        ],
        side: Side.white,
        rootFen: Fen.initial,
        elo: 1800,
        at: DateTime(2026, 9),
      );
      finds.load();
      final afterE4 = Fen(
        positionOf(Fen.initial)!.play(Move.parse('e2e4')!).fen,
      ).position;
      finds.within({Fen.initial.position, afterE4});
      expect(finds.shown, hasLength(2));
      var heard = 0;
      finds.addListener(() => heard++);
      finds.within({afterE4, Fen.initial.position});
      expect(heard, 0);
      finds.within({afterE4});
      expect(heard, 1);
      expect(finds.shown.single.find.sans, ['e4', 'e5']);
    });

    test('a find kept under the number of one removed is where its own line '
        'puts it', () async {
      store.keep(
        [find('old', kind: FindKind.onlyMove)],
        side: Side.white,
        rootFen: Fen.initial,
        elo: 1800,
        at: DateTime(2026, 9),
      );
      final afterD4 = Fen(
        positionOf(Fen.initial)!.play(Move.parse('d2d4')!).fen,
      ).position;
      finds
        ..load()
        ..show(FindGroup.onlyMoves)
        ..within({afterD4});
      expect(finds.shown, isEmpty);
      finds.remove(finds.all.single.id);
      await finds.record(
        onlyMoveAt('new', 300),
        rootFen: Fen.initial,
        prefix: const ['d4'],
        side: Side.white,
        elo: 1800,
      );
      expect(finds.shown, hasLength(1));
    });

    test('every change to what it shows is told to its listeners', () {
      var heard = 0;
      finds.addListener(() => heard++);
      finds.show(FindGroup.onlyMoves);
      finds.load();
      expect(heard, 2);
    });

    test('a record a newer one overtook is not reported as the last', () async {
      finds.load();
      final first = finds.record(
        onlyMoveAt('first', 300),
        rootFen: Fen.initial,
        prefix: const ['e4'],
        side: Side.white,
        elo: 1800,
      );
      final second = finds.record(
        onlyMoveAt('second', 300),
        rootFen: Fen.initial,
        prefix: const ['d4'],
        side: Side.white,
        elo: 1800,
      );
      await first;
      expect(finds.recorded, isA<FindsReading>());
      await second;
      expect(finds.recorded, isA<FindsKept>());
      expect(finds.all, hasLength(2));
    });

    test('the traps of one move are listed alone, as they are kept or not '
        'yet, until every search\'s are asked for', () {
      Find trap(String name, {double worth = 1}) => find(name, worth: worth);
      store.keep(
        [trap('kept'), trap('elsewhere', worth: 9)],
        side: Side.white,
        rootFen: Fen.initial,
        elo: 1800,
        at: DateTime(2026, 9),
      );
      finds
        ..within({'nothing here'})
        ..showOnly(
          '3…c6',
          [trap('new', worth: 5), trap('kept')],
          side: Side.white,
          rootFen: Fen.initial,
          elo: 1800,
        );
      expect(finds.focus!.label, '3…c6');
      expect(finds.shown.map((k) => k.find.worth), [5, 1]);
      final [unkept, kept] = finds.shown;
      expect(unkept.id, isNegative);
      expect(kept.id, isPositive);

      finds
        ..remove(kept.id)
        ..remove(unkept.id);
      expect(finds.shown, isEmpty);
      expect(store.all().map((k) => k.find.worth), [9]);
      finds
        ..showEvery()
        ..within(null);
      expect(finds.shown.map((k) => k.find.worth), [9]);
    });

    test('traps listed while their search ran are the kept ones once it '
        'stops: the open row stays marked and Remove forgets it', () async {
      final tree = trapTree();
      finds.showOnly(
        '1.e4',
        findsOf(tree),
        side: Side.white,
        rootFen: Fen.initial,
        elo: 1800,
      );
      finds.select(finds.shown.single.id);
      await finds.record(
        tree,
        rootFen: Fen.initial,
        prefix: const [],
        side: Side.white,
        elo: 1800,
      );
      expect(finds.selected, finds.shown.single.id);
      finds.remove(finds.shown.single.id);
      finds.showEvery();
      expect(finds.shown, isEmpty);
      expect(store.all(), isEmpty);
    });

    test('the traps of another move do not take over the open row\'s mark, '
        'nothing of either being kept yet', () {
      void show(String name) => finds.showOnly(
        name,
        [find(name)],
        side: Side.white,
        rootFen: Fen.initial,
        elo: 1800,
      );
      show('a');
      finds.select(finds.shown.single.id);
      show('b');
      expect(finds.shown.single.id, isNot(finds.selected));
    });

    test('filters and steps through what it shows', () {
      store.keep(
        [
          find('small'),
          find('big', worth: 9),
          find('only', worth: 5, kind: FindKind.onlyMove),
        ],
        side: Side.white,
        rootFen: Fen.initial,
        elo: 1800,
        at: DateTime(2026, 9),
      );
      finds.load();

      expect(finds.shown.map((k) => k.find.worth), [9, 1]);

      finds.show(FindGroup.onlyMoves);
      expect(finds.shown.map((k) => k.find.kind), [FindKind.onlyMove]);
      finds.show(FindGroup.traps);

      final first = finds.step(1)!;
      expect(first.find.worth, 9);
      finds.select(first.id);
      expect(finds.step(1)!.find.worth, 1);
      expect(finds.step(-1), isNull);
      // What is folded away is not walked to.
      finds.fold(finds.rows.first as FindHeading);
      expect(finds.rows, hasLength(1));
      expect(finds.step(1), isNull);
      finds.fold(finds.rows.first as FindHeading);

      finds.remove(first.id);
      expect(finds.shown.map((k) => k.find.worth), [1]);
      expect(finds.selected, isNull);
    });
  });
}
