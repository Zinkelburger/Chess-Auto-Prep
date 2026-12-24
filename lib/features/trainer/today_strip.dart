import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/column_top.dart';
import '../../ui/list_sizes.dart';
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

  /// The book the lines are counted in, under how many there are.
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
      final (:words, :label, :run) = _now();
      return SummaryLine(
        height: columnTwoLineHeight,
        summary: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Tooltip(
              message: words,
              child: Text(words, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            widget.bookChip,
          ],
        ),
        action: _button(label, run),
      );
    },
  );

  /// Filled, for it is the day's work; on Train, whose card has a filled one
  /// of its own, outlined, and gone while that one says Resume. Its room is
  /// kept then, so nothing beside it moves.
  Widget _button(String label, VoidCallback? run) {
    const compact = ButtonStyle(visualDensity: VisualDensity.compact);
    if (!widget.training || trainer.state is TrainerEmpty) {
      return FilledButton(onPressed: run, style: compact, child: Text(label));
    }
    final button = OutlinedButton(
      onPressed: run,
      style: compact,
      child: Text(label),
    );
    return Visibility(
      visible: label != 'Resume',
      maintainState: true,
      maintainAnimation: true,
      maintainSize: true,
      child: button,
    );
  }

  ({String words, String label, VoidCallback? run}) _now() {
    if (trainer.lesson?.suspended ?? false) {
      return (
        words: 'Training is paused',
        label: 'Resume',
        run: widget.onResume,
      );
    }
    // The buttons would put this sitting away for another.
    final training = trainer.board.value != null;
    if (due.unreadable) {
      return (
        words: 'Training progress could not be read',
        label: 'Review',
        run: training ? null : widget.onReview,
      );
    }
    return switch (due.inUse) {
      null => (words: 'Counting…', label: 'Review', run: null),
      0 => (
        words: 'No lines due',
        label: 'Learn',
        run: training ? null : widget.onLearn,
      ),
      final lines => (
        words: lines == 1 ? '1 line due' : '$lines lines due',
        label: 'Review',
        run: training ? null : widget.onReview,
      ),
    };
  }
}
