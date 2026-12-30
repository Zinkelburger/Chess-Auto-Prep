import 'chapter.dart';
import 'chapter_line.dart';
import 'games_written.dart';
import 'rewrite_gate.dart';

/// What an edit that may move, remove or rewrite whole games did.
///
/// Typed rather than thrown, and never a chapter on its own: the games the
/// edit wrote are half of the answer, because the store refuses a save that
/// cannot say what it is changing.
sealed class ChapterEdit {
  const ChapterEdit();
}

/// The chapter after the edit, and where each of its games came from.
final class ChapterEdited extends ChapterEdit {
  const ChapterEdited(this.chapter, this.games);

  final Chapter chapter;
  final GamesArranged games;
}

/// The edit would leave the file as it is, so nothing is written.
final class ChapterUnchanged extends ChapterEdit {
  const ChapterUnchanged();
}

/// The edit cannot be made without losing something the file holds.
/// [reason] is one plain English sentence fragment for the user.
final class ChapterEditRefused extends ChapterEdit {
  const ChapterEditRefused(this.reason);

  final String reason;
}

/// [chapter] with its game at [index] as [written] has it and every other
/// byte for byte, or refused for the reason the gate gave, put as [refusal]
/// puts it.
ChapterEdit gameRewritten(
  Chapter chapter,
  int index,
  LineRewrite written, {
  String Function(String reason)? refusal,
}) => switch (written) {
  LineRefused(:final reason) => ChapterEditRefused(
    refusal?.call(reason) ?? reason,
  ),
  LineRewritten(:final line) => ChapterEdited(
    withLine(chapter, index, line),
    GamesArranged.of(
      GamesWritten(rewritten: {index}),
      before: chapter.lines.length,
    ),
  ),
};

/// What a game that reading could not take whole refuses with. It keeps its
/// own bytes, so an edit that would have to write it again does not happen.
const lineNotWholeReason = 'a line in the way could not be read in full';

/// What an edit that would write a game after one that
/// [ChapterLine.endsInComment] refuses with.
const openCommentReason =
    'a comment in the last game is never closed, so nothing can go after it';

/// Whether writing [after], the games an edit of [before] leaves, would put a
/// game after one that ends inside a comment. Only the last game of [before]
/// can be that one, so no other game is read to find out.
bool swallowsAGame(Chapter before, List<ChapterLine> after) {
  final last = before.lines.lastOrNull;
  return last != null &&
      last.endsInComment &&
      after.take(after.length - 1).any((line) => line.text == last.text);
}
