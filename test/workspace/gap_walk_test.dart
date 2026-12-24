import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/workspace/book/gap_walk.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

/// A White chapter: 1. e4 answered against e5 and c5, nothing against e6.
const chapter = '''
// Color: White

[Event "Open"]
[Result "*"]

1. e4 e5 2. Nf3 *

[Event "Sicilian"]
[Result "*"]

1. e4 c5 *
''';

/// What "the model" says Black plays after 1. e4, and White's choice at the
/// start, keyed by the position part of the FEN.
const shares = <String, Map<String, double>>{
  // After 1. e4.
  'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b': {
    'e7e5': 0.5,
    'c7c5': 0.3,
    'e7e6': 0.15,
    'a7a6': 0.05,
  },
  // After 1. e4 e5 2. Nf3.
  'rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b': {
    'b8c6': 0.8,
    'g8f6': 0.2,
  },
};

Future<Map<String, double>?> model(Fen fen) async {
  final key = fen.value.split(' ').take(2).join(' ');
  return shares[key];
}

void main() {
  late GameTree tree;

  setUp(() {
    tree = parseChapter(name: 'Main', text: chapter).tree;
  });

  Future<GapWalk> walk({double floor = 0.1}) async => (await walkGaps(
    tree: tree,
    side: Side.white,
    floor: floor,
    shares: model,
    overtaken: () => false,
  ))!;

  test('lists what the opponent plays often and the chapter does not '
      'answer, most reached first', () async {
    final found = await walk();
    // e6 (15%) is missing after 1. e4; after 1. e4 e5 2. Nf3 both Nc6 (40%)
    // and Nf6 (10%) are missing; after 1. e4 c5 (30%) the chapter stops.
    expect(found.gaps.map((gap) => gap.reach.toStringAsFixed(2)), [
      '0.40',
      '0.30',
      '0.15',
      '0.10',
    ]);
    final first = found.gaps.first as MissingReply;
    expect(first.san, 'Nc6');
    expect(first.at, NodePath.of([0, 0, 0]));
    expect(found.gaps[1], isA<DeadEnd>());
    expect(found.gaps[1].at, NodePath.of([0, 1]));
    expect((found.gaps[2] as MissingReply).san, 'e6');
    expect(found.covered, closeTo(0.05, 1e-9));
    // What each reply is worth on its own: 2. Nf3 leaves both of their
    // replies open, and 1... c5 has no answer at all.
    expect(found.coveredFrom(NodePath.of([0, 0])), 0);
    expect(found.coveredFrom(NodePath.of([0, 1])), 0);
    expect(found.coveredFrom(NodePath.of([0])), closeTo(0.05, 1e-9));
    expect(found.coveredFrom(NodePath.of([0, 2])), isNull, reason: 'no move');
  });

  test('a reply or a dead end the repertoire answers elsewhere is not a '
      'gap', () async {
    // Another chapter answers 1. e4 e6, and 1. e4 c5 as well, so the e6
    // reply and the Sicilian dead end are that chapter's, not this one's.
    final other = parseChapter(
      name: 'French',
      text: '''
// Color: White

[Event "French"]
[Result "*"]

1. e4 e6 2. d4 *

[Event "Sicilian"]
[Result "*"]

1. e4 c5 2. Nf3 *
''',
    );
    final elsewhere = {
      for (final position in answeredPositions(other.tree, Side.white))
        position: 'French',
    };
    final found = await walkGaps(
      tree: tree,
      side: Side.white,
      floor: 0.1,
      shares: model,
      overtaken: () => false,
      elsewhere: elsewhere,
    );
    expect(found!.gaps.map((gap) => (gap as MissingReply).san), ['Nc6', 'Nf6']);
  });

  test('coverage is said of each position the walk went into, and of none '
      'where the model left one unanswered', () async {
    final answered = await walkGaps(
      tree: tree,
      side: Side.white,
      floor: 0.2,
      shares: model,
      overtaken: () => false,
      elsewhere: {
        for (final path in [
          NodePath.of([0, 0, 0]),
        ])
          // 1. e4 e5 2. Nf3 Nc6 is answered in another chapter.
          'r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq -':
              '$path',
      },
    );
    expect(answered!.coveredFrom(NodePath.of([0, 0])), 1);
    expect(answered.coveredFrom(NodePath.of([0, 1])), 0);
    final silent = await walkGaps(
      tree: tree,
      side: Side.white,
      floor: 0.1,
      shares: (fen) async => fen.fullMove == 1 ? await model(fen) : null,
      overtaken: () => false,
    );
    expect(silent!.positionsUnanswered, 1);
    expect(silent.coveredFrom(NodePath.of([0, 0])), isNull);
  });

  test('answered positions are the ones where our move is written', () {
    final answered = answeredPositions(tree, Side.white);
    // The start (1. e4 is written), after 1. e4 e5 (2. Nf3 is written); not
    // after 1. e4 c5, where the chapter stops, nor any Black-to-move one.
    expect(answered, {
      'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq -',
      'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq -',
    });
  });

  test('a reply under the floor is neither followed nor a gap', () async {
    final found = await walk(floor: 0.2);
    expect(found.gaps.map((gap) => gap.reach.toStringAsFixed(2)), [
      '0.40',
      '0.30',
    ]);
    expect(found.reach[NodePath.of([0, 0])], 0.5);
    expect(found.reach.containsKey(NodePath.of([0, 1])), isTrue);
  });

  test('a position the model cannot answer is counted, not a gap', () async {
    final found = await walkGaps(
      tree: tree,
      side: Side.white,
      floor: 0.01,
      shares: (fen) async => null,
      overtaken: () => false,
    );
    expect(found!.gaps, isEmpty);
    expect(found.positionsAsked, 1);
    expect(found.positionsUnanswered, 1);
  });

  test('an overtaken walk answers nothing', () async {
    var calls = 0;
    final found = await walkGaps(
      tree: tree,
      side: Side.white,
      floor: 0.01,
      shares: (fen) async {
        calls++;
        return model(fen);
      },
      overtaken: () => calls > 0,
    );
    expect(found, isNull);
  });

  test('a walk overtaken before it starts, or on its way to a reply\'s '
      'answer, answers nothing', () async {
    Future<GapWalk?> overtakenAfter(int checks) {
      var seen = 0;
      return walkGaps(
        tree: tree,
        side: Side.white,
        floor: 0.01,
        shares: model,
        overtaken: () => ++seen > checks,
      );
    }

    expect(await overtakenAfter(0), isNull);
    // The start, 1. e4, the model's answer there, then 1... e5.
    expect(await overtakenAfter(3), isNull);
    expect(await overtakenAfter(1000), isNotNull);
  });

  test('a line that ends in mate is answered whole', () async {
    const mate = '''
// Color: White

[Event "Mate"]
[Result "*"]
[FEN "6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1"]
[SetUp "1"]

1. Ra8# *
''';
    final found = (await walkGaps(
      tree: parseChapter(name: 'Mate', text: mate).tree,
      side: Side.white,
      floor: 0.1,
      shares: model,
      overtaken: () => false,
    ))!;
    expect(found.gaps, isEmpty);
    expect(found.covered, 1);
  });

  test('a position met a second time is not a draw: the walk goes on to the '
      'chapter\'s end there', () async {
    const shuffle = '''
// Color: White

[Event "Shuffle"]
[Result "*"]

1. Nf3 Nf6 2. Ng1 Ng8 *
''';
    final replies = <String, Map<String, double>>{
      'rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b': {'g8f6': 1},
      'rnbqkb1r/pppppppp/5n2/8/8/8/PPPPPPPP/RNBQKBNR b': {'f6g8': 1},
    };
    final found = (await walkGaps(
      tree: parseChapter(name: 'Shuffle', text: shuffle).tree,
      side: Side.white,
      floor: 0.1,
      shares: (fen) async => replies[fen.value.split(' ').take(2).join(' ')],
      overtaken: () => false,
    ))!;
    expect(found.gaps.single, isA<DeadEnd>());
    expect(found.gaps.single.at, NodePath.of([0, 0, 0, 0]));
  });

  test('castling is found in the tree whichever way it is spelled', () {
    const position = Fen(
      'r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 4 4',
    );
    final tree = parseChapter(
      name: 'x',
      text: '[Event "x"]\n[FEN "${position.value}"]\n[SetUp "1"]\n\n4. O-O *\n',
    ).tree;
    expect(indexOfReply(position, tree.children, 'e1g1'), 0);
    expect(indexOfReply(position, tree.children, 'e1h1'), 0);
    expect(indexOfReply(position, tree.children, 'd2d3'), -1);
  });
}
