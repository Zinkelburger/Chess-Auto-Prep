import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../chess/pgn/comment_text.dart';
import '../../chess/pgn/game_tree.dart' show MoveNode;
import '../../chess/pgn/move_label.dart';
import '../../chess/training/drill.dart';
import '../../chess/training/schedule.dart';
import '../../ui/app_action.dart';
import '../../ui/app_keys.dart';
import '../../ui/listening_state.dart';
import '../../ui/move_notation.dart';
import '../../ui/problem_line.dart';
import '../../ui/status_bar.dart';
import '../../ui/theme.dart';
import '../../workspace/board/move_field.dart';
import 'lesson.dart';
import 'recap_view.dart';
import 'trainer.dart';
import 'trainer_state.dart';
import 'trainer_words.dart';

/// The Train tab while a sitting runs: the line and how far the sitting has
/// to go, what the lesson wants now, the moves played so far with the note
/// on the last, the one control the moment needs, and the way out.
///
/// Keys: Space goes on, 1–4 rate, ↓ skips the line, Escape leaves — and
/// a move typed while one is asked for goes into the box of the typed move
/// under the board, which plays it on the lesson's board.
class LessonView extends StatefulWidget {
  const LessonView({
    super.key,
    required this.lesson,
    required this.trainer,
    required this.moves,
    required this.onRead,
    this.onStudy,
  });

  final VoidCallback? onStudy;
  final Lesson lesson;
  final Trainer trainer;
  final ValueChanged<LineToRead> onRead;

  /// The move being typed on the board.
  final MoveEntry moves;

  @override
  State<LessonView> createState() => _LessonViewState();
}

class _LessonViewState extends State<LessonView>
    with ListeningState<LessonView> {
  final _focus = FocusNode(debugLabel: 'lesson');

  /// Around the one control under the moves, whose button changes with the
  /// moment.
  final _control = FocusNode(
    debugLabel: 'lesson control',
    canRequestFocus: false,
    skipTraversal: true,
  );
  ControlKind _shown = ControlKind.none;

  /// The line whose moves and notes are being read instead of the moves so
  /// far. Another line coming up ends the peek, so it never spoils the next.
  LineKey? _peeking;

  void _peek(bool on) {
    if (!mounted) return;
    setState(() => _peeking = on ? widget.lesson.line.key : null);
  }

  @override
  Listenable listenableOf(LessonView widget) => widget.lesson;

  @override
  void initState() {
    super.initState();
    _shown = controlOf(widget.lesson);
    // The keys are the lesson's from the start. Autofocus would leave them
    // with the workspace, which holds the focus already.
    _focus.requestFocus();
  }

  @override
  void didUpdateWidget(LessonView old) {
    super.didUpdateWidget(old);
    if (old.lesson == widget.lesson) return;
    _shown = controlOf(widget.lesson);
    // A new sitting over this one, from the recap's buttons, takes the keys
    // too, wherever the focus went meanwhile.
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    _control.dispose();
    super.dispose();
  }

  /// Once the lesson stops asking, the keys go back to it: Space, the
  /// ratings and ↓ are the lesson's, not letters of a move. So they do when
  /// the button they were on gives way to another, or Enter would press
  /// whichever had them before it.
  @override
  void changed() {
    final lesson = widget.lesson;
    widget.moves.keepAhead(_asked(lesson));
    final shown = controlOf(lesson);
    if (shown != _shown && _control.hasFocus) _focus.requestFocus();
    _shown = shown;
    if (askingFor(lesson)) return;
    if (widget.moves.focus.hasFocus) _focus.requestFocus();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final lesson = widget.lesson;
    if ((_asked(lesson), _moveCharacter(event)) case (
      final asked?,
      final letter?,
    )) {
      final at = askingFor(lesson) ? lesson.drill.fen : null;
      widget.moves.typeFor(asked, letter, at: at);
      return KeyEventResult.handled;
    }
    final rating = AppKey.rate.keys.indexWhere(
      (key) => key.accepts(event, HardwareKeyboard.instance),
    );
    if (rating >= 0) {
      lesson.rate(Rating.values[rating]);
    } else if (AppKey.nextStep.accepts(event)) {
      lesson.proceed();
    } else if (AppKey.skipLine.accepts(event)) {
      lesson.skip();
    } else if (AppKey.leaveLesson.accepts(event)) {
      widget.trainer.leave();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// What a move typed now is for: the next one asked for, also while the
  /// reply is still on its way, or the right one after a miss. Null when no
  /// more is asked before the user goes on, so a letter is no move.
  static Object? _asked(Lesson lesson) {
    final drill = lesson.drill;
    if (lesson.suspended || lesson.state is! Drilling) return null;
    if (!drill.takesMoves && (!drill.timed || drill.pass == Pass.walkthrough)) {
      return null;
    }
    final missed = drill.stage is Missed || drill.stage is Correcting;
    return (lesson.line.key, drill.pass, missed);
  }

  /// The letter of a move [event] types, which goes to the box, so a
  /// move can be typed without going there first.
  static String? _moveCharacter(KeyEvent event) {
    final character = event.character;
    final keys = HardwareKeyboard.instance;
    if (character == null ||
        !_moveLetter.hasMatch(character) ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed) {
      return null;
    }
    return character;
  }

  static final _moveLetter = RegExp(r'^[a-hA-HKkQqRrNnOo0-8x=-]$');

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      onKeyEvent: _key,
      child: GestureDetector(
        // Not a control: a click beside them gives the lesson its keys.
        excludeFromSemantics: true,
        behavior: HitTestBehavior.translucent,
        onTap: _focus.requestFocus,
        child: ListenableBuilder(
          listenable: widget.lesson,
          builder: (context, _) => Padding(
            padding: const EdgeInsets.fromLTRB(
              readingCardInset,
              Space.m,
              readingCardInset,
              Space.s,
            ),
            child: widget.lesson.state is SittingOver
                ? RecapView(lesson: widget.lesson, trainer: widget.trainer)
                : _OnLine(
                    lesson: widget.lesson,
                    trainer: widget.trainer,
                    onRead: widget.onRead,
                    onStudy: widget.onStudy,
                    control: _control,
                    peeking: _peeking == widget.lesson.line.key,
                    onPeek: _peek,
                  ),
          ),
        ),
      ),
    );
  }
}

