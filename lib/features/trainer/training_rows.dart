import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/pgn/move_label.dart';
import '../../chess/training/records.dart';
import '../../chess/training/sitting.dart';
import '../../chess/training/training_line.dart';
import '../../storage/chapter_files.dart';
import '../../ui/list_row.dart';
import '../../ui/move_notation.dart';
import '../../ui/relative_time.dart';
import '../../ui/row_actions.dart';
import '../../ui/theme.dart';
import 'trainer.dart';
import 'trainer_state.dart';
import 'trainer_words.dart';
import 'training_scope.dart';

/// The rows of the training home: the chapters of the scope, its lines, and
/// the wrong answers given in them.

/// One chapter of a repertoire or book being trained: a click trains it
/// alone.
class ChapterStandingRow extends StatelessWidget {
  const ChapterStandingRow({
    super.key,
    required this.trainer,
    required this.chapter,
    required this.onOpen,
    required this.busy,
  });

  final Trainer trainer;
  final ChapterLines chapter;
  final ValueChanged<ChapterRef> onOpen;

  /// Whether the progress has to be read again before anything is trained.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final selection = trainer.selection;
    final ref = chapter.ref;
    final paused = selection.chapterPaused(ref);
    final (:learned, :due, :lines) = trainer.queues.standing(chapter);
    return _Row(
      title: ref.name,
      subtitle: [
        '$learned of $lines learned',
        if (due > 0) '$due due',
      ].join(' · '),
      status: paused ? 'Paused' : null,
      onTap: () => onOpen(ref),
      menu: [
        rowAction(
          'Review this chapter',
          due == 0 ? null : () => trainer.review(only: ref),
          busy: busy,
        ),
        rowAction(
          'Learn this chapter',
          paused || learned == lines ? null : () => trainer.learn(only: ref),
          busy: busy,
        ),
        rowAction(
          paused ? 'Resume chapter training' : 'Pause chapter training',
          () => selection.pauseScope(!paused, chapter: ref),
          busy: selection.repertoirePausedFor(ref),
        ),
      ],
    );
  }
}

/// One line: a click trains it, whether or not it is due. While lines are
/// being chosen it has a tick, and a click takes it in or out.
class TrainingLineRow extends StatelessWidget {
  const TrainingLineRow({
    super.key,
    required this.line,
    required this.departs,
    required this.trainer,
    required this.ready,
    required this.paused,
    required this.onRead,
  });

  final TrainingLine line;

  /// How many of the line's first moves the row leaves out.
  final int departs;
  final Trainer trainer;
  final TrainerReady ready;

  /// Whether its chapter or repertoire is paused.
  final bool paused;
  final ValueChanged<LineToRead> onRead;

  @override
  Widget build(BuildContext context) {
    final progress = ready.progress;
    final status = progress.status(line);
    final choosing = trainer.selection.choosing;
    final asks = status != LineStatus.game && line.yourMoves > 0;
    // Only a line a sitting would take can be ticked for one.
    final choosable = asks && !paused && status != LineStatus.excluded;
    final moves = displaySan(
      context,
      departs == 0
          ? numberedMoves(line.moves)
          : '…${numberedMoves(line.moves.skip(departs))}',
    );
    return _Row(
      title: line.name,
      subtitle: ready.chapters.length > 1 ? '${line.chapter} · $moves' : moves,
      status: paused && asks
          ? 'Paused'
          : statusWord(status, progress.reviews[line.key], progress.now),
      strong: status == LineStatus.due && !paused,
      leading: choosing ? _box(on: choosable) : null,
      // A game is there to be read; a line, to be trained.
      onTap: switch (status) {
        _ when choosing => choosable ? () => _pick(!_picked) : null,
        LineStatus.game || LineStatus.excluded => _read,
        _ => () => trainer.trainLine(line),
      },
      menu: [
        if (status != LineStatus.game && status != LineStatus.excluded)
          rowAction(
            'Train this line',
            () => trainer.trainLine(line),
            busy: progress.stale,
          ),
        rowAction('Read moves and notes', _read),
        if (asks) _mark(),
        if (status != LineStatus.game)
          rowAction(
            status == LineStatus.excluded
                ? 'Include in training'
                : 'Exclude from training',
            () => unawaited(
              trainer.changeProgress(
                progress.setExcluded(
                  line,
                  excluded: status != LineStatus.excluded,
                ),
              ),
            ),
            busy: progress.stale,
          ),
      ],
    );
  }

  bool get _picked => trainer.selection.picked.contains(line.key);
  void _pick(bool on) => trainer.selection.pick(line.key, on);
  void _read() => onRead(ready.toRead(line, ReadIn.moves));

  /// Marks the line learned, or forgets it; marked learned again it has the
  /// schedule it had.
  Widget _mark() {
    final progress = ready.progress;
    final known = !progress.reviewOf(line).untrained;
    return rowAction(
      known ? 'Mark untrained' : 'Mark learned',
      () => unawaited(
        trainer.changeProgress(progress.mark([line], known: !known)),
      ),
      busy: progress.stale,
    );
  }

  /// The tick that takes the line into a sitting; its room alone when a
  /// sitting would not take it.
  Widget _box({required bool on}) => Padding(
    padding: const EdgeInsets.only(right: Space.s),
    child: SizedBox.square(
      dimension: Checkbox.width,
      child: on
          ? Checkbox(
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              semanticLabel: 'Train ${line.name}',
              value: _picked,
              onChanged: (on) => _pick(on ?? false),
            )
          : null,
    ),
  );
}

/// One wrong answer: a click puts the position it was given in on the board.
class MistakeRow extends StatelessWidget {
  const MistakeRow({
    super.key,
    required this.mistake,
    required this.line,
    required this.onShow,
  });

  final Attempt mistake;
  final String? line;

  /// Null for a line the scope no longer has.
  final VoidCallback? onShow;

  @override
  Widget build(BuildContext context) {
    final number = _number(mistake);
    return _Row(
      title:
          'Book: $number${mistake.expected}  ·  You: $number${mistake.played}',
      subtitle: line ?? 'A line no longer in this scope',
      status: relativeTime(mistake.at.toLocal()),
      onTap: onShow,
    );
  }

  /// `12.` or `12...`, from the position the move was asked in.
  static String _number(Attempt mistake) => mistake.fen.whiteToMove
      ? '${mistake.fen.fullMove}.'
      : '${mistake.fen.fullMove}...';
}

/// Two lines of words, a status and a menu.
class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.status,
    this.strong = false,
    this.leading,
    this.menu = const [],
  });

  final String title;
  final String subtitle;
  final String? status;

  /// Whether the status asks for something today.
  final bool strong;
  final Widget? leading;
  final VoidCallback? onTap;
  final List<Widget> menu;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListRow(
      onTap: onTap,
      height: twoLineRowHeight,
      // Clear of the scrollbar, which the pane's own margin holds away from
      // its edge.
      padding: const EdgeInsets.only(right: Space.s),
      menu: menu.isEmpty ? null : menu,
      child: Row(
        children: [
          ?leading,
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (status case final status?) ...[
            const SizedBox(width: Space.s),
            Text(
              status,
              style: strong
                  ? theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.primary,
                    )
                  : theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}
