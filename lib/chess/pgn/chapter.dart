import 'dart:isolate';

import 'package:dartchess/dartchess.dart' show Side;

import '../fen.dart';
import 'chapter_heading.dart';
import 'chapter_line.dart';
import 'game_listing.dart';
import 'game_text.dart';
import 'game_tree.dart';
import 'pgn_issue.dart';
import 'pgn_reader.dart';
import 'study.dart';
import 'tree_merge.dart';

/// A repertoire chapter: the file's preamble, its games, and every game
/// from the same starting position merged into one tree.
///
/// A chapter file is a multi-game PGN where each game is one line, with a
/// `// Color: Black` comment line above the first game saying whose
/// repertoire it is. Games that start somewhere else stay in [lines]
/// untouched and are not part of [tree].
///
/// A study file is the same thing read differently: every game is a chapter
/// of its own, so one of them is the tree and the rest are only listed.
/// [game] says which, and everything below — the tree, the orientation, the
/// counts, which games an edit may write — follows from it. That is the
/// whole difference between the two modes: one document, one session, one
/// board, and a file that says whether the games belong together.
final class Chapter {
  const Chapter({
    required this.name,
    required this.side,
    required this.preamble,
    required this.lines,
    required this.tree,
    this.game,
    this.sideStated = true,
    this.lineIds,
  });

  final String name;

  /// The side the repertoire is for; also the board orientation.
  final Side side;

  /// Whether the file says which side it is for. One that does not is read
  /// as White, and the app asks the user once and writes the answer down.
  final bool sideStated;

  /// The `//` metadata above the first game, verbatim.
  final String preamble;

  final List<ChapterLine> lines;

  final GameTree tree;

  /// The one game of the file [tree] is, counting from zero, or null when
  /// every game from the same position is merged into it.
  final int? game;

  /// The id each of [lines] is trained under, when the chapter is one part
  /// of a file (a `SectionView`): an id depends on the game's place in the
  /// file, which the chapter's own list no longer says. Null when the
  /// chapter is its whole file and the ids follow from [lines].
  final List<String?>? lineIds;

  /// The games [tree] is about: all of them, or the one [game] names.
  List<ChapterLine> get treeGames {
    final index = game;
    if (index == null) return lines;
    return index >= 0 && index < lines.length ? [lines[index]] : const [];
  }

  /// Everything no game of [treeGames] could carry into the model, in file
  /// order.
  List<ChapterIssue> get issues => [
    for (final (index, line) in lines.indexed)
      if (game == null || game == index)
        for (final issue in line.issues)
          ChapterIssue(game: index, issue: issue),
  ];

  /// [line]'s own moves when it is one of the games merged into [tree]; null
  /// when it starts somewhere else, could not be read at all, or is another
  /// chapter of the same file.
  GameTree? treeInChapter(ChapterLine line) {
    if (game != null && !treeGames.any((other) => identical(other, line))) {
      return null;
    }
    final lineTree = line.tree;
    return lineTree != null && lineTree.rootFen == tree.rootFen
        ? lineTree
        : null;
  }

  /// [line]'s own moves when an edit may write the game again: it is merged
  /// into [tree] and reading it lost nothing. Null for a game that has to
  /// keep its bytes, which an edit refuses rather than truncates.
  GameTree? writableTree(ChapterLine line) =>
      line.isWhole ? treeInChapter(line) : null;

  /// Whether [line] is one of the games merged into [tree].
  bool isInTree(ChapterLine line) => treeInChapter(line) != null;

  /// Games merged into [tree].
  int get gameCount => treeGames.where(isInTree).length;

  /// Games nothing could read.
  int get unreadableGames =>
      treeGames.where((line) => line.tree == null).length;

  /// Games that were read but keep their own bytes, because writing them
  /// again would not give back everything they hold.
  int get protectedGames =>
      treeGames.where((line) => line.tree != null && !line.isWhole).length;

  /// Games left out because their root position differs from the chapter's.
  int get skippedGames => treeGames.length - gameCount - unreadableGames;
}

/// An issue with the game at [game] of the chapter file, counting from zero.
final class ChapterIssue {
  const ChapterIssue({required this.game, required this.issue});

  final int game;
  final PgnIssue issue;

