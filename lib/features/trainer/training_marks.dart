import 'package:flutter/material.dart';

import '../../ui/confirm_dialog.dart';
import 'trainer.dart';
import 'trainer_state.dart';

/// Marks every line in scope learned, or untrained, once the user has seen how
/// many lines that is and what becomes of their schedules.
Future<void> markLines(
  BuildContext context,
  Trainer trainer, {
  required bool known,
}) async {
  final asked = trainer.state;
  if (asked is! TrainerReady) return;
  final count = asked.progress.markable(asked.lines, known: known).length;
  final lines = count == 1 ? '1 line' : '$count lines';
  final sure = await confirmAction(
    context,
    title: known ? 'Mark $lines learned?' : 'Mark $lines untrained?',
    message: known
        ? 'They come up for review over the next three days.'
        : 'Their review dates are cleared and they are learned again from '
              'the start.',
    confirm: known ? 'Mark learned' : 'Mark untrained',
    destructive: !known,
  );
  final state = trainer.state;
  if (!sure || state is! TrainerReady || state.progress != asked.progress) {
    return;
  }
  await trainer.changeProgress(state.progress.mark(state.lines, known: known));
}
