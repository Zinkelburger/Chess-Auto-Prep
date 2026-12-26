import 'package:flutter/material.dart';

import '../../chess/pgn/move_label.dart';
import '../../chess/tactics/puzzle.dart';
import '../../chess/tactics/source_game.dart';
import '../../ui/app_icons.dart';
import '../../ui/list_message.dart';
import '../../ui/pane_header.dart';
import '../../ui/theme.dart';
import 'puzzle_trainer.dart';
import 'source_games.dart';

/// The Game tab while a puzzle is on the board: who played the game it came
/// from and how it went, the review's counts for it, and its moves with the
/// one the puzzle is about marked and scrolled to.
///
/// The board belongs to the puzzle, so the moves are read here, not played.
/// While the answer is hidden the game goes no further than the move the
/// puzzle is about, and how it ended is not said: what came of it is part of
/// the answer. After that the
/// rest shows, with the answer's own moves under it, and a move clicked or
/// `Open the game` opens the game itself.
class SourceGamePane extends StatelessWidget {
  const SourceGamePane({
    super.key,
    required this.sources,
    required this.trainer,
    required this.onOpen,
    this.answer,
  });

  final SourceGames sources;
  final PuzzleTrainer trainer;

  /// Opens the puzzle's game, [ply] moves in, or at the puzzle.
  final void Function(Puzzle puzzle, {int? ply}) onOpen;

  /// The answer's moves, for once they may be read.
  final Widget? answer;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([sources, trainer]),
    builder: (context, _) {
      final up = trainer.up;
      final finished = up?.finished ?? false;
      final answer = this.answer;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 3,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                readingCardInset,
                Space.m,
                readingCardInset,
                Space.s,
              ),
              child: switch (sources.view) {
                _ when up == null => const _Words(
                  'Play a puzzle to see its game.',
                ),
                NoPuzzleUp() || SourceReading() => const SizedBox.shrink(),
                NoSourceGame() => const _Words('This puzzle has no game.'),
                SourceShown(:final puzzle, :final game, :final counts) =>
                  _Shown(
                    puzzle: puzzle,
                    game: game,
                    counts: counts?.words,
                    finished: finished,
                    onOpen: ({ply}) => onOpen(puzzle, ply: ply),
                  ),
              },
            ),
          ),
          if (finished && answer != null) ...[
            const Divider(height: 1),
            const SectionLabel('Answer'),
            Expanded(child: answer),
          ],
        ],
      );
    },
  );
}

class _Shown extends StatelessWidget {
  const _Shown({
    required this.puzzle,
    required this.game,
    required this.counts,
    required this.finished,
    required this.onOpen,
  });

  final Puzzle puzzle;
  final PuzzleGame game;
  final String? counts;

  /// Whether the answer is on view, and so the rest of the game too.
  final bool finished;
  final void Function({int? ply}) onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_players(game), style: text.titleMedium),
        Text(
          [if (finished) game.tag('Result'), game.tag('Date')]
              .where((w) => w.isNotEmpty && w != '*' && w != '????.??.??')
              .join(' · '),
          style: text.bodySmall,
        ),
        if (counts case final counts?) Text(counts, style: text.bodySmall),
        const SizedBox(height: Space.s),
        Expanded(
          child: _Moves(
            game: game,
            kind: puzzle.kind,
            shown: finished ? game.moves.length : _upToPuzzle,
            onOpen: finished ? (ply) => onOpen(ply: ply) : null,
          ),
        ),
        const SizedBox(height: Space.s),
        if (finished)
          Align(
            alignment: Alignment.centerLeft,
            child: OpenGameButton(onPressed: onOpen),
          )
        else
          Text('The rest shows with the answer.', style: text.bodySmall),
      ],
    );
  }

  /// The moves up to the one the puzzle is about; none of a game that never
  /// comes to the puzzle, whose moves could be the answer.
  int get _upToPuzzle => switch (game.mistake) {
    final mistake? => mistake + 1,
    null => 0,
  };

  /// `Rival (2105) – Me (2080)`.
  static String _players(PuzzleGame game) {
    String side(String colour) {
      final name = game.tag(colour);
      final elo = game.tag('${colour}Elo');
      return elo.isEmpty ? name : '$name ($elo)';
    }

    return '${side('White')} – ${side('Black')}';
  }
}

