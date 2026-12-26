import 'package:flutter/material.dart';

import '../../chess/pgn/move_label.dart';
import '../../ui/list_row.dart';
import '../../ui/move_notation.dart';
import '../../ui/theme.dart';
import 'lesson.dart';
import 'recap.dart';
import 'trainer.dart';
import 'trainer_words.dart';
import 'training_queues.dart';
import 'training_selection.dart';

/// The sitting is over: what it came to, the moves missed, each a click to
/// its place on the board, what is due next, and the ways on.
class RecapView extends StatelessWidget {
  const RecapView({super.key, required this.lesson, required this.trainer});

  final Lesson lesson;
  final Trainer trainer;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final queues = trainer.queues;
    final misses = lesson.recap.misses;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(sittingOver(lesson.kind), style: text.titleMedium),
        const SizedBox(height: Space.s),
        Text(recapWords(lesson.recap)),
        const SizedBox(height: Space.xs),
        Text(
          dueNext(due: queues.scopeDue, next: queues.next, where: _where()),
          style: text.bodySmall,
        ),
        const SizedBox(height: Space.l),
        Expanded(
          child: ListView(
            children: [
              if (misses.isNotEmpty) ...[
                Text('Missed moves', style: text.labelSmall),
                const SizedBox(height: Space.xs),
              ],
              for (final missed in misses)
                _MissedRow(
                  missed: missed,
                  selected: missed == lesson.looking,
                  onLook: () => lesson.look(missed),
                ),
            ],
          ),
        ),
        const SizedBox(height: Space.s),
        Wrap(spacing: Space.s, runSpacing: Space.s, children: _ways()),
        const SizedBox(height: Space.s),
      ],
    );
  }

  /// The part of the training the counts are of, unless it is all of it.
  String? _where() {
    final selection = trainer.selection;
    if (!selection.active) {
      return trainer.wholeStudy ? 'in this study' : 'in this chapter';
    }
    return switch (selection.scope) {
      TrainScope.chapter => 'in this chapter',
      TrainScope.repertoire => 'in this repertoire',
      TrainScope.book => null,
    };
  }

  /// More to review comes first while lines are due; else the day is done, and
  /// learning more is there for who wants it.
  List<Widget> _ways() {
    final TrainingQueues(:reviewCount, :learnCount, :scopeDue) = trainer.queues;
    final due = scopeDue > 0 && reviewCount > 0;
    final review = reviewLabel(trainer.queues);
    Widget way(String label, VoidCallback go, {bool first = false}) => first
        ? FilledButton(onPressed: go, child: Text(label))
        : OutlinedButton(onPressed: go, child: Text(label));
    return [
      if (due) way(review, trainer.review, first: true),
      way('Back to lines', trainer.leave, first: !due),
      if (!due && reviewCount > 0) way(review, trainer.review),
      if (learnCount > 0) way('Learn $learnCount', trainer.learn),
    ];
  }
}

class _MissedRow extends StatelessWidget {
  const _MissedRow({
    required this.missed,
    required this.selected,
    required this.onLook,
  });

  final MissedMove missed;
  final bool selected;
  final VoidCallback onLook;

  @override
  Widget build(BuildContext context) {
    final (:line, :ply, :played) = missed;
    final book = numberedMoves([line.moves[ply]]);
    final you = played == null ? 'Hint' : 'You: ${numberedMoves([played])}';
    return ListRow(
      height: twoLineRowHeight,
      selected: selected,
      onTap: onLook,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            displaySan(context, 'Book: $book  ·  $you'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            line.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
