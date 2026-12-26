import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/column_top.dart';
import '../../ui/problem_line.dart';
import '../../ui/theme.dart';
import 'due_today.dart';
import 'trainer.dart';
import 'trainer_state.dart';

/// What there is to train today, as one button at the end of the list's top
/// line: `Review 2` while lines of the opening book in use are due, `Learn`
/// while it has new ones, `Resume` while a lesson is paused. With nothing to
/// do, and beside Train with its own ways in, it is not there.
class TodayButton extends StatefulWidget {
  const TodayButton({
    super.key,
    required this.due,
    required this.trainer,
    required this.training,
    required this.onReview,
    required this.onLearn,
    required this.onResume,
  });

  final DueToday due;
  final Trainer trainer;

  /// Whether Train is up beside it, with buttons of its own unless it has no
  /// lines: one card's worth is enough.
  final bool training;

  final VoidCallback onReview;
  final VoidCallback onLearn;

  /// Goes back to the sitting that is paused.
  final VoidCallback onResume;

  @override
  State<TodayButton> createState() => _TodayButtonState();
}

class _TodayButtonState extends State<TodayButton> {
  /// The window may be returned to on another day.
  late final AppLifecycleListener _window;

  DueToday get due => widget.due;
  Trainer get trainer => widget.trainer;

  @override
  void initState() {
    super.initState();
    _window = AppLifecycleListener(onResume: () => unawaited(due.refresh()));
  }

  @override
  void dispose() {
    _window.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([due, trainer]),
    builder: (context, _) {
      final now = _now();
      if (now == null) return const SizedBox.shrink();
      return ColumnAction(
        label: now.label,
        short: now.short,
        tooltip: now.more,
        onPressed: now.run,
      );
    },
  );

  /// What there is to do now, or null; `more` is what the label has no room
  /// to say.
  ({String label, String? short, String more, VoidCallback run})? _now() {
    if (widget.training && trainer.state is! TrainerEmpty) return null;
    if (trainer.lesson?.suspended ?? false) {
      return (
        label: 'Resume',
        short: null,
        more: 'Go on with the paused lesson',
        run: widget.onResume,
      );
    }
    // Another would put the sitting on the board away.
    if (trainer.board.value != null || due.unreadable) return null;
    final book = due.bookName;
    return switch (due.inUse) {
      null => null,
      0 when due.anyNew != true => null,
      0 => (
        label: 'Learn',
        short: null,
        more: [
          book == null ? 'Learn new lines' : 'Learn new lines of $book',
          if (due.tomorrow case final next? when next > 0)
            'None due today, $next tomorrow',
        ].join('\n'),
        run: widget.onLearn,
      ),
      final lines => (
        label: 'Review $lines',
        short: 'Review',
        more: [
          'Review the ${lines == 1 ? 'line' : '$lines lines'} due',
          if (book != null) 'in $book',
        ].join(' '),
        run: widget.onReview,
      ),
    };
  }
}

/// Said over the list while the training files cannot be read, so that no
/// button is not taken for nothing due.
class TodayProblem extends StatelessWidget {
  const TodayProblem({super.key, required this.due});

  final DueToday due;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: due,
    builder: (context, _) => due.unreadable
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: ProblemLine(
              'Training progress could not be read',
              action: OutlinedButton(
                onPressed: () => unawaited(due.refresh()),
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                child: const Text('Try again'),
              ),
            ),
          )
        : const SizedBox.shrink(),
  );
}
