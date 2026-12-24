import 'package:chess_auto_prep/chess/pgn/comment_text.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_lexer.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_token.dart';
import 'package:chess_auto_prep/workspace/reading/move_blocks.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/gen/edit_gen.dart' show nodePaths;
import '../support/gen/game_cases.dart';
import '../support/props.dart';

/// A line in a line in a line, two lines side by side, and notes between.
const nested =
    '1. e4 (1. d4 {Closed} d5 (1... Nf6 2. c4) 2. c4) (1. c4) 1... e5 '
    '{Open} 2. Nf3 *';

/// What each block reads, a folded line in brackets, with how deep it is and
/// how many variations begin and end with it.
List<(String, int, int, int)> read(MoveBlocks blocks) => [
  for (var i = 0; i < blocks.length; i++)
    (
      switch (blocks[i]) {
        final MoveRow row => _words(row).join(' '),
        CommentBlock(:final comment) => comment,
      },
      blocks[i].depth,
      blocks.opensAt(i),
      blocks.closesAt(i),
    ),
];

Iterable<String> _words(MoveRow row) sync* {
  for (var at = -1; at < row.moves.length; at++) {
    if (at >= 0) yield row.moves[at].san;
    for (final aside in row.asides[at] ?? const <Aside>[]) {
      yield switch (aside) {
        NoteAside(:final comment) => comment,
        FoldAside(:final move) => '[${move.san}]',
      };
    }
  }
}

void main() {
  test('rows, notes and variations come in the order a book prints them: a '
      "side line's short note runs on with its moves", () {
    expect(read(MoveBlocks(readGame(nested).tree!)), [
      ('e4', 0, 0, 0),
      ('d4 Closed d5', 1, 1, 0),
      ('Nf6 c4', 2, 1, 1),
      ('c4', 1, 0, 1),
      ('c4', 1, 1, 1),
      ('e5', 0, 0, 0),
      ('Open', 0, 0, 0),
      ('Nf3', 0, 0, 0),
    ]);
  });

  test('a folded line is named beside the move it replaces, and the main '
      'line reads on past it', () {
    final tree = readGame(nested).tree!;
    final outer = MoveBlocks(tree, folded: (line) => line == NodePath.of([1]));
    expect(read(outer), [
      ('e4 [d4]', 0, 0, 0),
      ('c4', 1, 1, 1),
      ('e5', 0, 0, 0),
      ('Open', 0, 0, 0),
      ('Nf3', 0, 0, 0),
    ]);
    expect(outer.blockOf(NodePath.of([1, 0])), isNull);
    expect(outer.blockOf(NodePath.of([2])), 1);

    expect(read(MoveBlocks(tree, folded: (_) => true)), [
      ('e4 [d4] [c4] e5', 0, 0, 0),
      ('Open', 0, 0, 0),
      ('Nf3', 0, 0, 0),
    ]);
  });

  test('a long note, or one with a heading, stands on its own in a side line '
      'too', () {
    final long = List.filled(80, 'words').join(' ');
    for (final note in [long, '@@HeaderStart@@Plans@@HeaderEnd@@']) {
      final tree = readGame('1. e4 (1. d4 {$note} d5) *').tree!;
      expect(read(MoveBlocks(tree)), [
        ('e4', 0, 0, 0),
        ('d4', 1, 1, 0),
        (note, 1, 0, 0),
        ('d5', 1, 0, 1),
      ]);
    }
  });

  test('a block is found again when a line folds', () {
    final tree = readGame(nested).tree!;
    final open = MoveBlocks(tree);
    final folded = MoveBlocks(tree, folded: (_) => true);
    MoveBlock block(String words) =>
        open[read(open).indexWhere((block) => block.$1 == words)];
    expect(folded.placeOf(block('e4')), 0);
    expect(folded.placeOf(block('e5')), 0, reason: 'in the row it joined');
    expect(folded.placeOf(block('Open')), 1);
    expect(folded.placeOf(block('Nf6 c4')), isNull);
  });

  test('a game with no moves has no block, and no move is found in it', () {
    final blocks = MoveBlocks(readGame('*').tree!);
    expect(blocks.length, 0);
    expect(blocks.blockOf(NodePath.of([0])), isNull);
  });

  forAll(
    'every move is in one row, in the order the file writes them',
    gameCases,
    (c) {
      final game = buildGame(c);
      final blocks = MoveBlocks(game.tree);
      final shown = <NodePath>[];
      final spelled = <String>[];
      for (var i = 0; i < blocks.length; i++) {
        if (blocks[i] case final MoveRow row) {
          for (var move = 0; move < row.moves.length; move++) {
            final path = row.pathOf(move);
            expect(identical(game.tree.nodeAt(path), row.moves[move]), isTrue);
            expect(blocks.blockOf(path), i);
            if (shown.isNotEmpty) {
              expect(compareReading(shown.last, path), lessThan(0));
              expect(compareReading(path, shown.last), greaterThan(0));
            }
            shown.add(path);
            spelled.add(row.moves[move].spelling ?? row.moves[move].san);
          }
        }
      }
      expect(shown.toSet(), nodePaths(game.tree).toSet());
      expect(spelled, [
        for (final token in lexGame(game.text))
          if (token case SanToken(:final text)) text,
      ]);
      expect(blocks.blockOf(const NodePath.root()), isNull);
      expect(blocks.blockOf(NodePath.of(List.filled(400, 0))), isNull);
    },
  );

  forAll('every note is shown, and every variation ends', gameCases, (c) {
    final tree = buildGame(c).tree;
    final blocks = MoveBlocks(tree);
    var depth = 0;
    final notes = <String>[];
    for (var i = 0; i < blocks.length; i++) {
      depth += blocks.opensAt(i);
      expect(blocks[i].depth, depth);
      depth -= blocks.closesAt(i);
      switch (blocks[i]) {
        case CommentBlock(:final comment):
          notes.add(comment);
        case MoveRow(:final asides):
          notes.addAll(
            asides.values
                .expand((asides) => asides)
                .whereType<NoteAside>()
                .map((note) => note.comment),
          );
      }
    }
    expect(depth, 0);
    bool shows(String? note) => displayComment(note ?? '').isNotEmpty;
    expect(
      notes..sort(),
      [
        if (shows(tree.rootComment)) tree.rootComment!,
        for (final path in nodePaths(tree)) ...[
          if (shows(tree.nodeAt(path)!.startingComment))
            tree.nodeAt(path)!.startingComment!,
          if (shows(tree.nodeAt(path)!.comment)) tree.nodeAt(path)!.comment!,
        ],
      ]..sort(),
    );
  });
}
