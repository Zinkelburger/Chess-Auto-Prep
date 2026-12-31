import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/finds.dart';
import 'package:chess_auto_prep/storage/finds_store.dart';
import 'package:chess_auto_prep/workspace/search/find_tree.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

void main() {
  var id = 0;

  /// A trap whose blunder is the last move of [line].
  KeptFind trap(String line, {Side side = Side.white, Fen? root}) {
    final sans = line.split(' ');
    return KeptFind(
      id: id++,
      find: Find(
        kind: FindKind.trap,
        sans: sans,
        ply: sans.length,
        keyPly: sans.length - 1,
        fen: Fen('$line w - - 0 1'),
        evalCp: 100,
        lossCp: 200,
        share: 0.3,
        reach: 0.5,
        worth: 1,
      ),
      side: side,
      rootFen: root ?? Fen.initial,
      elo: 1800,
      foundAt: DateTime(2026),
    );
  }

  /// The rows as they read, a heading with its count and, folded, a `+`.
  List<String> read(List<KeptFind> finds, {Set<String> closed = const {}}) => [
    for (final row in findTree(finds, closed: closed))
      '${'  ' * row.depth}${switch (row) {
        FindHeading(:final moves, :final count, :final open) => '$moves ($count)${open ? '' : ' +'}',
        FindEntry(:final kept) => kept.find.sans.last,
      }}',
  ];

  test('moves lines share stand once over them, and a few are not told apart '
      'any further', () {
    expect(
      read([trap('e4 e5 Nf3 Nc6'), trap('e4 e5 Nf3 d6'), trap('e4 e5 d4 f6')]),
      ['1.e4 e5 (3)', '  Nc6', '  d6', '  f6'],
    );
  });

  test('more part at the move they part at, in the order given; one alone '
      'needs no heading', () {
    final many = [
      trap('e4 c5 Nf3 d6'),
      trap('e4 e5 Nf3 Nc6'),
      trap('e4 c5 Nf3 e6 d4 a6'),
      trap('e4 c5 Nf3 e6 d4 b6'),
      trap('e4 f6'),
    ];
    expect(read(many), [
      '1.e4 (5)',
      '  1…c5 2.Nf3 (3)',
      '    d6',
      '    a6',
      '    b6',
      '  Nc6',
      '  f6',
    ]);
    final headings = [...findTree(many).whereType<FindHeading>()];
    expect(read(many, closed: {headings.last.id}), [
      '1.e4 (5)',
      '  1…c5 2.Nf3 (3) +',
      '  Nc6',
      '  f6',
    ]);
    expect(read(many, closed: {headings.first.id}), ['1.e4 (5) +']);
  });

  test('lines for the other side or from another start share nothing', () {
    const later = Fen(
      'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
    );
    expect(
      read([
        trap('e4 e5 f4 exf4'),
        trap('e4 e5 f4 d6'),
        trap('e4 e5 f4 d5', side: Side.black),
        trap('e5 Nf3 f6', root: later),
        trap('e5 Nf3 Qf6', root: later),
      ]),
      [
        '1.e4 e5 2.f4 (2)',
        '  exf4',
        '  d6',
        'd5',
        '1…e5 2.Nf3 (2)',
        '  f6',
        '  Qf6',
      ],
    );
  });

  test('a mistake stands beside the lines that go on after it', () {
    expect(
      read([
        trap('e4 f6'),
        trap('e4 f6 d4 g5'),
        trap('e4 f6 d4 h5'),
        trap('e4 f6 d4 a5'),
        trap('e4 f6 d4 b5'),
        trap('e4 f6 d4 c5'),
      ]),
      [
        '1.e4 (6)',
        '  f6',
        '  1…f6 2.d4 (5)',
        for (final san in ['g5', 'h5', 'a5', 'b5', 'c5']) '    $san',
      ],
    );
  });

  test('a deep outline stops at three headings', () {
    final deep = [
      for (final a in ['a', 'b'])
        for (final b in ['c', 'd'])
          for (final c in ['e', 'f'])
            for (final d in ['g', 'h', 'i', 'j', 'k']) trap('x $a $b $c $d'),
    ];
    final rows = findTree(deep);
    expect(rows.map((row) => row.depth).reduce((a, b) => a > b ? a : b), 3);
    expect(rows.whereType<FindEntry>(), hasLength(40));
  });
}
