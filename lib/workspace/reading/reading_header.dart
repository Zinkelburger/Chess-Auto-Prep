import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/openings.dart';
import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/game_summary.dart';
import '../../chess/pgn/study.dart';
import '../../ui/theme.dart';
import '../document/document_session.dart';
import '../explorer/opening_names.dart';

/// What is open, at the top of the moves the way a book heads a game: the
/// name centred, and under
/// it who played it and where, or how much of the file a merged chapter
/// holds and which side it is played from. The side is written, not
/// switched: it is asked once, when a file does not say, and changed from
/// the Repertoire menu after that.
///
/// A game of a file has a third line, its opening, the way lila names the
/// position on the board: see [openingLine]. The line is there for every
/// game, empty when there is no name, so moving through a game never
/// moves what is under it.
///
/// Nothing about saving is said here. Reading a file is not editing it, and
/// the save state belongs to the edit strip that appears when editing does.
class ReadingHeader extends StatelessWidget {
  const ReadingHeader({
    super.key,
    required this.session,
    required this.openings,
    this.byChapter = _no,
  });

  final DocumentSession session;
  final OpeningNames openings;

  /// Whether a game is headed by its chapter's name, as the list and the tab
  /// of a study call it, with its players under that.
  final bool Function() byChapter;
  static bool _no() => false;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: Listenable.merge([session.anyChange, openings]),
      builder: (context, _) {
        if (session.isScratch) return const SizedBox.shrink();
        final chapter = session.chapter;
        if (chapter == null) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: readingCardInset),
            child: Text(
              'Open a chapter',
              style: text.bodySmall,
              textAlign: TextAlign.center,
            ),
          );
        }
        final (:title, :summary) = _words(
          chapter,
          byChapter: byChapter(),
          answerHidden: session.shownTo != null,
        );
        // The moves have their own inset at the sides too. The `+` of a
        // card that is one page sits in the top right corner, so the name
        // starts under it.
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.xl,
            Space.xl + Space.s,
            Space.xl,
            Space.l,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: text.titleMedium,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: Space.xs),
              if (summary.isNotEmpty)
                Text(
                  summary,
                  style: text.bodySmall,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                ),
              if (chapter.game != null)
                Text(
                  openingLine(
                    openings.book,
                    chapter,
                    session.cursor.value,
                    answerHidden: session.shownTo != null,
                  ),
                  key: const ValueKey('reading-opening'),
                  style: text.bodySmall,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The heading of [chapter] and the line under it: a merged chapter's name,
/// with the side it is played from and how much of the file it holds; one
/// game of a file by its players or its event, with its result and where it
/// was played, or [byChapter] by its chapter's name, with its players too.
/// The result waits while the answer is hidden: it says what is coming.
({String title, String summary}) _words(
  Chapter chapter, {
  required bool byChapter,
  required bool answerHidden,
}) {
  final index = chapter.game;
  if (index == null) {
    final side = chapter.side == Side.white ? 'White' : 'Black';
    return (title: chapter.name, summary: '$side · ${_lineCount(chapter)}');
  }
  if (index >= chapter.lines.length) return (title: chapter.name, summary: '');
  final line = chapter.lines[index];
  final game = summarizeGame(line, index: index);
  final named = byChapter
      ? studyChapterName(line, index: index, study: studyNameIn(chapter.lines))
      : null;
  return (
    title: named ?? game.title,
    // Empty parts are left out rather than written as `?`.
    summary: [
      if (named != null && game.players != null && game.players != named)
        game.players!,
      if (!answerHidden && game.result.isNotEmpty) game.result,
      if (game.setting.isNotEmpty) game.setting,
    ].join(' · '),
  );
}

/// How many games of the file the chapter holds: the games merged into the
/// tree, then the ones left out and why, because a chapter that shows fewer
/// lines than the file has must say so.
String _lineCount(Chapter chapter) {
  final lines = chapter.gameCount == 1
      ? '1 line'
      : '${chapter.gameCount} lines';
  final skipped = chapter.skippedGames == 0
      ? ''
      : ', ${chapter.skippedGames} from another position';
  final unreadable = chapter.unreadableGames == 0
      ? ''
      : ', ${chapter.unreadableGames} could not be read';
  // A line this app will not write is one the user should hear about before
  // they try to edit it, not after the edit is refused.
  final protected = chapter.protectedGames == 0
      ? ''
      : ', ${chapter.protectedGames} cannot be edited here';
  return '$lines$skipped$unreadable$protected';
}