/// The game's moves as a book prints them, each one a link; the move the
/// puzzle is about in bold with its mark, brought into view when it comes.
class _Moves extends StatefulWidget {
  const _Moves({
    required this.game,
    required this.kind,
    required this.shown,
    required this.onOpen,
  });

  final PuzzleGame game;
  final MistakeKind kind;

  /// How many of the game's moves may be read.
  final int shown;

  /// Opens the game after a move clicked; null while they are not links.
  final ValueChanged<int>? onOpen;

  @override
  State<_Moves> createState() => _MovesState();
}

class _MovesState extends State<_Moves> {
  final _mistake = GlobalKey();

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(_Moves old) {
    super.didUpdateWidget(old);
    if (!identical(old.game, widget.game) || old.shown != widget.shown) {
      _reveal();
    }
  }

  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final target = _mistake.currentContext;
    if (!mounted || target == null) return;
    Scrollable.ensureVisible(target, alignment: 0.3);
  });

  @override
  Widget build(BuildContext context) {
    final moves = widget.game.moves;
    final mistake = widget.game.mistake;
    return SingleChildScrollView(
      child: Wrap(
        children: [
          for (final (ply, move) in moves.take(widget.shown).indexed)
            InkWell(
              key: ply == mistake ? _mistake : null,
              onTap: switch (widget.onOpen) {
                final open? => () => open(ply + 1),
                null => null,
              },
              child: Padding(
                padding: moveTokenPadding,
                child: _move(
                  moveNumberLabel(move, startsLine: ply == 0),
                  move.san,
                  marked: ply == mistake,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// A move as the reading card sets one: its number a step quieter, and
  /// the puzzle's move in bold with its mark in the review's colour.
  Widget _move(String number, String san, {required bool marked}) {
    final glyph = widget.kind.glyph;
    return Text.rich(
      TextSpan(
        children: [
          if (number.isNotEmpty)
            TextSpan(
              text: '$number ',
              style: const TextStyle(color: readingNumberColor),
            ),
          TextSpan(text: san),
          if (marked)
            TextSpan(
              text: glyph,
              style: TextStyle(color: mistakeColor(glyph)),
            ),
        ],
      ),
      style: marked
          ? readingMoveText.copyWith(fontWeight: FontWeight.w700)
          : readingMoveText,
    );
  }
}

/// The way from a solved puzzle to the game it came from, wherever it is
/// offered.
class OpenGameButton extends StatelessWidget {
  const OpenGameButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Open the game at the puzzle; the puzzles wait where they are',
    child: OutlinedButton.icon(
      onPressed: onPressed,
      icon: const Icon(AppIcons.openElsewhere, size: IconSize.action),
      label: const Text('Open the game'),
    ),
  );
}

/// What the Book and Review tabs say while a puzzle is on the board:
/// both are about a game, and the puzzle's own is one click away once the
/// answer may be read.
class PuzzleHasNo extends StatelessWidget {
  const PuzzleHasNo({
    super.key,
    required this.trainer,
    required this.doing,
    required this.onOpen,
  });

  final PuzzleTrainer trainer;

  /// What opening the game is for: `compare it with your book`.
  final String doing;
  final ValueChanged<Puzzle> onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: trainer,
    builder: (context, _) => switch (trainer.up) {
      final up? when up.finished && up.puzzle.gameId.isNotEmpty => ListMessage(
        'Open the game to $doing.',
        action: OpenGameButton(onPressed: () => onOpen(up.puzzle)),
      ),
      final up? when up.finished => const ListMessage(
        'This puzzle has no game.',
      ),
      _? => const ListMessage('Hidden while the puzzle is up.'),
      null => const ListMessage('Open one of your games from the list.'),
    },
  );
}

class _Words extends StatelessWidget {
  const _Words(this.words);

  final String words;

  @override
  Widget build(BuildContext context) =>
      Text(words, style: Theme.of(context).textTheme.bodyMedium);
}
