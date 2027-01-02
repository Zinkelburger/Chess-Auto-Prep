import 'dart:math' show max, min;

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/openings.dart';
import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/game_listing.dart';
import '../../chess/pgn/game_summary.dart';
import '../../chess/pgn/game_text.dart' show isFinishedResult;
import '../../chess/pgn/game_tree.dart' show GameTree;
import '../../chess/pgn/study.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart' show wordsWidth;
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../document/document_session.dart';
import '../explorer/opening_names.dart';
import 'line_folds.dart' show foldSideLines, openSideLines;

/// What is open, at the top of the moves the way a book heads a game: the
/// name and how it ended, and on one quiet line under it where it was played,
/// or the chapter a course's line is in, and its opening; for a merged
/// chapter which side it is played from and how much of the file it holds.
/// The side is written, not switched: it is asked once, when a file does not
/// say, and changed from the Repertoire menu after that.
///
/// Players are named in full where that fits on the line, else by their
/// surnames; all of it is on hover. The opening is the position's on the
/// board, as lila names it ([openingLine]). It shares its line, which every
/// game has, so moving through a game never moves what is under it.
///
/// Nothing about saving is said here. Reading a file is not editing it, and
/// the save state belongs to the edit strip that appears when editing does.
class ReadingHeader extends StatelessWidget {
  const ReadingHeader({
    super.key,
    required this.session,
    required this.openings,
    this.byChapter = _no,
    this.folds = true,
  });

  final DocumentSession session;
  final OpeningNames openings;

  /// Whether a game is headed by its chapter's name, as the list and the tab
  /// of a study call it, with its players under that.
  final bool Function() byChapter;
  static bool _no() => false;

  /// Whether the moves under it are the session's, for the heading to end in
  /// the button that folds their side lines.
  final bool folds;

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
            padding: const EdgeInsets.symmetric(vertical: Space.l),
            child: Text('Open a chapter', style: text.bodySmall),
          );
        }
        final words = _words(
          chapter,
          byChapter: byChapter(),
          answerHidden: session.shownTo != null,
        );
        final opening = chapter.game == null
            ? null
            : openingLine(
                openings.book,
                chapter,
                session.cursor.value,
                answerHidden: session.shownTo != null,
              );
        // The moves have their own inset at the sides too.
        return Padding(
          padding: const EdgeInsets.only(top: Space.s, bottom: Space.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _Title(words)),
                  if (folds) _FoldAll(session: session),
                ],
              ),
              const SizedBox(height: tightInset),
              _PlaceAndOpening(words: words, opening: opening),
            ],
          ),
        );
      },
    );
  }
}

/// What heads the moves: the [title], [short] where there is no room for it
/// on one line, how the game ended, and the [place] under them. [whole] is
/// the place uncut.
typedef _Words = ({
  String title,
  String short,
  String result,
  String place,
  String whole,
});

class _Title extends StatelessWidget {
  const _Title(this.words);

  final _Words words;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final (:title, :short, :result, place: _, whole: _) = words;
    final after = result.isEmpty ? '' : '  $result';
    return LayoutBuilder(
      builder: (context, room) {
        final fits =
            title == short ||
            wordsWidth(context, '$title$after', text.titleMedium) <=
                room.maxWidth;
        return Tooltip(
          message: title,
          child: Text.rich(
            TextSpan(
              text: fits ? title : short,
              children: [
                if (result.isNotEmpty)
                  TextSpan(
                    text: after,
                    style: text.bodyMedium?.copyWith(
                      color: text.bodySmall?.color,
                    ),
                  ),
              ],
            ),
            style: text.titleMedium,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        );
      },
    );
  }
}

/// The game's main line alone, and everything again; nothing in a game that
/// has no other.
class _FoldAll extends StatefulWidget {
  const _FoldAll({required this.session});

  final DocumentSession session;

  @override
  State<_FoldAll> createState() => _FoldAllState();
}

class _FoldAllState extends State<_FoldAll> {
  /// The tree last looked through for a variation, and whether it has one.
  GameTree? _tree;
  bool _forks = false;

