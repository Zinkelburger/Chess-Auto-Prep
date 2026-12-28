import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/training/line_order.dart';
import '../../chess/training/sitting.dart';
import '../../chess/training/training_line.dart';
import '../../ui/check_row.dart';
import '../../ui/choice_field.dart';
import '../../ui/field_row.dart';
import '../../ui/list_row.dart';
import '../../ui/theme.dart';
import 'study_training_controls.dart';
import 'trainer.dart';
import 'trainer_state.dart';
import 'trainer_words.dart';
import 'training_marks.dart';
import 'training_selection.dart';

/// Everything seldom done to what is trained, in place of its lines while the
/// gear is on: which lines a sitting takes and how they are listed, then a
/// row each for what is done to all of them at once.
class TrainingChoices extends StatelessWidget {
  const TrainingChoices({
    super.key,
    required this.trainer,
    required this.ready,
    required this.onDone,
    this.onSettings,
  });

  final Trainer trainer;
  final TrainerReady ready;

  /// Brings the lines back, once a row has done its work.
  final VoidCallback onDone;
  final VoidCallback? onSettings;

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      ..._settings(context),
      const SizedBox(height: Space.s),
      ..._acts(context),
    ],
  );

  /// How the lines are taken and listed: each stays up to be changed again.
  List<Widget> _settings(BuildContext context) {
    final selection = trainer.selection;
    final options = trainer.options;
    final orders = [
      for (final order in LineOrder.values)
        if (canOrder(ready.lines, order)) order,
    ];
    return [
      if (!selection.choosing)
        CheckRow(
          label: 'Review all learned lines',
          tooltip: 'Review takes every learned line, due or not',
          value: options.reviewAll,
          onChanged: (on) => selection.update(options.copyWith(reviewAll: on)),
        ),
      if (ready.lines.length > 1)
        FieldRow(
          label: 'List lines in',
          child: SizedBox(
            width: MediaQuery.textScalerOf(context).scale(_orderWidth),
            child: ChoiceField(
              text: orderName(trainer.order),
              options: [for (final order in orders) orderName(order)],
              hint: 'Order',
              onChanged: (typed) {
                for (final order in orders) {
                  if (orderName(order) == typed) trainer.order = order;
                }
              },
            ),
          ),
        ),
    ];
  }

  /// What is done to the lines at once; each but the settings brings them
  /// back.
  List<Widget> _acts(BuildContext context) {
    final selection = trainer.selection;
    final progress = ready.progress;
    // Paused, there is no sitting to choose for.
    final open =
        selection.active && !selection.scopePaused && !selection.choosing;
    final excluded = [
      for (final line in ready.lines)
        if (progress.status(line) == LineStatus.excluded) line,
    ];
    Widget? mark({required bool known}) =>
        progress.markable(ready.lines, known: known).isEmpty
        ? null
        : _act(
            'Mark every line ${known ? 'learned' : 'untrained'}',
            () => unawaited(markLines(context, trainer, known: known)),
          );
    return [
      if (open) _act('Choose lines', () => selection.chooseLines(true)),
      if (trainer.studyDocument != null)
        _act(
          'Training sides',
          () => unawaited(chooseStudySides(context, trainer)),
        ),
      ?mark(known: true),
      ?mark(known: false),
      if (excluded.isNotEmpty)
        _act('Include excluded lines', () => unawaited(_include(excluded))),
      if (open && selection.scope != TrainScope.book)
        _act(
          selection.scope == TrainScope.chapter
              ? 'Pause chapter training'
              : 'Pause repertoire training',
          () => selection.pause(true),
        ),
      // What puts right a record that has gone stale.
      _row('Reload progress', () {
        onDone();
        unawaited(trainer.reload());
      }),
      if (onSettings case final settings?) _row('Training settings', settings),
    ];
  }

  /// Off while the record on disk is newer than the one shown.
  Widget _act(String label, VoidCallback run) => _row(
    label,
    ready.progress.stale
        ? null
        : () {
            onDone();
            run();
          },
  );

  Widget _row(String label, VoidCallback? onTap) => ListRow(
    padding: EdgeInsets.zero,
    onTap: onTap,
    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
  );

  /// One at a time, stopping at the first that is not saved: its problem is
  /// over the lines.
  Future<void> _include(List<TrainingLine> lines) async {
    for (final line in lines) {
      await trainer.changeProgress(
        ready.progress.setExcluded(line, excluded: false),
      );
      if (trainer.progressProblem != null) return;
    }
  }

  static const _orderWidth = 176.0;
}
