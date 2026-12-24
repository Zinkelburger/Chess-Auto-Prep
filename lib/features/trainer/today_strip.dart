import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/column_top.dart';
import '../../ui/list_row.dart';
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
      final (:words, :detail, :label, :run) = _now();
      return SummaryLine(
        height: rowExtent(context, columnTwoLineHeight),
        summary: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Tooltip(
              message: detail ?? words,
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
  /// of its own, outlined, and none while that one says Resume.
  Widget? _button(String label, VoidCallback? run) {
    const compact = ButtonStyle(visualDensity: VisualDensity.compact);
    if (!widget.training || trainer.state is TrainerEmpty) {
      return FilledButton(onPressed: run, style: compact, child: Text(label));
    }
    if (label == 'Resume') return null;
    return OutlinedButton(onPressed: run, style: compact, child: Text(label));
  }

  /// What there is to do now; [detail] is what the words leave out, on hover.
  ({String words, String? detail, String label, VoidCallback? run}) _now() {
    if (trainer.lesson?.suspended ?? false) {
      return (
        words: 'Training is paused',
        detail: null,
        label: 'Resume',
        run: widget.onResume,
      );
    }
    // The buttons would put this sitting away for another.
    final training = trainer.board.value != null;
    if (due.unreadable) {
      return (
        words: 'Training progress could not be read',
        detail: null,
        label: 'Review',
        run: training ? null : widget.onReview,
      );
    }
    final tomorrow = due.tomorrow ?? 0;
    return switch (due.inUse) {
      null => (words: 'Counting…', detail: null, label: 'Review', run: null),
      0 => (
        // None today, then: the room is for one of the two.
        words: tomorrow == 0 ? 'No lines due' : '$tomorrow due tomorrow',
        detail: tomorrow == 0 ? null : 'No lines due today',
        label: 'Learn',
        run: training || due.anyNew == false ? null : widget.onLearn,
      ),
      final lines => (
        words: lines == 1 ? '1 line due' : '$lines lines due',
        detail: null,
        label: 'Review',
        run: training ? null : widget.onReview,
      ),
    };
  }
}