  @override
  String toString() => 'game $game, $issue';
}

/// [text] as a chapter, read where the screen does not wait for it.
///
/// A small chapter is parsed here and now; a large one — a generated book
/// of thousands of lines — on another isolate, so opening it never holds the
/// window. Same result either way.
/// [game] reads one game of the file as the whole chapter, which is what a
/// study chapter is; null merges the games as a repertoire chapter does.
Future<Chapter> readChapter({
  required String name,
  required String text,
  int? game,
}) => text.length < readOffThreadFrom
    ? Future.value(parseChapter(name: name, text: text, game: game))
    : Isolate.run(() => parseChapter(name: name, text: text, game: game));

/// [text] as a chapter showing its game [game], back as soon as that game
/// can be shown and the others listed.
///
/// A file of thousands of games takes seconds to read whole, nearly all of
/// it replaying moves of games nobody is looking at. So a large file is cut
/// into its games and only their headers and results are read before this
/// answers; the game on the board reads its own moves when they are asked
/// for ([ChapterLine.unread]). The moves of every game are read meanwhile on
/// another isolate and handed to the same lines when they are done, and
/// [movesBeingRead] says when that is, for whoever needs them all.
///
/// The trees of a file's games take some forty times its size in memory, so
/// of a file longer than [readEveryGameUpTo] only the games somebody asks
/// for are read; a search or an index over all of them reads their main
/// lines and keeps no trees (`workspace/explorer/main_lines_read.dart`).
///
/// The chapter is the one [readChapter] gives. A small file is read whole.
Future<Chapter> readChapterShowing({
  required String name,
  required String text,
  required int game,
  int everyGameUpTo = readEveryGameUpTo,
}) async {
  if (text.length < readOffThreadFrom) {
    return parseChapter(name: name, text: text, game: game);
  }
  // A read that fails leaves each game to read its own moves, which gives
  // the same answer later: nothing is waited on that cannot be done here.
  final moves = text.length <= everyGameUpTo
      ? (Isolate.run(() => _gamesRead(text))..ignore())
      : null;
  final (:shown, :listing) = await Isolate.run(
    () => _headsRead(name, text, game),
  );
  final lines = shown.lines;
  GameListing.keep(lines, listing);
  if (moves != null) {
    final taken = _take(lines, moves);
    for (final line in lines) {
      _reading[line] = taken;
    }
  }
  return shown;
}

/// The longest file, in characters, that [readChapterShowing] goes on to
/// read every game of: about ten thousand games.
const readEveryGameUpTo = 8 * 1024 * 1024;

/// Whether the games of [lines] nobody has read come to more than is read
/// on the calling isolate, so that asking every line for its moves would
/// hold the window. [but] leaves out a line for which it answers true.
bool manyUnread(List<ChapterLine> lines, {bool Function(ChapterLine)? but}) {
  var unread = 0;
  for (final line in lines) {
    if (line.isRead || (but?.call(line) ?? false)) continue;
    unread += line.text.length;
    if (unread >= readOffThreadFrom) return true;
  }
  return false;
}

/// The reading on its way to each line made by [readChapterShowing].
final _reading = Expando<Future<void>>('moves being read');

/// Completes when the moves on their way to [lines] from another isolate
/// have arrived; null when none are, and asking each line for its moves
/// costs only what it has not read. Work over every game's moves waits for
/// this rather than read them here, a game at a time, while the same
/// reading is about to be handed over.
Future<void>? movesBeingRead(List<ChapterLine> lines) {
  final waits = <Future<void>>{
    for (final line in lines)
      if (!line.isRead) ?_reading[line],
  };
  return waits.isEmpty ? null : Future.wait(waits);
}

Future<void> _take(
  List<ChapterLine> lines,
  Future<List<GameRead>> moves,
) async {
  try {
    final read = await moves;
    for (final (index, line) in lines.indexed) {
      line.take(read[index]);
    }
  } on Object {
    // See [readChapterShowing]: the lines read themselves.
  }
}

