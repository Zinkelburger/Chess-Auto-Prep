import 'package:flutter/material.dart';

import '../../storage/chapter_files.dart';
import '../../ui/app_icons.dart';
import '../../ui/list_message.dart';
import '../../ui/theme.dart';
import '../../workspace/board/move_field.dart';
import 'lesson_view.dart';
import 'trainer.dart';
import 'trainer_state.dart';
import 'trainer_words.dart';
import 'training_head.dart';
import 'training_home.dart';

/// Train on the reading card, in Repertoires and in Study: the lines in
/// scope with where each stands and the two ways in — Review what is due,
/// Learn what is new — or, while a sitting runs, the lesson.
class TrainPane extends StatefulWidget {
  const TrainPane({
    super.key,
    required this.trainer,
    required this.moves,
    required this.onRead,
    this.onChapter,
    this.bookChip,
    this.onImport,
    this.onSettings,
    this.onStudy,
  });

  final Trainer trainer;
  final VoidCallback? onStudy;
  final VoidCallback? onImport;
  final VoidCallback? onSettings;

  /// Which book is trained, shown while the scope is the book.
  final Widget? bookChip;

  /// The move being typed on the board, which a lesson types into.
  final MoveEntry moves;

  /// Sends a line to be read, or the board to the place of a mistake.
  final ValueChanged<LineToRead> onRead;

  /// Trains one chapter of the repertoire or book alone.
  final ValueChanged<ChapterRef>? onChapter;

  @override
  State<TrainPane> createState() => _TrainPaneState();
}

class _TrainPaneState extends State<TrainPane> {
  late final AppLifecycleListener _window;

  @override
  void initState() {
    super.initState();
    widget.trainer.show();
    _window = AppLifecycleListener(onResume: () => widget.trainer.refreshDue());
  }

  @override
  void dispose() {
    _window.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.trainer,
      builder: (context, _) => _content(context),
    );
  }

  Widget _paused(Trainer trainer, String name) => Padding(
    padding: const EdgeInsets.all(Space.m),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Paused · $name'),
          const SizedBox(height: Space.s),
          Wrap(
            spacing: Space.s,
            children: [
              FilledButton.icon(
                onPressed: trainer.resume,
                icon: const Icon(AppIcons.run, size: IconSize.action),
                label: const Text('Resume'),
              ),
              TextButton(
                onPressed: trainer.leave,
                child: const Text('Stop for now'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _content(BuildContext context) {
    final trainer = widget.trainer;
    if (trainer.lesson case final lesson?) {
      if (lesson.suspended) return _paused(trainer, lessonTitle(lesson));
      return LessonView(
        lesson: lesson,
        onStudy: widget.onStudy,
        trainer: trainer,
        moves: widget.moves,
        onRead: widget.onRead,
      );
    }
    return switch (trainer.state) {
      // Said where the counts come, under a head that is there already.
      TrainerIdle() || TrainerLoading() => _Headed(
        trainer: trainer,
        bookChip: widget.bookChip,
        children: const [
          ListMessage.loading('Reading training progress…', inset: 0),
        ],
      ),
      // The scope stays in reach: a book trains with nothing open.
      TrainerEmpty(:final why) => _NothingHere(
        trainer: trainer,
        why: why,
        onImport: widget.onImport,
        bookChip: widget.bookChip,
      ),
      TrainerFailed(:final failure?) => ListMessage(
        progressProblem(failure, doing: 'read the training progress'),
        inset: Space.m,
        action: OutlinedButton(
          onPressed: trainer.reload,
          child: const Text('Try again'),
        ),
      ),
      // The scope stays in reach: the open chapter can still be trained.
      TrainerFailed(:final sourceProblem) => _Headed(
        trainer: trainer,
        bookChip: widget.bookChip,
        children: [
          ListMessage(
            sourceProblem ?? '',
            inset: 0,
            action: OutlinedButton(
              onPressed: trainer.reload,
              child: const Text('Try again'),
            ),
          ),
        ],
      ),
      final TrainerReady ready => TrainingHome(
        trainer: trainer,
        ready: ready,
        onRead: widget.onRead,
        onChapter: widget.onChapter ?? trainer.selection.showChapter,
        bookChip: widget.bookChip,
        onSettings: widget.onSettings,
      ),
    };
  }
}

/// What is trained, and [children] in place of its lines.
class _Headed extends StatelessWidget {
  const _Headed({
    required this.trainer,
    required this.bookChip,
    required this.children,
  });

  final Trainer trainer;
  final Widget? bookChip;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(
      readingCardInset,
      Space.s,
      readingCardInset,
      Space.s,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrainingHead(trainer: trainer, bookChip: bookChip),
        ...children,
      ],
    ),
  );
}

/// No lines in this scope: why, and the way to bring a course in.
class _NothingHere extends StatelessWidget {
  const _NothingHere({
    required this.trainer,
    required this.why,
    required this.onImport,
    required this.bookChip,
  });

  final Trainer trainer;
  final NothingToTrain why;
  final VoidCallback? onImport;
  final Widget? bookChip;

  /// Whether there is nothing in the list either.
  bool get _none => onImport != null && trainer.selection.repertoires.isEmpty;

  @override
  Widget build(BuildContext context) => _Headed(
    trainer: trainer,
    bookChip: bookChip,
    children: [
      Text(
        _none
            ? 'Import a course, or make a repertoire in the list, to train it.'
            : emptyReason(why),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      // With repertoires there the list is where to go.
      if (_none) ...[
        const SizedBox(height: Space.s),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: onImport,
            icon: const Icon(AppIcons.open, size: IconSize.action),
            label: const Text('Import course PGN…'),
          ),
        ),
      ],
    ],
  );
}
