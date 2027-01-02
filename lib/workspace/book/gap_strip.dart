import 'package:flutter/material.dart';

import '../../ui/longest_fit.dart';
import '../../ui/move_notation.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../document/document_session.dart';
import 'gap_hunt.dart';
import 'gap_round.dart';
import 'gap_walk.dart';
import 'replies.dart' show percentOf;

/// One line under the page of a chapter being written: which of the
/// opponent's replies it leaves unanswered, and the way through them.
///
/// At rest it is there only where something is: at a position with unanswered
/// replies it names them, elsewhere it counts the chapter's. `Fill gaps`
/// starts the [GapRound]; `Make chapters` is there where there are
/// several to make chapters of. During a round it says which gap the board is
/// at and what to do, whatever tab is up.
class GapStrip extends StatelessWidget {
  const GapStrip({
    super.key,
    required this.session,
    required this.gaps,
    required this.round,
    required this.atRest,
    required this.onOpen,
    this.onMakeChapters,
  });

  final DocumentSession session;
  final GapHunt gaps;
  final GapRound round;

  /// Whether it is there without a round too: where the moves are in sight.
  final bool atRest;

  /// Opens the chapter a gap is in, at the gap.
  final OpenPlace onOpen;

  /// What makes chapters of the replies to the board's position; null where
  /// that cannot be done.
  final VoidCallback? Function(BuildContext context)? onMakeChapters;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session.anyChange, gaps, round]),
    builder: (context, _) {
      if (!session.takesHandEdits || session.game != null) {
        return const SizedBox.shrink();
      }
      if (round.stop case final stop?) return _underWay(context, stop);
      return atRest ? _resting(context) : const SizedBox.shrink();
    },
  );

  Widget _resting(BuildContext context) {
    final walk = gaps.walk;
    if (walk == null || gaps.problem != null) return const SizedBox.shrink();
    final here = round.hereIn(walk);
    final all = walk.gaps;
    // At the one gap there is, the board already asks for the move.
    if (all.isEmpty ||
        all.length == 1 && session.cursor.fen.isAt(all.single.unanswered)) {
      return const SizedBox.shrink();
    }
    final make = here.length > 1 ? onMakeChapters?.call(context) : null;
    return _Line(
      words: here.isEmpty ? [_counted(all.length)] : _named(context, here),
      buttons: [
        if (make != null)
          Tooltip(
            message: 'Make a chapter of each reply',
            child: OutlinedButton(
              onPressed: make,
              child: const Text('Make chapters'),
            ),
          ),
        Tooltip(
          message: 'Go through the unanswered replies one by one',
          child: OutlinedButton(
            onPressed: () => round.start(onOpen),
            child: const Text('Fill gaps'),
          ),
        ),
      ],
    );
  }

  static String _counted(int gaps) =>
      gaps == 1 ? '1 unanswered reply' : '$gaps unanswered replies';

  /// The replies by name, as many as there is room for.
  List<String> _named(BuildContext context, List<MissingReply> here) {
    final number = gaps.walk?.replyTo(here.first.unanswered)?.number ?? '';
    final names = [
      for (final (at, gap) in here.indexed)
        '${at == 0 ? '$number ' : ''}${displaySan(context, gap.san)}',
    ];
    final whole = 'Missing ${names.join(', ')}';
    final shorter = [
      for (var shown = names.length - 1; shown > 0; shown--)
        'Missing ${names.take(shown).join(', ')} '
            'and ${names.length - shown} more',
    ];
    return [
      whole,
      // The words for the rest can take more room than the last names.
      ...shorter.where((words) => words.length < whole.length),
      '${names.length} unanswered here',
    ];
  }

  Widget _underWay(BuildContext context, GapStop stop) {
    final counted = '${round.number}/${round.count}';
    final reply = stop.reply;
    final at = reply == null
        ? counted
        : '$counted · ${reply.number} ${displaySan(context, reply.san)}';
    final answered = round.answered;
    return _Line(
      words: [
        if (answered) ...[
          '$at · Add more, or continue',
          '$at answered',
        ] else ...[
          if (reply != null)
            '$at, played ${percentOf(reply.share)} · Play your answer',
          '$at · Play your answer',
          '$at · Your move',
        ],
        at,
      ],
      buttons: [
        if (!(answered && round.last))
          OutlinedButton(onPressed: round.end, child: const Text('Done')),
        if (answered)
          FilledButton(
            onPressed: round.next,
            child: Text(round.last ? 'Finish' : 'Continue'),
          )
        else if (!round.last)
          OutlinedButton(onPressed: round.next, child: const Text('Skip')),
      ],
    );
  }
}

/// [words], the longest that fit, and [buttons] at the end of the line, which
/// go under them where there is no room beside.
class _Line extends StatelessWidget {
  const _Line({required this.words, required this.buttons});

  final List<String> words;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) {
    final said = Tooltip(
      message: words.first,
      child: LongestFit(choices: words, style: bodySmallInk(Theme.of(context))),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Space.m,
            vertical: Space.xs,
          ),
          child: LayoutBuilder(
            builder: (context, room) =>
                room.maxWidth < gapStripBreak * textScaleOf(context)
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: Space.xs,
                    children: [
                      said,
                      Wrap(
                        spacing: Space.s,
                        runSpacing: Space.xs,
                        children: buttons,
                      ),
                    ],
                  )
                : Row(
                    spacing: Space.s,
                    children: [
                      Expanded(child: said),
                      ...buttons,
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}
