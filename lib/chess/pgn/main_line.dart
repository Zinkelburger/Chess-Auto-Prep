import 'dart:typed_data';

import '../fen.dart';
import '../game_shape.dart';
import '../move_sequence.dart';
import 'game_tree.dart';
import 'pgn_reader.dart';

/// What a search of a collection reads of one game: its main line's moves,
/// the positions it goes through and how its material changed.
///
/// A game's tree holds the text of every position in it, which comes to
/// some forty times the size of the file. This is a small part of that, so
/// a collection of a hundred thousand games can be searched and indexed
/// without its trees being held.
final class MainLine {
  const MainLine._({
    required this.sans,
    required this.ucis,
    required this.positions,
    required this.shape,
    required this.terminator,
  });

  /// The main line of [tree], which is null for a game nothing could read,
  /// ended by the marker [terminator].
  factory MainLine.of(GameTree? tree, {required String? terminator}) {
    if (tree == null) return none;
    final line = tree.mainLine.toList(growable: false);
    final positions = Int64List(line.length + 1);
    positions[0] = positionKey(tree.rootFen);
    for (final (ply, node) in line.indexed) {
      positions[ply + 1] = positionKey(node.fen);
    }
    return MainLine._(
      sans: [for (final node in line) _sans[node.san] ??= normalSan(node.san)],
      ucis: [for (final node in line) node.uci],
      positions: positions,
      shape: mainLineShape(tree),
      terminator: terminator,
    );
  }

  /// The main line of the game [text], as [readGame] reads it.
  factory MainLine.read(String text) {
    final read = readGame(text);
    return MainLine.of(read.tree, terminator: read.terminator);
  }

  /// What a game nothing could read has.
  static final none = MainLine._(
    sans: const [],
    ucis: const [],
    positions: Int64List(0),
    shape: null,
    terminator: null,
  );

  /// Each move as a move rule compares it ([normalSan]).
  final List<String> sans;
  final List<String> ucis;

  /// The [positionKey] of the position the game starts from and of the one
  /// after each move; empty for a game nothing could read.
  final Int64List positions;

  final GameShape? shape;

  /// The marker the moves ended with, or null.
  final String? terminator;
}

/// Each SAN met so far as a rule compares it: the same few thousand moves
/// come up in every game.
final _sans = <String, String>{};

/// [tree]'s main line as the filter compares moves; empty for a game that
/// could not be read.
List<String> mainLineSans(GameTree? tree) => [
  for (final node in tree?.mainLine ?? const <MoveNode>[]) normalSan(node.san),
];

/// [tree]'s main line as the material and castling rules read it; null for
/// a game that could not be read.
GameShape? mainLineShape(GameTree? tree) {
  if (tree == null) return null;
  final line = tree.mainLine.toList(growable: false);
  final setUp = tree.rootFen != Fen.initial;
  return GameShape.ofMoves(
    line.map((node) => node.san),
    (index) => line[index].fen.value,
    startBoard: setUp ? tree.rootFen.value : null,
    blackFirst: setUp && tree.rootFen.value.contains(' b '),
  );
}
