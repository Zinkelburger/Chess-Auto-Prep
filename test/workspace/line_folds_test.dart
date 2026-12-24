import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:chess_auto_prep/workspace/reading/line_folds.dart';
import 'package:flutter_test/flutter_test.dart';

/// A file may write one move twice as two variations.
const _twins = '1. e4 (1. d4 d5) (1. d4 Nf6) (1. c4 e5 (1... c5 2. Nc3)) e5 *';

void main() {
  Object document = 'one';
  var tree = readGame(_twins).tree!;
  var cursor = const NodePath.root();
  LineFolds folds() {
    document = 'one';
    tree = readGame(_twins).tree!;
    cursor = const NodePath.root();
    final folds = LineFolds(() => document, () => tree, () => cursor);
    addTearDown(folds.dispose);
    return folds;
  }

  test('each line folds alone, a move written twice too', () {
    final lines = folds()..turn(NodePath.of([2]));
    expect(
      [
        for (final line in [1, 2, 3]) lines.isFolded(NodePath.of([line])),
      ],
      [false, true, false],
    );
    lines.turn(NodePath.of([2]));
    expect(lines.isFolded(NodePath.of([2])), isFalse);
  });

  test('the way to a move opens, and no other line', () {
    final lines = folds()..turnAll(folded: true);
    expect(lines.allFolded, isTrue);
    lines.openTo(NodePath.of([3, 1, 0]));
    expect(lines.isFolded(NodePath.of([3])), isFalse);
    expect(lines.isFolded(NodePath.of([3, 1])), isFalse);
    expect(lines.isFolded(NodePath.of([1])), isTrue);
    expect(lines.allFolded, isFalse);

    var told = 0;
    lines
      ..addListener(() => told++)
      ..openTo(NodePath.of([3, 1]));
    expect(told, 0, reason: 'nothing was folded');
  });

  test('what is folded in one document is kept for it', () {
    final lines = folds()..turn(NodePath.of([1]));
    document = 'two';
    expect(lines.isFolded(NodePath.of([1])), isFalse);
    document = 'one';
    expect(lines.isFolded(NodePath.of([1])), isTrue);
  });

  test('a document too long to read through starts folded, open to where '
      'the cursor is; an annotated game starts open', () {
    String game(int words) {
      final note = List.filled(words, 'words').join(' ');
      return '1. e4 (1. d4 {$note} d5 (1... Nf6)) (1. c4) e5 *';
    }

    expect(longSideLines(readGame(game(1000)).tree!), isFalse);
    expect(longSideLines(readGame(game(4000)).tree!), isTrue);
    expect(
      longSideLines(readGame('1. e4 {${'word ' * 9000}} (1. d4) e5 *').tree!),
      isFalse,
      reason: "the main line's own notes bury nothing",
    );

    final lines = folds();
    tree = readGame(game(4000)).tree!;
    cursor = NodePath.of([1, 1]);
    expect(lines.isFolded(NodePath.of([1])), isFalse);
    expect(lines.isFolded(NodePath.of([1, 1])), isFalse);
    expect(lines.isFolded(NodePath.of([2])), isTrue);
  });
}
