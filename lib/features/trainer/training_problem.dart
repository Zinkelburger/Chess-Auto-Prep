import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/problem_line.dart';
import '../../ui/theme.dart';
import 'due_today.dart';

/// Said over the list while the training files cannot be read, so that no
/// count is not taken for nothing due. It counts again when the window is
/// returned to, which may be on another day.
class TrainingProblem extends StatefulWidget {
  const TrainingProblem({super.key, required this.due});

  final DueToday due;

  @override
  State<TrainingProblem> createState() => _TrainingProblemState();
}

class _TrainingProblemState extends State<TrainingProblem> {
  late final AppLifecycleListener _window;

  DueToday get due => widget.due;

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
