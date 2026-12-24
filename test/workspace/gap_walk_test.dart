import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/repertoire_index.dart';
import 'package:chess_auto_prep/workspace/book/gap_walk.dart';
import 'package:chess_auto_prep/workspace/book/walked_book.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../support/session_fixture.dart' show chapterRef;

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

RepertoireIndex indexOf(String text) =>
    RepertoireIndex.of(parseChapter(name: 'x', text: text).tree, Side.white);

/// A White chapter of [lines], one game each.
String white(List<String> lines) => [
  '// Color: White\n',
  for (final line in lines) '[Event "Line"]\n[Result "*"]\n\n$line *\n',
].join('\n');

/// The position after [sans], as the walk names it.
String after(String sans) {
  final tree = parseChapter(name: 'x', text: white([sans])).tree;
  var nodes = tree.children;
  var fen = tree.rootFen;
  while (nodes.isNotEmpty) {
    fen = nodes.first.fen;
    nodes = nodes.first.children;
  }
  return fen.position;
}

void main() {
  /// [open] walked, with [others] in the book beside it.
  Future<GapWalk?> walked(
    String open, {
    Map<String, String> others = const {},
    double floor = 0.1,
    ReplyShares shares = model,
    bool Function()? overtaken,
  }) => walkGaps(
    root: parseChapter(name: 'x', text: open).tree.rootFen,
    book: WalkedBook(
      open: indexOf(open),
      others: [
        for (final MapEntry(key: name, value: text) in others.entries)
          (chapterRef('Mine', name), indexOf(text)),
      ],
    ),
    side: Side.white,
    floor: floor,
    shares: shares,
    overtaken: overtaken ?? () => false,
  );

  Future<GapWalk> walk({double floor = 0.1}) async =>
      (await walked(chapter, floor: floor))!;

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
    expect(first.at, after('1. e4 e5 2. Nf3'));
    expect(found.gaps[1], isA<DeadEnd>());
    expect(found.gaps[1].at, after('1. e4 c5'));
    expect((found.gaps[2] as MissingReply).san, 'e6');
    expect(found.covered, closeTo(0.05, 1e-9));
    // What each reply is worth on its own: 2. Nf3 leaves both of their
    // replies open, and 1... c5 has no answer at all.
    expect(found.coveredAt(after('1. e4 e5')), 0);
    expect(found.coveredAt(after('1. e4 c5')), 0);
    expect(found.coveredAt(after('1. e4')), closeTo(0.05, 1e-9));
    expect(found.coveredAt(after('1. d4')), isNull, reason: 'not walked');
  });

  test('what is covered and the gaps are said from any position on', () async {
    final found = await walk();
    expect(
      [for (final gap in found.gapsFrom(after('1. e4 e5'))) gap.unanswered],
      [after('1. e4 e5 2. Nf3 Nc6'), after('1. e4 e5 2. Nf3 Nf6')],
    );
    expect(found.gapsFrom(after('1. e4 c5')).single, isA<DeadEnd>());
    expect(found.gapsFrom(after('1. d4')), isEmpty);
  });

  test('a reply or a dead end the book answers elsewhere is not a gap, and '
      'the walk goes on into the chapter that does', () async {
    final found = (await walked(
      chapter,
      others: {
        'French': white(['1. e4 e6 2. d4', '1. e4 c5 2. Nf3']),
        'Spanish': white(['1. e4 e5 2. Nf3 Nc6 3. Bb5']),
      },
      shares: (fen) async => fen.position == after('1. e4 e6 2. d4')
          ? {'d7d5': 1}
          : await model(fen) ?? const {},
    ))!;
    // 1... e6 has one move in the French chapter and nothing after it.
    expect(found.coveredAt(after('1. e4 e6')), 0);
    expect(found.coveredAt(after('1. e4 c5')), 1);
    expect(found.coveredAt(after('1. e4 e5')), closeTo(0.8, 1e-9));
    expect(
      [for (final gap in found.gaps) (gap as MissingReply).san],
      ['d5', 'Nf6'],
    );
    expect(found.gaps.first.at, after('1. e4 e6 2. d4'));
    expect(found.book.answeredBy(after('1. e4 e6'))!.name, 'French');
  });

  /// Black splits after 1. d4 and always meets 1. e4 with 1... a6.
  Future<Map<String, double>?> queens(Fen fen) async => switch (fen.position) {
    final at when at == after('1. d4') => const {'d7d5': 1},
    final at when at == after('1. d4 d5 2. Nf3') => const {'g8f6': 1},
    final at when at == after('1. d4 d5 2. c4') => const {'e7e6': 1},
    _ => const {},
  };

  test('a gap another move of the player\'s own avoids is none, unless the '
      'open chapter plays both', () async {
    final open = white(['1. d4']);
    final both = ['1. d4 d5 2. Nf3', '1. d4 d5 2. c4 e6 3. Nc3'];
    final avoided = (await walked(
      open,
      others: {'Queens': white(both)},
      shares: queens,
    ))!;
    expect(avoided.gaps, isEmpty, reason: '2. c4 is answered');
    expect(avoided.covered, 1);
    // Standing after the other move, its gap is still there to be seen.
    expect(avoided.gapsFrom(after('1. d4 d5 2. Nf3')), hasLength(1));
    final written = (await walked(white(both), shares: queens))!;
    expect((written.gaps.single as MissingReply).san, 'Nf6');
    expect(written.covered, 0);
  });

  test('a line that comes to an answered position by another order of moves '
      'is no gap, and is walked once', () async {
    final asked = <String>[];
    final found = (await walked(
      white(['1. c4', '1. d4 d5 2. c4 e6 3. Nc3']),
      shares: (fen) async {
        asked.add(fen.position);
        return switch (fen.position) {
          final at when at == after('1. c4') => const {'e7e6': 1},
          final at when at == after('1. c4 e6 2. d4') => const {'d7d5': 1},
          final at when at == after('1. d4') => const {'d7d5': 1},
          final at when at == after('1. d4 d5 2. c4') => const {'e7e6': 1},
          _ => const {},
        };
      },
      others: {
        'English': white(['1. c4 e6 2. d4']),
      },
    ))!;
    expect(found.gaps, isEmpty);
    expect(asked, hasLength(asked.toSet().length));
  });

  test('a reply no line writes is no gap where a move of ours comes back '
      'into the book', () async {
    final found = (await walked(
      white(['1. e4 e5 2. Nf3']),
      // After 1. e4 Nc6 nothing is written; 2. Nf3 e5 3. Bb5 is, by 1... e5.
      others: {
        'Spanish': white(['1. Nf3 Nc6 2. e4 e5 3. Bb5']),
      },
      shares: (fen) async => fen.position == after('1. e4')
          ? {'e7e5': 0.5, 'b8c6': 0.3, 'c7c5': 0.2}
          : const {},
    ))!;
    expect(found.intoBook(after('1. e4 Nc6'))!.san, 'Nf3');
    expect(found.coveredAt(after('1. e4 Nc6')), 1);
    expect((found.gaps.single as MissingReply).san, 'c5');
    expect(found.intoBook(after('1. e4 c5')), isNull);
  });

  test('coverage is not said where the model left a position on the way '
      'unanswered', () async {
    final silent = (await walked(
      chapter,
      shares: (fen) async => fen.fullMove == 1 ? await model(fen) : null,
    ))!;
    expect(silent.positionsUnanswered, 1);
    expect(silent.coveredAt(after('1. e4 e5')), isNull);
    expect(silent.coveredAt(after('1. e4 c5')), 0);
    expect(silent.covered, isNull);
  });

  test('a reply under the floor is neither followed nor a gap', () async {
    final found = await walk(floor: 0.2);
    expect(found.gaps.map((gap) => gap.reach.toStringAsFixed(2)), [
      '0.40',
      '0.30',
    ]);
    expect(found.reachOf(after('1. e4 e5')), 0.5);
    expect(found.reachOf(after('1. e4 e6')), isNull);
  });

  test('a position the model cannot answer is counted, not a gap', () async {
    final found = await walked(
      chapter,
      floor: 0.01,
      shares: (fen) async => null,
    );
    expect(found!.gaps, isEmpty);
    expect(found.positionsAsked, 1);
    expect(found.positionsUnanswered, 1);
  });

  test('an overtaken walk answers nothing', () async {
    var calls = 0;
    final found = await walked(
      chapter,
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
      return walked(chapter, floor: 0.01, overtaken: () => ++seen > checks);
    }

    expect(await overtakenAfter(0), isNull);
    // Before the start, then after the model's answer to 1. e4.
    expect(await overtakenAfter(1), isNull);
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
    final found = (await walked(mate))!;
    expect(found.gaps, isEmpty);
    expect(found.covered, 1);
  });

  test('a line that comes round to where it was leaves nothing open '
      'there', () async {
    final found = (await walked(
      white(['1. Nf3 Nf6 2. Ng1 Ng8']),
      shares: (fen) async => switch (fen.position) {
        final at when at == after('1. Nf3') => const {'g8f6': 0.9, 'd7d5': 0.1},
        final at when at == after('1. Nf3 Nf6 2. Ng1') => const {'f6g8': 1},
        _ => const {},
      },
      floor: 0.05,
    ))!;
    expect((found.gaps.first as MissingReply).san, 'd5');
    expect(found.covered, lessThan(1));
    final only = (await walked(
      white(['1. Nf3 Nf6 2. Ng1 Ng8']),
      shares: (fen) async => fen.position == after('1. Nf3')
          ? const {'g8f6': 1}
          : const {'f6g8': 1},
    ))!;
    expect(only.gaps, isEmpty);
    expect(only.covered, 1);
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
