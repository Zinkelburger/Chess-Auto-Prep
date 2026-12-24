import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/app_icons.dart';
import '../../ui/pane_header.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import 'my_games.dart';
import 'my_games_block.dart';
import 'my_games_part.dart';
import 'puzzle_trainer.dart';
import 'tactics_set.dart';

/// The My games column: whose games these are and the download, the one
/// filled button — the puzzles that are ready — and under one switch what
/// is listed: the games, the places they left the book, or the puzzles.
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
    required this.child,
    this.trailing,
  });

  final MyGames games;
  final TacticsSet set;
  final PuzzleTrainer trainer;
  final MyGamesPart shown;
  final ValueChanged<MyGamesPart> onPart;

  /// Starts a sitting, goes on with the one waiting, or brings the puzzle
  /// on the board into view.
  final VoidCallback onPlay;

  /// What [shown] lists.
  final Widget child;

  /// What sits in the toolbar's corner: the host's toggle for the pane.
  final Widget? trailing;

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

  /// Whether the card says what is next: a puzzle, or how a sitting went.
  bool get _cardLeads =>
      widget.trainer.up != null ||
      widget.trainer.recap != null && widget.shown == MyGamesPart.puzzles;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.games, widget.set, widget.trainer]),
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PaneHeader('My games', trailing: widget.trailing),
        // With puzzles to play, Play is the column's one filled button.
        MyGamesBlock(games: widget.games, primary: !_toPlay),
        if (_toPlay)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: _PlayButton(
              ready: widget.set.toPlay.length,
              filled: !_cardLeads,
              trainer: widget.trainer,
              onPlay: widget.onPlay,
            ),
          ),
        if (!_bare)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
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

/// The puzzles as one button: how many are ready, or the way back to the
/// sitting under way.
class _PlayButton extends StatelessWidget {
  const _PlayButton({
    required this.ready,
    required this.filled,
    required this.trainer,
    required this.onPlay,
  });

  final int ready;
  final bool filled;
  final PuzzleTrainer trainer;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final onPressed = ready == 0 && trainer.run == null ? null : onPlay;
    const icon = Icon(AppIcons.run, size: IconSize.action);
    final label = Text(playLabel(trainer, ready: ready));
    return filled
        ? FilledButton.icon(onPressed: onPressed, icon: icon, label: label)
        : OutlinedButton.icon(onPressed: onPressed, icon: icon, label: label);
  }
}

/// What the button that plays the puzzles says, in the column and in the
/// Actions menu.
String playLabel(PuzzleTrainer trainer, {required int ready}) =>
    trainer.up != null
    ? 'Show puzzle'
    : trainer.run != null
    ? 'Resume puzzles'
    : ready == 1
    ? 'Play 1 puzzle'
    : 'Play $ready puzzles';
