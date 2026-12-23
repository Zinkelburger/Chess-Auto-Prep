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

void main() {
  test('rows, notes and variations come in the order a book prints them', () {
    final blocks = MoveBlocks(readGame(nested).tree!);
    expect(
      [
        for (var i = 0; i < blocks.length; i++)
          (
            switch (blocks[i]) {
              MoveRow(:final moves) => moves.map((m) => m.san).join(' '),
              CommentBlock(:final comment) => comment,
            },
            blocks[i].depth,
            blocks.opensAt(i),
            blocks.closesAt(i),
          ),
      ],
      [
        ('e4', 0, 0, 0),
        ('d4', 1, 1, 0),
        ('Closed', 1, 0, 0),
        ('d5', 1, 0, 0),
        ('Nf6 c4', 2, 1, 1),
        ('c4', 1, 0, 1),
        ('c4', 1, 1, 1),
        ('e5', 0, 0, 0),
        ('Open', 0, 0, 0),
        ('Nf3', 0, 0, 0),
      ],
    );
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
      if (blocks[i] case CommentBlock(:final comment)) notes.add(comment);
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