class _OnLine extends StatelessWidget {
  const _OnLine({
    required this.lesson,
    required this.trainer,
    required this.onRead,
    this.onStudy,
    required this.control,
    required this.peeking,
    required this.onPeek,
  });
  final Lesson lesson;
  final Trainer trainer;
  final ValueChanged<LineToRead> onRead;

  final VoidCallback? onStudy;
  final FocusNode control;

  /// Whether the whole line and its notes show instead of the moves so far.
  final bool peeking;
  final ValueChanged<bool> onPeek;

  Widget get _away => Tooltip(
    message: onStudy == null
        ? 'End this sitting and read the line'
        : 'Explore this position with analysis and databases, then return to training',
    child: TextButton(
      onPressed: onStudy ?? (trainer.lessonToRead == null ? null : _read),
      child: Text(
        onStudy != null ? 'Study position' : 'Read line',
        overflow: TextOverflow.ellipsis,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final drill = lesson.drill;
    final moves = peeking
        ? _LinePeek(
            drill: drill,
            onExclude: () => unawaited(_exclude(StatusScope.of(context))),
            onClose: () => onPeek(false),
          )
        : _MovesSoFar(lesson: lesson);
    // One layout at every size: the heading, the prompt, the control and
    // the way out keep their places and the moves take the height left.
    // A short pane, such as the half of the card a second pane leaves,
    // tightens the gaps; one too short for even a line of moves scrolls
    // whole rather than spilling past its edge.
    return LayoutBuilder(
      builder: (context, room) {
        final short = room.maxHeight < _roomyHeight;
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: room.maxHeight),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: _Heading(lesson: lesson)),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: room.maxWidth * 0.6,
                        ),
                        child: _away,
                      ),
                    ],
                  ),
                  SizedBox(height: short ? Space.s : Space.l),
                  Text(
                    displaySan(context, prompt(lesson)),
                    style: text.titleLarge,
                  ),
                  SizedBox(height: short ? Space.xs : Space.m),
                  Expanded(child: _Squeezable(child: moves)),
                  for (final (failure, doing) in [
                    (lesson.unlogged, 'save that answer'),
                    (lesson.notExcluded, 'exclude that line'),
                  ])
                    if (failure != null)
                      Text(
                        progressProblem(failure, doing: doing),
                        style: text.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  const SizedBox(height: Space.s),
                  Focus(
                    focusNode: control,
                    child: _Control(lesson: lesson, short: short),
                  ),
                  Divider(height: short ? Space.s : Space.l),
                  _Footer(
                    lesson: lesson,
                    trainer: trainer,
                    onPeek: peeking ? null : () => onPeek(true),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// One click takes the line out, so the bar says which it was and puts it
  /// back.
  Future<void> _exclude(Say say) async {
    final line = lesson.line;
    final progress = switch (trainer.state) {
      TrainerReady(:final progress) => progress,
      _ => null,
    };
    await lesson.exclude();
    if (lesson.notExcluded != null || progress == null) return;
    say(
      'Excluded “${line.name}” from training.',
      action: (
        label: 'Undo',
        onPressed: () => unawaited(
          trainer.changeProgress(progress.setExcluded(line, excluded: false)),
        ),
      ),
      problem: false,
    );
  }

  /// The height under which the gaps tighten and the ratings lose their
  /// question: about half the card at the default window.
  static const _roomyHeight = 360.0;

  void _read() {
    if (trainer.lesson != lesson) return;
    final target = trainer.lessonToRead;
    if (target == null) return;
    trainer.leave();
    onRead(target);
  }
}

/// [child] counted as one line high when the lesson works out how tall it
/// must be: the moves take what the rest leaves and scroll in it, so they
/// never push the control or the way out off the pane.
class _Squeezable extends SingleChildRenderObjectWidget {
  const _Squeezable({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSqueezable();
}

class _RenderSqueezable extends RenderProxyBox {
  static const _line = Space.xl;

  @override
  double computeMinIntrinsicHeight(double width) => _line;

  @override
  double computeMaxIntrinsicHeight(double width) => _line;

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => 0;
}

/// The line, its chapter, and how far the sitting has to go. A line asked
/// from memory goes by its chapter until it is finished ([lineNamed]).
class _Heading extends StatelessWidget {
  const _Heading({required this.lesson});

  final Lesson lesson;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          lessonTitle(lesson),
          style: text.titleMedium,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          '${lineNamed(lesson) ? '${lesson.line.chapter} · ' : ''}'
          '${lessonStep(lesson)}'
          '${lesson.left > 0 ? ' · ${lesson.left} more after this' : ''}',
          style: text.bodySmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

/// The moves on the board, what became of the last one tried, and the notes
/// there is time to read: nothing from further down the line, which is what
/// is being asked.
class _MovesSoFar extends StatelessWidget {
  const _MovesSoFar({required this.lesson});

  final Lesson lesson;

  @override
  Widget build(BuildContext context) {
    final drill = lesson.drill;
    final notes = _notes(drill);
    // Anchored at the end: in a short pane the move just played and its
    // note are what stays in view, the first moves scroll off the top.
    return LayoutBuilder(
      builder: (context, room) => SingleChildScrollView(
        reverse: true,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: room.maxHeight),
          child: Align(
            alignment: Alignment.topLeft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displaySan(
                    context,
                    numberedMoves(drill.line.moves.take(drill.shown)),
                  ),
                  style: monoText,
                ),
                for (final words in [elsewhere(drill), lineOutcome(lesson)])
                  if (words != null) ...[
                    const SizedBox(height: Space.s),
                    Text(displaySan(context, words)),
                  ],
                for (final (move, note) in notes) ...[
                  const SizedBox(height: Space.s),
                  if (notes.length > 1)
                    Text(
                      displaySan(context, numberedMoves([move])),
                      style: monoText,
                    ),
                  Text(note, style: Theme.of(context).textTheme.bodyMedium),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The notes to read now: of the move being learned and the reply before it,
  /// of the right move after a miss, else of the opponent's last move. A right
  /// answer goes on too soon for its note, which is left for the end.
  static List<(MoveNode, String)> _notes(Drill drill) {
    final line = drill.line;
    final shown = drill.shown;
    final plies = switch (drill.stage) {
      Showing() => [shown - 2, shown - 1],
      Missed() || Correcting() => [shown],
      Answered() ||
      Corrected() ||
      Passing() when line.isYours(drill.ply) => const <int>[],
      _ => [shown - 1],
    };
    return [
      for (final ply in plies)
        if (ply >= 0)
          if (displayComment(line.moves[ply].comment ?? '') case final note
              when note.isNotEmpty && (ply == plies.last || !line.isYours(ply)))
            (line.moves[ply], note),
    ];
  }
}

/// The whole line with its notes, read-only: the PGN peek. It gives the answers
/// away, so it is only there when asked for, and the move on the board is
/// marked so the reader can find the place again.
class _LinePeek extends StatelessWidget {
  const _LinePeek({
    required this.drill,
    required this.onExclude,
    required this.onClose,
  });

  final Drill drill;
  final VoidCallback onExclude;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final moves = drill.line.moves;
    final spans = <InlineSpan>[];
    for (final (ply, move) in moves.indexed) {
      final label = moveNumberLabel(
        move,
        startsLine: ply == 0 || _afterNote(ply),
      );
      spans.add(
        TextSpan(
          text: '${spans.isEmpty ? '' : ' '}$label${move.san}',
          style: ply == drill.shown - 1
              ? monoText.copyWith(fontWeight: FontWeight.w700)
              : monoText,
        ),
      );
      final note = displayComment(move.comment ?? '');
      if (note.isNotEmpty) {
        spans.add(TextSpan(text: ' $note', style: text.bodyMedium));
      }
    }
    // Its label scrolls with it, so a pane only a few lines high still
    // shows the line rather than the label alone.
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Moves and notes', style: text.labelSmall)),
              Tooltip(
                message: 'Leave this line out of training',
                child: TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: onExclude,
                  child: const Text('Exclude'),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: onClose,
                child: const Text('Hide'),
              ),
            ],
          ),
          SelectableText.rich(TextSpan(children: spans)),
        ],
      ),
    );
  }

  /// Whether a note stands before the move at [ply], so a Black move is
  /// numbered again after it, as a book prints `5.Nf3 {…} 5...Nc6`.
  bool _afterNote(int ply) =>
      displayComment(drill.line.moves[ply - 1].comment ?? '').isNotEmpty;
}

/// What the one control of a lesson is for.
enum ControlKind { next, help, rating, none }

ControlKind controlOf(Lesson lesson) => switch (lesson.state) {
  Drilling() => switch (lesson.drill.stage) {
    Showing() || Missed() || Correcting() || Finished() => ControlKind.next,
    Asking() ||
    Elsewhere() ||
    Passing() ||
    Answered() ||
    Corrected() => ControlKind.help,
  },
  AwaitingRating() || LineNotSaved() => ControlKind.rating,
  SavingLine() || SittingOver() => ControlKind.none,
};

/// The one control the moment needs, in a place that keeps its height: Next
/// while there is something to read, help while a move is asked for, the
/// ratings when a review is done, the retry when its rating did not save.
class _Control extends StatelessWidget {
  const _Control({required this.lesson, required this.short});

  final Lesson lesson;

  /// Whether the pane is short: the ratings go without their question.
  final bool short;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      minHeight: MediaQuery.textScalerOf(context).scale(_height),
    ),
    child: Align(alignment: Alignment.centerLeft, child: _control(context)),
  );

  /// A button's.
  static const _height = 32.0;

  Widget _control(BuildContext context) => switch (lesson.state) {
    Drilling() => _drilling(),
    AwaitingRating(:final graded) => _Ratings(
      lesson: lesson,
      graded: graded,
      asked: !short,
    ),
    LineNotSaved(:final failure) => ProblemLine(
      progressProblem(failure, doing: 'save the rating'),
      action: OutlinedButton(
        onPressed: lesson.retry,
        child: const Text('Try again'),
      ),
    ),
    SavingLine() || SittingOver() => const SizedBox.shrink(),
  };

  Widget _drilling() => switch (lesson.drill.stage) {
    _ when controlOf(lesson) == ControlKind.next => Tooltip(
      message: AppKey.nextStep.tip('Next'),
      child: FilledButton(onPressed: lesson.next, child: const Text('Next')),
    ),
    // It stays while a move is answered, so it does not come and go.
    Asking(hinted: true) => _help('Show move', 'Shows the move to play'),
    _ => _help(
      'Hint',
      lesson.drill.pass == Pass.quiz
          ? 'Shows the piece to move. The line counts as missed.'
          : 'Shows the piece to move',
    ),
  };

  Widget _help(String label, String tip) => Tooltip(
    message: tip,
    child: OutlinedButton(onPressed: lesson.hint, child: Text(label)),
  );
}

