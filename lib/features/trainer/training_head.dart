import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/training/line_order.dart';
import '../../chess/training/sitting.dart';
import '../../ui/app_icons.dart';
import '../../ui/list_sizes.dart';
import '../../ui/row_actions.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import 'study_training_controls.dart';
import 'trainer.dart';
import 'trainer_state.dart';
import 'trainer_words.dart';
import 'training_marks.dart';
import 'training_queues.dart';
import 'training_selection.dart';

/// What is trained, at the top of Train between sittings: the scope with the
/// `⋯` for everything seldom done to it, and its name. It stands in the same
/// place while the lines are read and when there are none, so nothing under
/// it moves as they come.
class TrainingHead extends StatelessWidget {
  const TrainingHead({
    super.key,
    required this.trainer,
    this.bookChip,
    this.menu,
  });

  final Trainer trainer;

  /// Which opening book is trained, in place of a name while the scope is
  /// the book.
  final Widget? bookChip;
  final Widget? menu;

  @override
  Widget build(BuildContext context) {
    final selection = trainer.selection;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          // As high without its menu.
          constraints: const BoxConstraints(minHeight: columnLineHeight),
          child: Row(
            children: [
              // A narrow card scrolls the scope rather than cut it off.
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: TrainScopeButtons(trainer: trainer),
                ),
              ),
              ?menu,
            ],
          ),
        ),
        if (trainer.studyDocument != null)
          MissingSides(trainer: trainer)
        // Before there is anything to train there is nothing to name.
        else if (selection.active &&
            (trainer.state is! TrainerEmpty ||
                selection.scope == TrainScope.book ||
                _name(selection).isNotEmpty))
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(listRowHeight),
            child: Align(
              alignment: Alignment.centerLeft,
              child: selection.scope == TrainScope.book
                  ? bookChip
                  : Text(
                      _name(selection),
                      style: Theme.of(context).textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
            ),
          ),
      ],
    );
  }

  static String _name(TrainingSelection selection) =>
      (selection.scope == TrainScope.chapter
          ? selection.chapter?.name
          : selection.repertoire?.name) ??
      '';
}

/// What the trainer takes in: the chapter, its repertoire or the book; in
/// Study the chapter or the whole study.
class TrainScopeButtons extends StatelessWidget {
  const TrainScopeButtons({super.key, required this.trainer});

  final Trainer trainer;

  @override
  Widget build(BuildContext context) {
    final selection = trainer.selection;
    if (selection.active) {
      return Segments<TrainScope>(
        segments: const [
          ButtonSegment(value: TrainScope.chapter, label: Text('Chapter')),
          ButtonSegment(
            value: TrainScope.repertoire,
            label: Text('Repertoire'),
          ),
          ButtonSegment(value: TrainScope.book, label: Text('Book')),
        ],
        selected: selection.scope,
        onChanged: selection.choose,
      );
    }
    if (trainer.studyDocument == null) return const SizedBox.shrink();
    return Segments<bool>(
      segments: const [
        ButtonSegment(value: false, label: Text('This chapter')),
        ButtonSegment(value: true, label: Text('Whole study')),
      ],
      selected: trainer.wholeStudy,
      onChanged: (whole) => trainer.trainStudy(whole: whole),
    );
  }
}

/// Everything seldom done to what is trained: which lines a sitting takes and
/// how they are listed, a mark or a pause for all of them, the settings.
class TrainingMenu extends StatelessWidget {
  const TrainingMenu({
    super.key,
    required this.trainer,
    required this.ready,
    required this.listsLines,
    this.onSettings,
  });

  final Trainer trainer;
  final TrainerReady ready;

  /// Whether the lines are listed under it, for an order to put them in.
  final bool listsLines;
  final VoidCallback? onSettings;

