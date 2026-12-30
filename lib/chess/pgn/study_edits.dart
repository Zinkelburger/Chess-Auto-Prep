import 'package:dartchess/dartchess.dart' show Side;

import '../fen.dart';
import 'chapter.dart';
import 'chapter_edit.dart';
import 'chapter_line.dart';
import 'game_text.dart';
import 'game_tree.dart';
import 'games_written.dart';
import 'line_id_pins.dart';
import 'pgn_reader.dart';
import 'rewrite_gate.dart';
import 'study.dart';

/// Editing a study's chapters: pure functions from one [Chapter] to the next.
///
/// A study's chapters are the games of its file, so adding, renaming,
/// reordering and deleting one are all edits to the file's game list. Each
/// says what it did to that list, because the store checks a save against
/// what the edit declared and nothing else.

/// A new chapter at the end of the study, which is what the file's game
/// order means by last, and the focus moved onto it. [moves] are its moves
/// from [root], when it is made from a board that has some.
ChapterEdit addChapter(
  Chapter chapter, {
  required String study,
  required String name,
  required Side orientation,
  Fen root = Fen.initial,
  GameTree? moves,
  String? seed,
}) => addChapters(
  chapter,
  study: study,
  seed: seed,
  drafts: [
    ChapterDraft(
      name: name,
      orientation: orientation,
      moves: moves ?? GameTree(rootFen: root),
    ),
  ],
);

/// [drafts] as new chapters at the end of the study, in order, with the
/// focus on the first of them. A draft with no name is called `Chapter N`.
///
/// Every game already in the file is kept byte for byte; only the one that
/// was last gains the whitespace that separates it from the next. A draft
/// keeps its Lichess chapter only when it is that chapter, not a copy of
/// it, and no chapter before it in the study names the same one. With
/// [seed], the command's name, a draft that brings no `[LineID]` is given
/// one of its own (see [newVariationId]).
ChapterEdit addChapters(
  Chapter chapter, {
  required String study,
  required List<ChapterDraft> drafts,
  Object Function(String url)? linkOf,
  String? seed,
}) {
  if (chapter.lines.lastOrNull?.endsInComment ?? false) {
    return const ChapterEditRefused(_openCommentReason);
  }
  final ending = _endingIn(chapter);
  var lines = chapter.lines;
  final ids = {
    for (final line in lines) ?line.lineId,
    for (final draft in drafts)
      for (final tag in draft.tags.whereType<PgnTag>())
        if (tag.key == 'LineID') tag.value.trim(),
  };
  // One chapter of a study per Lichess chapter: the first to name it.
  // [linkOf] says which chapter an address names, however it is spelled.
  Object? link(List<PgnHeader> tags) => switch (tagValue(tags, _chapterUrl)) {
    final url? => linkOf?.call(url) ?? url,
    null => null,
  };
  final linked = {for (final line in lines) ?link(line.tags)};
  for (final draft in drafts) {
    final name = draft.name.trim().isEmpty
        ? nextChapterName(studyChapters(lines))
        : draft.name.trim();
    final names = link(draft.tags);
    final text = studyChapterText(
      draft,
      study: study,
      name: name,
      ending: ending,
      keepChapterUrl:
          draft.keepChapterUrl && (names == null || linked.add(names)),
      lineId: seed == null || idHeaderAt(draft.tags) >= 0
          ? null
          : _taken(ids, newVariationId(seed, lines.length, ids)),
    );
    final read = readGame(text);
    if (read.issues.isNotEmpty || read.tree == null) {
      return ChapterEditRefused(
        '"$name" cannot be written as a chapter: '
        '${read.issues.firstOrNull?.detail ?? 'it is not a position'}.',
      );
    }
    final added = ChapterLine.of(read, text: text, trailer: '');
    lines = _withNewGameAtTheEnd(lines, added, ending);
  }
  final before = chapter.lines.length;
  return ChapterEdited(
    withLines(chapter, lines, game: before),
    GamesArranged.of(GamesWritten(appended: drafts.length), before: before),
  );
}

/// The chapter at [index] under another name, with the study's own tags
/// written again and every other tag of that game kept.
ChapterEdit renameChapter(
  Chapter chapter, {
  required String study,
  required int index,
  required String name,
}) => _retagged(chapter, study: study, index: index, name: name);

/// The chapter at [index] facing [orientation]. The board turns with it when
/// it is the chapter on screen, because the board faces [Chapter.side] and
/// that is read from this tag.
ChapterEdit setChapterOrientation(
  Chapter chapter, {
  required String study,
  required int index,
  required Side orientation,
}) => _retagged(chapter, study: study, index: index, orientation: orientation);

