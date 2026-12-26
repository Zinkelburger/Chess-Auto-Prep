import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/column_top.dart';
import '../../ui/problem_line.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import 'my_games.dart';
import 'my_games_block.dart';
import 'my_games_part.dart';
import 'puzzle_trainer.dart';
import 'tactics_set.dart';

/// The My games column: one line with its name, the download, its `⋯` and
/// the puzzles as one button, and under one switch what is listed: the games,
/// the places they left the book, or the puzzles.
///
/// What stands over the switch stays put whichever part is up, so the way
/// into the puzzles is there from the games too.
class MyGamesPanel extends StatefulWidget {
  const MyGamesPanel({
    super.key,
    required this.games,
    required this.set,
    required this.trainer,
    required this.shown,
    required this.onPart,
    required this.onPlay,
    this.tools = const [],
    required this.child,
  });

  final MyGames games;
  final TacticsSet set;
  final PuzzleTrainer trainer;
  final MyGamesPart shown;
  final ValueChanged<MyGamesPart> onPart;

  /// Starts a sitting, goes on with the one waiting, or brings the puzzle
  /// on the board into view.
  final VoidCallback onPlay;

  /// Menu rows for the book the games are read against: to switch or edit.
  final List<Widget> tools;

  /// What [shown] lists.
  final Widget child;

  @override
  State<MyGamesPanel> createState() => _MyGamesPanelState();
}

class _MyGamesPanelState extends State<MyGamesPanel> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.set.load());
  }

  @override
  void didUpdateWidget(MyGamesPanel old) {
    super.didUpdateWidget(old);
    if (old.set != widget.set) unawaited(widget.set.load());
  }

  /// With no username and no puzzles there is one thing to do, and it is
  /// said once: nothing to switch between yet.
  bool get _bare =>
      widget.games.accounts.isEmpty && widget.set.state is SetMissing;

  bool get _toPlay =>
      widget.set.puzzles.isNotEmpty || widget.trainer.run != null;

  /// The puzzles as one button: `Play 12`, or the way back to the sitting
  /// under way. Not there with none to play: their own part says why.
  Widget? _play() {
    final trainer = widget.trainer;
    final ready = widget.set.toPlay.length;
    if (trainer.run == null && ready == 0) return null;
    final (label, short) = trainer.up != null
        ? ('Show', null)
        : trainer.run != null
        ? ('Resume', null)
        : ('Play $ready', 'Play');
    return ColumnAction(
      label: label,
      short: short,
      tooltip: playLabel(trainer, ready: ready),
      onPressed: widget.onPlay,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.games, widget.set, widget.trainer]),
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MyGamesBlock(
          games: widget.games,
          primary: !_toPlay,
          tools: widget.tools,
          action: _play(),
        ),
        // Their own part says it in place of the list.
        if (widget.set.state is SetUnreadable &&
            widget.shown != MyGamesPart.puzzles)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: ProblemLine(
              'Could not read the puzzles',
              action: OutlinedButton(
                onPressed: () => unawaited(widget.set.load()),
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                child: const Text('Try again'),
              ),
            ),
          ),
        if (!_bare)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, 0),
            child: Segments<MyGamesPart>(
              segments: [
                for (final part in MyGamesPart.values)
                  ButtonSegment(value: part, label: Text(part.label)),
              ],
              selected: widget.shown,
              narrow: true,
              onChanged: widget.onPart,
            ),
          ),
        Expanded(child: widget.child),
      ],
    ),
  );
}

/// What playing the puzzles is called in the Actions menu, and on hover over
/// the column's button.
String playLabel(PuzzleTrainer trainer, {required int ready}) =>
    trainer.up != null
    ? 'Show puzzle'
    : trainer.run != null
    ? 'Resume puzzles'
    : ready == 1
    ? 'Play 1 puzzle'
    : 'Play $ready puzzles';
