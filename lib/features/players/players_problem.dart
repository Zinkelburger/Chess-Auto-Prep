import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/problem_line.dart';
import '../../ui/theme.dart';
import 'players.dart';

/// A save or a read of the directory that failed, with what can be done
/// about it: a failed save is tried again or let go, and holds every later
/// save back until then; a failed read is read again. Notes that could not be
/// saved are said under it. Nothing while there is no problem.
class PlayersProblem extends StatelessWidget {
  const PlayersProblem(this.players, {super.key});

  final Players players;

  @override
  Widget build(BuildContext context) {
    final error = players.error;
    final notes = players.notes.problem;
    if (error == null && notes == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null) ..._problem(error),
        if (notes != null) ...[
          ProblemLine(notes),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: () => unawaited(players.notes.save()),
              child: const Text('Retry save'),
            ),
          ),
        ],
      ],
    );
  }

  List<Widget> _problem(String error) => [
    ProblemLine(error),
    // Under the words, since both do not fit beside them in a column.
    Wrap(
      spacing: Space.s,
      runSpacing: Space.xs,
      children: players.needsRetry
          ? [
              OutlinedButton(
                onPressed: players.busy ? null : players.retry,
                child: const Text('Retry save'),
              ),
              TextButton(
                onPressed: players.busy ? null : players.discardFailed,
                child: const Text('Discard failed edit and reload'),
              ),
            ]
          : [
              OutlinedButton(
                onPressed: players.busy ? null : players.load,
                child: const Text('Try again'),
              ),
            ],
    ),
  ];
}