/// The lines are made here, off the calling isolate, because each one
/// without a `Result` header lexes its moves for [ChapterLine.result].
/// The game to be shown is read here as well, and what a list says about
/// the games is worked out: a long game's moves or thirty thousand rows
/// would hold the window that asked.
({Chapter shown, GameListing listing}) _headsRead(
  String name,
  String text,
  int game,
) {
  final document = splitChapterText(text);
  final lines = List<ChapterLine>.unmodifiable([
    for (final span in document.games)
      ChapterLine.unread(
        tags: readHeaders(span.text),
        text: span.text,
        trailer: span.trailer,
      ),
  ]);
  return (
    shown: _built(
      name: name,
      preamble: document.preamble,
      lines: lines,
      game: game,
    ),
    listing: GameListing.of(lines),
  );
}

List<GameRead> _gamesRead(String text) => [
  for (final span in splitChapterText(text).games) readGame(span.text),
];

/// Below this many characters or bytes, work that reads every one of them —
/// parsing a chapter, decoding a file, encoding and hashing text, comparing
/// two versions game by game — is done on the calling isolate: the trip to
/// another one costs more than the work.
const readOffThreadFrom = 64 * 1024;

Chapter parseChapter({required String name, required String text, int? game}) {
  final document = splitChapterText(text);
  final lines = <ChapterLine>[];
  for (final span in document.games) {
    lines.add(
      ChapterLine.of(
        readGame(span.text),
        text: span.text,
        trailer: span.trailer,
      ),
    );
  }
  return _built(
    name: name,
    preamble: document.preamble,
    lines: List.unmodifiable(lines),
    game: game,
  );
}

/// [chapter] with [lines] in its place and its tree built again.
///
/// [preamble] replaces the metadata block, which adding the first game to a
/// chapter that had none needs: the new game has to start on its own line.
/// [game] moves the focus, which reordering or removing a study's chapters
/// does: the chapter the user is on keeps its place on screen while its
/// index in the file changes.
Chapter withLines(
  Chapter chapter,
  List<ChapterLine> lines, {
  String? preamble,
  int? game,
}) => _built(
  name: chapter.name,
  preamble: preamble ?? chapter.preamble,
  lines: List.unmodifiable(lines),
  game: game ?? chapter.game,
);

/// [chapter] with [line] in place of its game at [index].
Chapter withLine(Chapter chapter, int index, ChapterLine line) =>
    withLines(chapter, [...chapter.lines]..[index] = line);

/// Where the game on the board is once the file holds its games in [order],
/// or null when the chapter is the whole file and there is nothing to follow.
///
/// It is followed by which game it is, not by where it sat: moving or taking
/// out another must leave the same one on the board, or the next move played
/// is written into a game the user never opened. One that was taken out
/// leaves the board to the first game below it, else to the last.
int? stillShowing(Chapter chapter, List<int> order) {
  final showing = chapter.game;
  if (showing == null) return null;
  final moved = order.indexOf(showing);
  if (moved >= 0) return moved;
  final above = order.where((index) => index < showing).length;
  return above.clamp(0, order.length - 1);
}

/// [chapter] showing its game at [game], over the very same games.
///
/// Walking a file's games one after another changes which one is on the
/// board, not what the file holds, so the list is shared rather than copied
/// as [withLines] copies it: whoever keeps a result worked out from the
/// games — every game summarised for a list — can tell by identity that
/// they are still the ones it read.
Chapter withGame(Chapter chapter, int game) => _built(
  name: chapter.name,
  preamble: chapter.preamble,
  lines: chapter.lines,
  game: game,
  lineIds: chapter.lineIds,
);

/// [chapter], which shows one of its games, showing them all merged.
Chapter withEveryGame(Chapter chapter) => _built(
  name: chapter.name,
  preamble: chapter.preamble,
  lines: chapter.lines,
  game: null,
  lineIds: chapter.lineIds,
);

/// [lines] with the whitespace between games kept where the file had it.
///
/// A trailer separates one place in the file from the next, so an edit that
/// moves or removes games leaves the separators where they are rather than
/// carrying each one along with its game. The last place keeps the last
/// trailer the file had, which is what makes a file that ended without a
/// newline go on ending without one — and stops the game moved there from
/// running into the next game's first header.
List<ChapterLine> spacedAsBefore(Chapter chapter, List<ChapterLine> lines) {
  final was = chapter.lines;
  if (lines.isEmpty || was.isEmpty) return lines;
  return [
    for (final (index, line) in lines.indexed)
      line.spacedBy(
        index == lines.length - 1 ? was.last.trailer : was[index].trailer,
      ),
  ];
}