/// How well the user knew the line, each button saying what it schedules.
/// The grade the line's mistakes earned is the filled one, and Space takes
/// it.
class _Ratings extends StatelessWidget {
  const _Ratings({
    required this.lesson,
    required this.graded,
    required this.asked,
  });

  final Lesson lesson;
  final Rating graded;

  /// Whether the question stands over the buttons, where there is room.
  final bool asked;

  @override
  Widget build(BuildContext context) {
    String label(Rating rating) =>
        ratingLabel(rating, lesson.review, now: lesson.now);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (asked) ...[
          Text(
            'How well did you know this?',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: Space.s),
        ],
        Wrap(
          spacing: Space.s,
          runSpacing: Space.s,
          children: [
            for (final (i, rating) in Rating.values.indexed)
              Tooltip(
                message: withKey(
                  label(rating),
                  [
                    keyName(AppKey.rate.keys[i]),
                    if (rating == graded) AppKey.nextStep.label,
                  ].join(', '),
                ),
                child: rating == graded
                    ? FilledButton(
                        onPressed: () => lesson.rate(rating),
                        child: Text(label(rating)),
                      )
                    : OutlinedButton(
                        onPressed: () => lesson.rate(rating),
                        child: Text(label(rating)),
                      ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.lesson,
    required this.trainer,
    required this.onPeek,
  });

  final Lesson lesson;
  final Trainer trainer;

  /// Shows the whole line and its notes; null while they show.
  final VoidCallback? onPeek;

  @override
  Widget build(BuildContext context) => Wrap(
    // A narrow pane has the way out on a line of its own.
    alignment: WrapAlignment.spaceBetween,
    children: [
      Wrap(
        children: [
          Tooltip(
            message: AppKey.skipLine.tip('Skip this line'),
            child: TextButton(
              onPressed: lesson.skip,
              child: const Text('Skip'),
            ),
          ),
          Tooltip(
            message: 'Start this line again',
            child: TextButton(
              onPressed: lesson.restart,
              child: const Text('Restart'),
            ),
          ),
          Tooltip(
            message: 'The whole line with its notes',
            child: TextButton(
              onPressed: onPeek,
              child: const Text('Show line'),
            ),
          ),
        ],
      ),
      Tooltip(
        message: AppKey.leaveLesson.tip('Back to lines'),
        child: TextButton(
          onPressed: trainer.leave,
          child: const Text('Stop for now'),
        ),
      ),
    ],
  );
}

/// Whether [lesson] is waiting for the user's move.
bool askingFor(Lesson lesson) =>
    lesson.state is Drilling && lesson.drill.takesMoves;
