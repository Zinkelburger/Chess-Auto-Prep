import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/theme.dart';
import 'due_today.dart';
import 'trainer.dart';
import 'trainer_state.dart';

/// What there is to train today, over the list of repertoires: which opening
/// book is in use, how many of its lines are due, and the one button to
/// start.
class TodayStrip extends StatefulWidget {
  const TodayStrip({
    super.key,
    required this.due,
    required this.trainer,
    required this.training,
    required this.bookChip,
    required this.onReview,
    required this.onLearn,
    required this.onResume,
  });

  final DueToday due;
  final Trainer trainer;

  /// Whether Train is up beside it, with buttons of its own once it has
  /// lines: a paused lesson is resumed there, and the one here is no longer
  /// the way in.
  final bool training;
  final Widget bookChip;
  final VoidCallback onReview;
  final VoidCallback onLearn;

  /// Goes back to the sitting that is paused.
  final VoidCallback onResume;

  @override
  State<TodayStrip> createState() => _TodayStripState();
}

class _TodayStripState extends State<TodayStrip> {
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
      final (:words, :next, :label, :run) = _now();
      return Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            widget.bookChip,
            Row(
              children: [
                Expanded(child: _words(context, words, next)),
                const SizedBox(width: Space.s),
                if (!widget.training || trainer.state is TrainerEmpty)
                  FilledButton(onPressed: run, child: Text(label))
                else if (label == 'Resume')
                  // The room of the button, so nothing below it moves.
                  const Visibility(
                    visible: false,
                    maintainState: true,
                    maintainAnimation: true,
                    maintainSize: true,
                    child: OutlinedButton(onPressed: null, child: Text('')),
                  )
                else
                  OutlinedButton(onPressed: run, child: Text(label)),
              ],
            ),
          ],
        ),
      );
    },
  );

  /// What is due, and under it what comes next. The room of both is kept, so
  /// the list below does not move as one goes.
  Widget _words(BuildContext context, String words, String? next) =>
      ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: MediaQuery.textScalerOf(context).scale(twoLineRowHeight),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(words),
            if (next != null)
              Text(next, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      );

  ({String words, String? next, String label, VoidCallback? run}) _now() {
    if (trainer.lesson?.suspended ?? false) {
      return (
        words: 'Training is paused',
        next: null,
        label: 'Resume',
        run: widget.onResume,
      );
    }
    // The buttons would put this sitting away for another.
    final training = trainer.board.value != null;
    if (due.unreadable) {
      return (
        words: 'Training progress could not be read',
        next: null,
        label: 'Review',
        run: training ? null : widget.onReview,
      );
    }
    return switch (due.inUse) {
      null => (words: 'Counting…', next: null, label: 'Review', run: null),
      0 => (
        words: 'No lines due',
        next: switch (due.tomorrow ?? 0) {
          0 => null,
          final lines => '$lines tomorrow',
        },
        label: 'Learn',
        run: training || due.anyNew == false ? null : widget.onLearn,
      ),
      final lines => (
        words: lines == 1 ? '1 line due' : '$lines lines due',
        next: null,
        label: 'Review',
        run: training ? null : widget.onReview,
      ),
    };
  }
}