/// A chapter over [lines]: the tree is the one game [game] names, or every
/// game from the same position merged when it names none.
///
/// A focused game is taken as it is rather than merged with itself: merging
/// folds two siblings that play the same move into one, which is right for a
/// repertoire built from separate games and wrong for one game, where the
/// path the file wrote is the path the cursor walks.
///
/// [lines] is kept as it is given, so it has to be a list nobody can change.
Chapter _built({
  required String name,
  required String preamble,
  required List<ChapterLine> lines,
  required int? game,
  List<String?>? lineIds,
}) {
  final focused = game != null && game >= 0 && game < lines.length
      ? lines[game]
      : null;
  final stated = focused == null ? statedSide(preamble) : null;
  return Chapter(
    name: name,
    side: focused == null ? stated ?? Side.white : studyOrientation(focused),
    sideStated: focused != null || stated != null || sidesPerChapter(lines),
    preamble: preamble,
    lines: lines,
    tree: game == null
        ? mergeLines(lines, orElseFrom: readHeading(preamble).rootFen)
        : focused?.tree ?? const GameTree(rootFen: Fen.initial),
    game: game,
    lineIds: lineIds,
  );
}

/// Every game from the first readable game's position, folded in file order.
/// That game fixes the main line; later games can only add variations.
///
/// The root comes from the first game that could be read, not simply the
/// first game: one unreadable game at the top of a file would otherwise give
/// the chapter a position no other game shares and hide all of them. A file
/// with nothing readable in it has no position of its own, so it reads as an
/// empty chapter from [orElseFrom] — the heading's root, where a chapter made
/// for a position starts before its first line is written — and says so
/// through [Chapter.unreadableGames] and [Chapter.issues].
GameTree mergeLines(List<ChapterLine> lines, {Fen orElseFrom = Fen.initial}) {
  final trees = [for (final line in lines) line.tree].nonNulls;
  if (trees.isEmpty) return GameTree(rootFen: orElseFrom);
  final root = trees.first.rootFen;
  final shared = trees.where((tree) => tree.rootFen == root);
  return GameTree(
    rootFen: root,
    rootComment: shared.first.rootComment,
    children: shared.fold(
      const <MoveNode>[],
      (merged, tree) => mergeForests(merged, tree.children),
    ),
  );
}

/// [chapter] under another name.
///
/// A chapter is named after its file, so renaming the file renames it. The
/// `//` preamble is left as it is: it is the file's own record of what it was
/// called, and rewriting it would be an edit nobody asked for.
Chapter renamedChapter(Chapter chapter, String name) => Chapter(
  name: name,
  side: chapter.side,
  sideStated: chapter.sideStated,
  preamble: chapter.preamble,
  lines: chapter.lines,
  tree: chapter.tree,
  game: chapter.game,
  lineIds: chapter.lineIds,
);

/// [chapter] trained under [ids], one for each of its lines.
Chapter withLineIds(Chapter chapter, List<String?> ids) => Chapter(
  name: chapter.name,
  side: chapter.side,
  sideStated: chapter.sideStated,
  preamble: chapter.preamble,
  lines: chapter.lines,
  tree: chapter.tree,
  game: chapter.game,
  lineIds: List.unmodifiable(ids),
);

/// The exact text of the game [chapter] is showing, or null when it shows
/// every game merged and there is no one game to follow.
String? showingGameText(Chapter? chapter) {
  final game = chapter?.game;
  if (chapter == null || game == null) return null;
  return game < chapter.lines.length ? chapter.lines[game].text : null;
}

/// [chapter] showing the game whose text is [text], wherever it now sits.
///
/// A version the user has just taken back can hold the chapters in another
/// order — an undo takes back the move or the delete that arranged them — so
/// the game is found by its own bytes rather than by the index it had a
/// moment ago. A game this version does not hold leaves the board where the
/// index points, which is the nearest thing to where the user was.
Chapter showingGame(Chapter chapter, String? text) {
  if (text == null || chapter.game == null) return chapter;
  final at = chapter.lines.indexWhere((line) => line.text == text);
  if (at < 0 || at == chapter.game) return chapter;
  return withGame(chapter, at);
}