/// The chapter at [index] moved [by] places, one at a time through the row
/// menu. A move past either end changes nothing.
ChapterEdit moveChapter(
  Chapter chapter, {
  required int index,
  required int by,
}) {
  final to = index + by;
  if (!_holds(chapter, index) || !_holds(chapter, to)) {
    return ChapterEditRefused(
      by < 0
          ? 'That chapter is already first.'
          : 'That chapter is already last.',
    );
  }
  final order = [for (var i = 0; i < chapter.lines.length; i++) i];
  order.insert(to, order.removeAt(index));
  return _inOrder(chapter, order);
}

/// The study without the chapter at [index]. The last chapter stays: a study
/// with no chapters is a file with no games, which nothing could open again.
ChapterEdit deleteChapter(Chapter chapter, {required int index}) {
  if (chapter.lines.length <= 1) {
    return const ChapterEditRefused('A study needs at least one chapter.');
  }
  if (!_holds(chapter, index)) {
    return const ChapterEditRefused('That chapter is no longer in the study.');
  }
  final order = [
    for (var i = 0; i < chapter.lines.length; i++)
      if (i != index) i,
  ];
  return _inOrder(chapter, order);
}

/// The chapter at [index] with the study's six tags written again from what
/// it says now, [name] and [orientation] overriding what the file holds.
ChapterEdit _retagged(
  Chapter chapter, {
  required String study,
  required int index,
  String? name,
  Side? orientation,
}) {
  if (!_holds(chapter, index)) {
    return const ChapterEditRefused('That chapter is no longer in the study.');
  }
  final line = chapter.lines[index];
  final tree = line.tree;
  if (tree == null || !line.isWhole) {
    return const ChapterEditRefused(
      'That chapter was not read whole, so it keeps the text it has.',
    );
  }
  final written = rewritten(
    line,
    tree,
    tags: withStudyTags(
      line.tags,
      study: study,
      chapter: name ?? studyChapterName(line, index: index, study: study),
      orientation: orientation ?? studyOrientation(line),
      root: tree.rootFen,
    ),
  );
  return gameRewritten(
    chapter,
    index,
    written,
    refusal: (reason) => 'The chapter could not be written: $reason.',
  );
}

/// The study holding its games in [order], each byte for byte as it is now,
/// with the same chapter on the board ([stillShowing]).
///
/// The whitespace stays where the file had it rather than travelling with
/// the game that moved, so a file written with CRLF, or one that ends
/// without a newline, comes back the way it went in.
ChapterEdit _inOrder(Chapter chapter, List<int> order) {
  final moved = [for (final from in order) chapter.lines[from]];
  if (swallowsAGame(chapter, moved)) {
    return const ChapterEditRefused(_openCommentReason);
  }
  return ChapterEdited(
    withLines(
      chapter,
      spacedAsBefore(chapter, moved),
      game: stillShowing(chapter, order) ?? 0,
    ),
    GamesArranged(order: order, before: chapter.lines.length),
  );
}

/// The games [was] with [added] after them, in a file whose lines end with
/// [ending].
///
/// The game that was last gains only what it needs to stop the new game's
/// first header running onto its last line, in the whitespace this file
/// already puts between two games — so a CRLF study stays CRLF. What the
/// file ended with becomes what it ends with again, after the new game.
///
/// It works on the list alone, so adding many chapters builds the study's
/// tree once, not once per chapter.
List<ChapterLine> _withNewGameAtTheEnd(
  List<ChapterLine> was,
  ChapterLine added,
  String ending,
) {
  if (was.isEmpty) return [added.spacedBy(ending)];
  return [
    for (final (index, line) in was.indexed)
      // The game that was last is now followed by another, so it takes the
      // whitespace this file puts between two games.
      index == was.length - 1
          ? line.spacedBy(_betweenGames(was, ending))
          : line,
    added.spacedBy(was.last.trailer),
  ];
}

/// The whitespace [was] already has between two games, or a blank line in
/// [ending] when it has only one game to look at.
String _betweenGames(List<ChapterLine> was, String ending) =>
    was.length > 1 ? was.first.trailer : '$ending$ending';

/// The line ending this file is written with, read from the whitespace it
/// already has rather than assumed.
String _endingIn(Chapter chapter) {
  for (final line in chapter.lines) {
    if (line.trailer.contains('\r\n') || line.separator.contains('\r\n')) {
      return '\r\n';
    }
    if (line.tags.any((tag) => tag.trailer.contains('\r\n'))) return '\r\n';
  }
  return '\n';
}

bool _holds(Chapter chapter, int index) =>
    index >= 0 && index < chapter.lines.length;

const _chapterUrl = 'ChapterURL';

const _openCommentReason =
    'The last chapter has a comment that is never closed, so nothing can go '
    'after it.';

String _taken(Set<String> ids, String id) {
  ids.add(id);
  return id;
}