  @override
  Widget build(BuildContext context) {
    final selection = trainer.selection;
    final options = trainer.options;
    final progress = ready.progress;
    final stale = progress.stale;
    // Paused, there is no sitting to choose for.
    final open = selection.active && !selection.scopePaused;
    Widget? mark({required bool known}) =>
        progress.markable(ready.lines, known: known).isEmpty
        ? null
        : rowAction(
            'Mark every line ${known ? 'learned' : 'untrained'}…',
            () => unawaited(markLines(context, trainer, known: known)),
            busy: stale,
          );

    return RowActions(
      tooltip: 'Training actions',
      children: [
        if (open && !selection.choosing)
          rowAction('Choose lines', () => selection.chooseLines(true)),
        if (!selection.choosing)
          rowAction(
            'Review all learned lines',
            () => selection.update(
              options.copyWith(reviewAll: !options.reviewAll),
            ),
            on: options.reviewAll,
          ),
        if (listsLines && ready.lines.length > 1)
          for (final order in LineOrder.values)
            if (order != LineOrder.training && canOrder(ready.lines, order))
              rowAction(
                orderName(order),
                () => trainer.order = trainer.order == order
                    ? LineOrder.training
                    : order,
                on: trainer.order == order,
              ),
        if (trainer.studyDocument != null)
          rowAction(
            'Training sides…',
            () => unawaited(chooseStudySides(context, trainer)),
          ),
        ?mark(known: true),
        ?mark(known: false),
        if (open && !selection.choosing && selection.scope != TrainScope.book)
          rowAction(
            selection.scope == TrainScope.chapter
                ? 'Pause chapter training'
                : 'Pause repertoire training',
            () => selection.pause(true),
          ),
        rowAction('Reload progress', () => unawaited(trainer.reload())),
        if (onSettings case final settings?)
          rowAction('Training settings…', settings, icon: AppIcons.settings),
      ],
    );
  }
}

/// Where the lines of the scope stand, and the ways into a sitting.
class TrainingStart extends StatelessWidget {
  const TrainingStart({
    super.key,
    required this.trainer,
    required this.ready,
    required this.listsLines,
  });

  final Trainer trainer;
  final TrainerReady ready;

  /// Whether the lines are listed under it, each a click to train.
  final bool listsLines;

  @override
  Widget build(BuildContext context) {
    final selection = trainer.selection;
    final busy = ready.progress.stale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          selection.choosing ? _chosen(selection.picked.length) : _standing(),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: Space.s),
        // As high with words as with buttons, so the list under it stays.
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: MediaQuery.textScalerOf(context).scale(listRowHeight),
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: Wrap(
              spacing: Space.s,
              runSpacing: Space.s,
              crossAxisAlignment: WrapCrossAlignment.center,
              children:
                  selection.active &&
                      selection.scopePaused &&
                      !selection.choosing
                  ? [
                      FilledButton(
                        onPressed: busy ? null : () => selection.pause(false),
                        child: const Text('Resume'),
                      ),
                      const Text(
                        'Training is paused here. Your progress is kept.',
                      ),
                    ]
                  : _starts(busy: busy),
            ),
          ),
        ),
      ],
    );
  }

  static String _chosen(int lines) => switch (lines) {
    0 => 'Tick the lines to train.',
    1 => '1 line chosen',
    _ => '$lines lines chosen',
  };

  String _standing() {
    final (:counts, :paused) = trainer.queues.standings;
    final excluded = counts[LineStatus.excluded]!;
    // A line due is one learned before.
    final learned = counts[LineStatus.learned]! + counts[LineStatus.due]!;
    return [
      '$learned learned',
      ?_due(trainer.queues),
      '${counts[LineStatus.untrained]} untrained',
      if (excluded > 0) '$excluded excluded',
      if (paused > 0) '$paused paused',
    ].join(' · ');
  }

  /// The lines due, or on a day without any, when the next ones are.
  static String? _due(TrainingQueues queues) => switch (queues) {
    TrainingQueues(scopeDue: 0, next: null) => null,
    TrainingQueues(scopeDue: 0, :final next?) => dueLater(next),
    _ => '${queues.scopeDue} due',
  };

  /// Review first while lines are due, else Learn: the filled one is what
  /// there is to do.
  List<Widget> _starts({required bool busy}) {
    final queues = trainer.queues;
    final TrainingQueues(reviewCount: review, learnCount: learn) = queues;
    final choosing = trainer.selection.choosing;
    final reviewFirst = review > 0 && (queues.scopeDue > 0 || learn == 0);
    Widget button(String label, VoidCallback start, {required bool filled}) {
      final run = busy ? null : start;
      return filled
          ? FilledButton(onPressed: run, child: Text(label))
          : OutlinedButton(onPressed: run, child: Text(label));
    }

    return [
      if (review > 0)
        button(reviewLabel(queues), trainer.review, filled: reviewFirst),
      if (learn > 0)
        button('Learn $learn', trainer.learn, filled: !reviewFirst),
      if (choosing)
        TextButton(
          onPressed: () => trainer.selection.chooseLines(false),
          child: const Text('Cancel'),
        )
      else if (review == 0 && learn == 0)
        Text(
          listsLines
              ? 'Nothing due. Click a line to practice it.'
              : 'Nothing due.',
        ),
    ];
  }
}
