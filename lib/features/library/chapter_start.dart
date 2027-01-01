import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/fen.dart';
import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/chapter_heading.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/move_label.dart';
import '../../chess/pgn/tree_edit.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';

/// A place a chapter can start that is one press away, by the moves to it.
typedef StartChoice = ({String label, List<String> moves});

/// The moves from the initial position to the board's position in
/// [chapter], or null when there is no such line to offer: the board is at
/// the start, or the chapter starts from a position no move list reaches.
///
/// A chapter's own root is its `// Root:` line; a chapter that starts from a
/// bare `[FEN]` with no such line has a position but no moves to it, and a
/// new chapter made from there would have the same problem.
List<String>? rootMovesFromBoard(Chapter chapter, NodePath cursor) {
  final tree = chapter.tree;
  final toRoot = movesToRoot(readHeading(chapter.preamble), tree.rootFen);
  if (toRoot == null) return null;
  final moves = [...toRoot, for (final node in tree.lineTo(cursor)) node.san];
  return moves.isEmpty ? null : moves;
}

/// The moves of [moves] after the ones a chapter starting after [from] has
/// played already, numbered, `4.d4`; all of them where they do not go through
/// there, and empty for the same place.
String movesPast(List<String> from, List<String> moves) {
  final through =
      moves.length >= from.length &&
      from.indexed.every((move) => moves[move.$1] == move.$2);
  final tree = lineTree(Fen.initial, moves);
  return numberedMoves(
    tree
        .lineTo(tree.endOfLineFrom(const NodePath.root()))
        .skip(through ? from.length : 0),
  );
}

/// The last of [moves], numbered, as a chapter is called after it: `4. d4`.
String lastMove(List<String> moves) =>
    spacedNumbers(movesPast(moves.sublist(0, moves.length - 1), moves));

/// [words], numbered moves, with a space after each number, as a name has it.
String spacedNumbers(String words) => words.replaceAllMapped(
  RegExp(r'(\d\.+)(?=\S)'),
  (number) => '${number[1]} ',
);

/// Where a chapter starts: the moves to it, which can be typed, a press for
/// each of [choices], and a small board of the position they come to.
class ChapterStart extends StatefulWidget {
  const ChapterStart({
    super.key,
    required this.moves,
    required this.choices,
    required this.side,
    required this.onChanged,
    this.labelled = true,
  });

  /// Whether it says what it is, where the window it is in does not.
  final bool labelled;

  /// Where it starts out, and where it goes when its host changes them.
  final List<String> moves;
  final List<StartChoice> choices;

  /// Whose the chapter is, at the bottom of the board.
  final Side side;

  /// The moves asked for, or null while what is typed cannot all be played.
  final ValueChanged<List<String>?> onChanged;

  @override
  State<ChapterStart> createState() => _ChapterStartState();
}

class _ChapterStartState extends State<ChapterStart> {
  late final _text = TextEditingController(text: _written(widget.moves));
  List<String> _moves = const [];
  String? _stuckAt;

  @override
  void initState() {
    super.initState();
    _moves = widget.moves;
  }

  @override
  void didUpdateWidget(ChapterStart old) {
    super.didUpdateWidget(old);
    final moves = widget.moves;
    if (moves.join(' ') == old.moves.join(' ') ||
        moves.join(' ') == _moves.join(' ')) {
      return;
    }
    _moves = moves;
    _stuckAt = null;
    // The field is told after this frame: it may not change while building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _text.text = _written(_moves);
    });
  }

  static String _written(List<String> moves) => movesPast(const [], moves);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _typed(String words) {
    if (!mounted) return;
    final (:sans, :stuckAt) = readMoves(words);
    setState(() {
      _moves = sans;
      _stuckAt = stuckAt;
    });
    widget.onChanged(stuckAt == null ? sans : null);
  }

  void _pick(StartChoice choice) {
    _text.text = _written(choice.moves);
    _typed(_text.text);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final at = ChapterHeading(rootMoves: _moves).rootFen;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.labelled) ...[
                Text('Starting position', style: text.labelSmall),
                const SizedBox(height: Space.xs),
              ],
              if (widget.choices.length > 1) ...[
                Segments<String>(
                  segments: [
                    for (final choice in widget.choices)
                      ButtonSegment(
                        value: choice.label,
                        label: Text(choice.label),
                      ),
                  ],
                  selected: _stuckAt == null ? _chosen : null,
                  emptyAllowed: true,
                  onChanged: (label) =>
                      _pick(widget.choices.firstWhere((c) => c.label == label)),
                ),
                const SizedBox(height: Space.m),
              ],
              TextField(
                controller: _text,
                minLines: 2,
                maxLines: 4,
                style: monoText,
                decoration: InputDecoration(
                  labelText: 'After the moves',
                  errorText: switch (_stuckAt) {
                    final word? => '$word cannot be played there.',
                    null => null,
                  },
                ),
                onChanged: _typed,
              ),
            ],
          ),
        ),
        const SizedBox(width: Space.l),
        StaticChessboard(
          size: previewBoardSize,
          orientation: widget.side,
          fen: at.value,
          settings: BoardTheme.of(context).previewSettings,
        ),
      ],
    );
  }

  String? get _chosen {
    for (final (:label, :moves) in widget.choices) {
      if (moves.join(' ') == _moves.join(' ')) return label;
    }
    return null;
  }
}