/// [chapter] played from the other side of the board.
///
/// The side is not a field of the games; it is one `//` line above them, so
/// changing it rewrites that line and leaves every game exactly as it is.
Chapter withSide(Chapter chapter, Side side) => Chapter(
  name: chapter.name,
  side: side,
  preamble: preambleWithSide(chapter.preamble, side),
  lines: chapter.lines,
  tree: chapter.tree,
);

/// [preamble] with its `// Color:` line saying [side].
///
/// Upserted in place: a file that has the line keeps everything around it
/// where it was, and one that has none — an imported PGN, a chapter an older
/// build wrote — gains it above whatever the preamble already said, which is
/// where [chapterSide] looks for it.
///
/// A byte-order mark the file starts with stays the first thing in it: it
/// belongs to the file, not to the line after it, and one written after
/// the colour line would be a stray character in the heading.
String preambleWithSide(String preamble, Side side) {
  final wanted = '// Color: ${side == Side.white ? 'White' : 'Black'}';
  final mark = preamble.startsWith('\uFEFF') ? '\uFEFF' : '';
  final rest = preamble.substring(mark.length);
  final lines = rest.split('\n');
  final at = lines.indexWhere((line) => line.trim().startsWith('// Color:'));
  if (at < 0) return '$mark$wanted\n$rest';
  // A file written on Windows ends that line with a carriage return, and the
  // line beside it keeps one: replacing the words is not a reason to change
  // how the heading ends its lines.
  lines[at] = lines[at].endsWith('\r') ? '$wanted\r' : wanted;
  return '$mark${lines.join('\n')}';
}

/// Whether [a] and [b] hold the same words, game by game, without writing
/// either file out: a large one would stall the window.
bool sameWords(Chapter a, Chapter b) {
  if (a.preamble != b.preamble || a.lines.length != b.lines.length) {
    return false;
  }
  for (final (i, line) in a.lines.indexed) {
    final other = b.lines[i];
    if (identical(line, other)) continue;
    if (line.text != other.text || line.trailer != other.trailer) return false;
  }
  return true;
}

/// A chapter file with no games yet: the `//` preamble and nothing else.
///
/// The colour line is the only record of which side the chapter is for, so it
/// is written before there are any moves to infer it from — when the side is
/// known. A chapter made with none is asked about once when it opens, and
/// the answer is written in then. The stamp is local time,
/// `2026-09-19 14:07:33`, as existing chapter files carry it, and nothing
/// reads it back; it is there for someone looking at the file. [rootMoves]
/// is where the chapter starts when that is not the start, written as a
/// `// Root:` line and read back by [readHeading].
String newChapterText({
  required String name,
  required Side? side,
  required DateTime created,
  List<String> rootMoves = const [],
}) =>
    '// $name\n'
    '${side == null ? '' : '// Color: ${side == Side.white ? 'White' : 'Black'}\n'}'
    '${rootLine(rootMoves)}'
    '// Created on ${created.toString().split('.').first}\n\n';

/// The chapter file again, byte for byte when nothing was edited.
String writeChapter(Chapter chapter) {
  final buffer = StringBuffer(chapter.preamble);
  for (final line in chapter.lines) {
    buffer
      ..write(line.text)
      ..write(line.trailer);
  }
  return buffer.toString();
}

/// `// Color: Black` anywhere above the first game reads as Black; anything
/// else, including no line at all, is White, which is how existing chapter
/// files mark their side.
///
/// The whole preamble is looked at, because a file can carry anything above
/// its first game and the colour line may be below it. Nothing below the
/// first game is, so asking a large chapter still costs only its heading.
Side chapterSide(String text) => statedSide(text) ?? Side.white;

/// The side the `// Color:` line above the first game names, or null when
/// there is no such line: the file has not said.
Side? statedSide(String text) {
  var at = 0;
  while (at < text.length) {
    var end = text.indexOf('\n', at);
    if (end < 0) end = text.length;
    if (isEventLine(text, at, end)) break;
    final line = text.substring(at, end).trim();
    at = end + 1;
    if (!line.startsWith('// Color:')) continue;
    final color = line.substring('// Color:'.length).trim().toLowerCase();
    return color == 'black' ? Side.black : Side.white;
  }
  return null;
}