  bool _hasForks(GameTree? tree) {
    if (!identical(tree, _tree)) {
      _tree = tree;
      _forks = tree?.hasVariations ?? false;
    }
    return _forks;
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasForks(widget.session.tree)) return const SizedBox.shrink();
    final folds = widget.session.cursor.folds;
    return ListenableBuilder(
      listenable: folds,
      builder: (context, _) => ToolButton(
        icon: folds.allFolded ? AppIcons.unfoldAll : AppIcons.foldAll,
        size: IconSize.menu,
        extent: const Size.square(Space.xl),
        tooltip: folds.allFolded ? openSideLines : foldSideLines,
        onPressed: () => folds.turnAll(folded: !folds.allFolded),
      ),
    );
  }
}

/// The place and the opening on one line: each whole where there is room for
/// both, else neither with less than half of it.
class _PlaceAndOpening extends StatelessWidget {
  const _PlaceAndOpening({required this.words, required this.opening});

  final _Words words;

  /// Empty for a game with no name for its opening, null where a game is not
  /// what is read.
  final String? opening;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    final opening = this.opening;
    final place = words.place;
    Widget line(String said, {Key? key, String? whole}) => Tooltip(
      message: whole ?? said,
      child: Text(
        said,
        key: key,
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    if (opening == null) return line(place);
    return LayoutBuilder(
      builder: (context, room) {
        final joint = place.isEmpty || opening.isEmpty ? '' : ' · ';
        final left =
            room.maxWidth -
            (joint.isEmpty ? 0 : wordsWidth(context, joint, style));
        final forPlace = wordsWidth(context, place, style);
        final forOpening = wordsWidth(context, opening, style);
        final most = max(left / 2, left - forOpening);
        return Row(
          children: [
            if (place.isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: min(forPlace, max(0, most)),
                ),
                child: line(place, whole: words.whole),
              ),
            if (joint.isNotEmpty) Text(joint, style: style),
            Expanded(
              child: line(opening, key: const ValueKey('reading-opening')),
            ),
          ],
        );
      },
    );
  }
}

/// The words over [chapter]: a merged chapter's name, with the side it is
/// played from and how much of the file it holds; one game of a file by its
/// players, a course's line by its title, or [byChapter] by its chapter's
/// name, with its players under that. The result waits while the answer is
/// hidden: it says what is coming.
_Words _words(
  Chapter chapter, {
  required bool byChapter,
  required bool answerHidden,
}) {
  _Words named(String name, {String place = ''}) =>
      (title: name, short: name, result: '', place: place, whole: place);
  final index = chapter.game;
  if (index == null) {
    final side = chapter.side == Side.white ? 'White' : 'Black';
    return named(chapter.name, place: '$side · ${_lineCount(chapter)}');
  }
  if (index >= chapter.lines.length) return named(chapter.name);
  final line = chapter.lines[index];
  // Only where the file is listed already: a heading does not read a whole
  // collection. Elsewhere a line without a result may be a course's.
  final listing = GameListing.madeFor(chapter.lines);
  final game =
      listing?.rows[index] ??
      summarizeGame(line, index: index, titled: !isFinishedResult(line.result));
  final result = answerHidden ? '' : game.result;
  final study = byChapter
      ? shownChapterName(
          studyChapterName(
            line,
            index: index,
            study: studyNameIn(chapter.lines),
          ),
          game,
        )
      : null;
  // Empty parts are left out rather than written as `?`.
  String joined(List<String> parts) =>
      parts.where((part) => part.isNotEmpty).join(' · ');
  if (study != null) {
    final players = game.fullTitle == study ? '' : game.fullTitle;
    return (
      title: study,
      short: study,
      result: result,
      place: joined([if (game.players != null) players, game.shownSetting]),
      whole: joined([if (game.players != null) players, game.setting]),
    );
  }
  final inChapter = listing?.chapterOf?[index];
  final place = inChapter == null || inChapter == game.title ? null : inChapter;
  return (
    title: game.fullTitle,
    // Under its chapter in the list, a line drops the chapter's name; here
    // it has the whole of its title.
    short: place == null ? game.shortTitle : game.fullTitle,
    result: result,
    place: place ?? game.shownSetting,
    whole: place ?? game.setting,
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
