/// A PGN somebody else wrote, read as the chapters of a repertoire.
///
/// A repertoire chapter is one game per line, and every reader of one — the
/// trainer, the outline, the gap walk — follows each game's main line only.
/// A course or a study keeps most of its theory in brackets, so importing it
/// as written would train one line per chapter and lose the rest. The import
/// therefore writes each root-to-leaf path of a game as a game of its own,
/// once, so that what is on disk is exactly what every reader expects.
///
/// A file that carries chapters — a Lichess study export, where every game
/// is a chapter with its `ChapterName`; a Chessable course, where the games
/// of a chapter share a player header — becomes one chapter per title. One
/// that does not is one chapter.
///
/// Pure: text in, chapter texts out. Which folder they go into and what the
/// files are called is the library's business.
library;

import 'package:dartchess/dartchess.dart' show Side;

import '../fen.dart';
import 'chapter.dart';
import 'chapter_grouping.dart';
import 'chapter_heading.dart';
import 'chapter_line.dart';
import 'chapter_sections.dart';
import 'event_lines.dart';
import 'game_text.dart';
import 'game_tree.dart';
import 'line_id_pins.dart';
import 'pgn_issue.dart';
import 'pgn_reader.dart';

/// What an import found: the chapters to write, or nothing worth writing.
sealed class ImportRead {
  const ImportRead();
}

/// The chapters, in the order the file gave them, each holding at least one
/// line, and the side they appear to be for when the file said or the moves
/// made it plain. A study whose chapters name different sides has none: each
/// chapter is trained from its own.
final class ImportedChapters extends ImportRead {
  const ImportedChapters({
    required this.chapters,
    required this.lines,
    required this.side,
    this.heading = ChapterHeading.none,
  });

  final List<ImportedChapter> chapters;

  /// Lines over every chapter, each variation counted as its own.
  final int lines;

  /// Null when the file did not say and the moves did not make it plain, in
  /// which case the user is asked once when the chapter opens.
  final Side? side;

  /// Where the lines start and whether they are only proposed, when the file
  /// is a chapter of this app's that says so.
  final ChapterHeading heading;
}

/// Not one game with a move in it.
final class NothingToImport extends ImportRead {
  const NothingToImport();
}

/// One chapter to write: its title as the file gave it, and its text with
/// the `//` heading already on it.
final class ImportedChapter {
  const ImportedChapter({
    required this.title,
    required this.text,
    required this.lines,
  });

  final String title;
  final String text;
  final int lines;
}

/// Reads [text] as chapters. [created] is written into each heading.
ImportRead readImport(String text, {required DateTime created}) {
  final document = splitChapterText(withEventLines(text));
  final games = [
    for (final span in document.games) _Game(span.text, readGame(span.text)),
  ];
  if (!games.any((game) => game.hasMoves)) return const NothingToImport();
  final own = _isOwnFile(document.preamble);
  final grouping = own
      ? _ownGrouping(games, document.preamble)
      : _grouping(games);
  final heading = readHeading(document.preamble);
  final chapters = <ImportedChapter>[];
  var lines = 0;
  // A study names each chapter's side; one `// Color:` line for the file
  // would train every chapter from one side, so it is written only when
  // they agree. The lines that name none are read for theirs, and a side
  // they plainly play against the named one leaves the file asking.
  final named = {
    for (final game in games)
      if (game.hasMoves) ?game.side,
  };
  final fromMoves = inferredRepertoireSide([
    for (final game in games)
      if (game.hasMoves && !game.isComplete && game.side == null)
        game.read.tree!,
  ]);
  final side =
      statedSide(document.preamble) ??
      switch (named.length) {
        0 => fromMoves,
        1 when fromMoves == null || fromMoves == named.single => named.single,
        _ => null,
      };
  for (final group in grouping.groups) {
    final written = _Lines();
    for (final game in group.games) {
      final rootFen = game.read.tree?.rootFen.position ?? game.tag('FEN');
      if (!game.read.rewritable) {
        // Reading could not take it whole, so lines written from what it
        // did read would lose the rest — a move, a comment, the whole game
        // when its position is not one: it goes in as its own bytes, and the
        // chapter says what is wrong with it when it opens.
        written.keep(_closed(game), rootFen, whole: true);
        continue;
      }
      if (!game.hasMoves) {
        // In a file of this app's a game with no moves is a line whose moves
        // were deleted, or a chapter's introduction: its id, its words and
        // where it starts are the user's, and a restored version keeps them.
        if (own) written.keep(_closed(game), rootFen, whole: true);
        continue;
      }
      final whole = group.modelGames || game.isComplete;
      for (final line in whole ? [game.text] : _expanded(game, grouping)) {
        written.keep(line, rootFen, whole: whole);
      }
    }
    if (written.count == 0) continue;
    chapters.add(
      ImportedChapter(
        title: group.title,
        lines: written.count,
        text:
            '// ${group.title}\n'
            '${_heading(side, heading, created)}${written.text}',
      ),
    );
    lines += written.count;
  }
  if (chapters.isEmpty) return const NothingToImport();
  return ImportedChapters(
    chapters: chapters,
    lines: lines,
    side: side,
    heading: heading,
  );
}

/// [read]'s chapters as one course file: one heading, then every chapter's
/// lines in order, each naming its chapter in `[ChapterName]` and carrying
/// the `[LineID]` it is trained under, so no later edit or move can change
/// it. A file of one chapter is that chapter's own text, untagged — unless
/// some of its lines came naming a chapter and others not, which would read
/// as two.
///
/// A line whose headers cannot take a tag — nothing this import writes —
/// goes in as it was, and reads as the file's chapter of unnamed games.
String courseText(ImportedChapters read, {required DateTime created}) {
  if (read.chapters.length == 1) {
    final text = read.chapters.single.text;
    if (sectionsInText(text).length == 1) return text;
  }
  final lines = <ChapterLine>[];
  for (final chapter in read.chapters) {
    for (final line in parseChapter(name: '', text: chapter.text).lines) {
      lines.add(withSection(line, chapter.title) ?? line);
    }
  }
  final ids = trainedIds(lines);
  return [
    _heading(read.side, read.heading, created),
    for (final (index, line) in lines.indexed)
      '${_pinned(line, ids[index]).text}\n\n',
  ].join().replaceFirst(RegExp(r'\n+$'), '\n');
}

ChapterLine _pinned(ChapterLine line, String? id) =>
    id == null || line.lineId == id ? line : withIdHeader(line, id) ?? line;

/// The `//` lines every chapter file carries above its games, its name aside.
String _heading(Side? side, ChapterHeading heading, DateTime created) => [
  if (heading.draft) '// Draft\n',
  if (side != null) '// Color: ${side == Side.white ? 'White' : 'Black'}\n',
  rootLine(heading.rootMoves),
  '// Created on ${created.toString().split('.').first}\n\n',
].join();

/// [game]'s own bytes, with the comment nobody closed closed at its end: only
/// a file's last game can hold one, and a chapter written after it here would
/// be read as more of the comment.
String _closed(_Game game) =>
    game.read.issues.any((issue) => issue is UnterminatedComment)
    ? '${game.text}}'
    : game.text;

final class _Game {
  _Game(this.text, this.read);

  final String text;
  final GameRead read;

  bool get hasMoves => read.tree?.children.isNotEmpty ?? false;

  String? tag(String key) => tagValue(read.tags, key);

  /// The side a study chapter is trained from: its `TrainingSide` tag,
  /// else its `Orientation`.
  Side? get side => switch ((tag('TrainingSide') ?? tag('Orientation'))
      ?.trim()
      .toLowerCase()) {
    'white' => Side.white,
    'black' => Side.black,
    _ => null,
  };

  /// A game with a result is somebody's finished game: its brackets are
  /// annotation, not repertoire, and it is kept as it is. The result is the
  /// `Result` header, or the marker after the moves when there is none.
  bool get isComplete => isFinishedResult(tag('Result') ?? read.terminator);
}

// ---------------------------------------------------------------------------
// Which games belong together
// ---------------------------------------------------------------------------

final class _Group {
  _Group(this.title) : games = [];

  final String title;

  final List<_Game> games;

  /// A course's "Model Games" chapter holds whole games shown as
  /// illustration; they are kept whole rather than cut into lines.
  bool get modelGames => _modelGames.hasMatch(title);
}

final RegExp _modelGames = RegExp(r'\bmodel\s*games?\b', caseSensitive: false);

final class _Grouping {
  const _Grouping(
    this.groups, {
    required this.chapterKey,
    required this.titleKey,
  });

  final List<_Group> groups;

  /// The header the chapters are titled in, or null when there are none.
  final String? chapterKey;

  /// The header a line is titled in: where a sideline's branch label goes.
  final String titleKey;
}

/// The games under their chapter titles, in the order the titles first
/// appear; see [groupChapters].
_Grouping _grouping(List<_Game> games) {
  final grouping = groupChapters([
    for (final game in games) game.read.tags,
  ], isComplete: (index) => games[index].isComplete);
  final groups = <String, _Group>{};
  for (final (index, title) in grouping.titles.indexed) {
    groups.putIfAbsent(title, () => _Group(title)).games.add(games[index]);
  }
  return _Grouping(
    groups.values.toList(),
    chapterKey: grouping.chapterKey,
    titleKey: grouping.titleKey,
  );
}

/// The chapters of a file this app wrote: a version of a repertoire being
/// restored, or one passed on. They are the ones its `[ChapterName]`s say,
/// and a file with none is the one chapter its heading names. Its lines'
/// names are not a course's chapter titles, however often one repeats.
_Grouping _ownGrouping(List<_Game> games, String preamble) {
  if (games.any(
    (game) => game.tag('ChapterName')?.trim().isNotEmpty ?? false,
  )) {
    return _grouping(games);
  }
  final title = _headingName(preamble) ?? defaultChapterTitle;
  return _Grouping(
    [_Group(title)..games.addAll(games)],
    chapterKey: null,
    titleKey: 'Black',
  );
}

/// Whether [preamble] is the heading this app writes above a chapter's games.
bool _isOwnFile(String preamble) => _headingLines(preamble).any(
  (line) => line.startsWith('// Created on ') || line.startsWith('// Color:'),
);

/// The chapter's name: the heading's first line, unless that is one of the
/// lines that say something else.
String? _headingName(String preamble) {
  final first = _headingLines(preamble).firstOrNull;
  if (first == null || !first.startsWith('// ')) return null;
  final name = first.substring(3).trim();
  final says = RegExp(r'^(Draft$|Created on |(Color|Root|Chapter):)');
  return name.isEmpty || says.hasMatch(name) ? null : name;
}

Iterable<String> _headingLines(String preamble) => preamble
    .split('\n')
    .map((line) => line.trim())
    .where((line) => line.isNotEmpty);

// ---------------------------------------------------------------------------
// One game per line
// ---------------------------------------------------------------------------

/// The header every expanded sideline carries: the plies, counted from the
/// game's start, at which it left the first-child path. Once the brackets
/// are gone it is the only trace of whose alternative the line was: a
/// bracket at the opponent's move is coverage, one at ours is the author
/// naming a move they do not recommend.
const branchPliesHeader = 'BranchPlies';

/// [game]'s root-to-leaf paths as games of their own, in reading order: the
/// main line first, then each sideline where it branches, the way the
/// brackets nest. A game with no variations is kept as its own bytes.
List<String> _expanded(_Game game, _Grouping grouping) {
  final tree = game.read.tree!;
  if (!_hasVariation(tree)) return [game.text];
  final terminator = game.read.terminator ?? '*';
  final separator = game.read.separator.isEmpty ? '\n\n' : game.read.separator;
  return [
    for (final (index, path) in _leafPaths(tree).indexed)
      writeGameText(
        index == 0 ? game.read.tags : _sidelineTags(game, tree, path, grouping),
        _singleLine(tree, path),
        terminator: terminator,
        separator: separator,
      ),
  ];
}

bool _hasVariation(GameTree tree) {
  var siblings = tree.children;
  while (siblings.isNotEmpty) {
    if (siblings.length > 1) return true;
    siblings = siblings.first.children;
  }
  return false;
}

/// Every root-to-leaf path, first children first.
List<List<MoveNode>> _leafPaths(GameTree tree) {
  final paths = <List<MoveNode>>[];
  void walk(List<MoveNode> siblings, List<MoveNode> soFar) {
    if (siblings.isEmpty) {
      paths.add(soFar);
      return;
    }
    for (final child in siblings) {
      walk(child.children, [...soFar, child]);
    }
  }

  walk(tree.children, const []);
  return paths;
}

/// A tree whose only line is [path], each node keeping its comment and
/// glyphs. A comment that introduced a variation — written before its first
/// move — has nowhere to go once the brackets are gone but onto the move
/// before it, which is where a reader would put it anyway.
GameTree _singleLine(GameTree tree, List<MoveNode> path) {
  var rootComment = tree.rootComment;
  final nodes = <MoveNode>[];
  for (final node in path) {
    final starting = node.startingComment;
    if (starting != null) {
      if (nodes.isEmpty) {
        rootComment = _joined(rootComment, starting);
      } else {
        final previous = nodes.removeLast();
        nodes.add(
          MoveNode(
            san: previous.san,
            uci: previous.uci,
            fen: previous.fen,
            spelling: previous.spelling,
            comment: _joined(previous.comment, starting),
            nags: previous.nags,
          ),
        );
      }
    }
    nodes.add(
      MoveNode(
        san: node.san,
        uci: node.uci,
        fen: node.fen,
        spelling: node.spelling,
        comment: node.comment,
        nags: node.nags,
      ),
    );
  }
  var children = const <MoveNode>[];
  for (final node in nodes.reversed) {
    children = [node.copyWith(children: children)];
  }
  return GameTree(
    rootFen: tree.rootFen,
    rootComment: rootComment,
    children: children,
  );
}

String _joined(String? first, String second) =>
    first == null || first.trim().isEmpty ? second : '$first $second';

/// A sideline's headers: the game's own minus any line id, the naming
/// headers suffixed with the move where it last left the main line, and
/// [branchPliesHeader] recording every branch point.
List<PgnHeader> _sidelineTags(
  _Game game,
  GameTree tree,
  List<MoveNode> path,
  _Grouping grouping,
) {
  final branches = _branchPlies(tree, path);
  final label = _moveLabel(tree.rootFen, branches.last, path[branches.last]);
  final suffixed = {'Event', 'Opening', grouping.titleKey}
    ..remove(grouping.chapterKey);
  final tags = <PgnHeader>[];
  // A line imported before says where it left its own main line; that road
  // is this one's too up to where it leaves it.
  var earlier = const Iterable<int>.empty();
  for (final header in game.read.tags) {
    if (header is! PgnTag) {
      tags.add(header);
      continue;
    }
    // A sideline may not share the game's id.
    if (header.key == 'LineID') continue;
    if (header.key == branchPliesHeader) {
      earlier = _plies(header.value).where((ply) => ply < branches.first);
      continue;
    }
    final value = header.value.trim();
    if (suffixed.contains(header.key) && !isPlaceholderTitle(value)) {
      tags.add(PgnTag(header.key, '$value — $label', trailer: header.trailer));
      continue;
    }
    tags.add(header);
  }
  tags.add(PgnTag(branchPliesHeader, [...earlier, ...branches].join(' ')));
  return tags;
}

Iterable<int> _plies(String value) =>
    value.split(' ').map(int.tryParse).nonNulls;

/// Every ply of [path] where it took a move other than its parent's first
/// child, counted from the game's start.
List<int> _branchPlies(GameTree tree, List<MoveNode> path) {
  final plies = <int>[];
  var siblings = tree.children;
  for (final (ply, node) in path.indexed) {
    if (!identical(siblings.first, node)) plies.add(ply);
    siblings = node.children;
  }
  return plies;
}

/// `5...Nf6`: the move at [ply] of a line from [root], as a person names it.
String _moveLabel(Fen root, int ply, MoveNode node) {
  final whiteMoves = root.whiteToMove ? ply.isEven : ply.isOdd;
  final number = root.fullMove + (ply + (root.whiteToMove ? 0 : 1)) ~/ 2;
  return whiteMoves ? '$number.${node.san}' : '$number...${node.san}';
}

/// Games gathered one per block, a blank line between them, a line that
/// repeats an earlier one's starting position, names and moves dropped: one
/// course export listed each of its lines under every one of its chapter titles.
/// A game kept whole is somebody's record, players and all, so only the same
/// text again is a repeat of it.
final class _Lines {
  final _out = StringBuffer();
  final _seen = <(String?, String)>{};
  final _records = <String>{};
  int count = 0;

  String get text => _out.toString();

  void keep(String game, String? rootFen, {required bool whole}) {
    final repeat = whole
        ? !_records.add(game)
        : !_seen.add((rootFen, _identity(game)));
    if (repeat) return;
    if (count > 0) _out.write('\n');
    _out
      ..write(game.trimRight())
      ..write('\n');
    count++;
  }

  /// The headers a line is named in, whichever of them a course uses, and
  /// its moves with every word and mark on them, however they are wrapped.
  String _identity(String game) {
    final tags = readHeaders(game);
    final names = [
      for (final key in const ['Event', 'White', 'Black'])
        tagValue(tags, key)?.trim() ?? '',
    ].join('\u0000');
    final moves = game
        .substring(movetextStart(game))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return '$names\u0000$moves';
  }
}

// Which side a PGN somebody else wrote is a repertoire for, when it does
// not say: read off the shape of its lines. Pure.

/// Fewer lines than this and the shape of the tree means nothing.
const _minLinesForBranching = 8;
const _minLinesForLastMove = 4;

/// The side the lines in [trees] appear to train, or null when they do not
/// say clearly. [trees] are the lines of an import that have moves and are
/// not whole games.
///
/// A repertoire answers each opponent move with one move of its own and
/// covers many opponent replies, so the side that branches is the opponent.
/// Failing that, a line normally ends on the move the reader is meant to
/// know. Neither is trusted on a handful of lines or a thin margin: asking
/// the user is better than a confident wrong answer.
Side? inferredRepertoireSide(List<GameTree> trees) {
  if (trees.length < _minLinesForLastMove) return null;
  return _fromBranching(trees) ?? _fromLastMoves(trees);
}

Side? _fromBranching(List<GameTree> trees) {
  if (trees.length < _minLinesForBranching) return null;
  final nextMoves = <String, Set<String>>{};
  final toMove = <String, bool>{};
  for (final tree in trees) {
    var fen = tree.rootFen;
    var siblings = tree.children;
    while (siblings.isNotEmpty) {
      final node = siblings.first;
      nextMoves.putIfAbsent(fen.position, () => {}).add(node.san);
      toMove[fen.position] = fen.whiteToMove;
      fen = node.fen;
      siblings = node.children;
    }
  }
  var white = 0;
  var black = 0;
  for (final MapEntry(key: position, value: moves) in nextMoves.entries) {
    if (moves.length < 2) continue;
    if (toMove[position]!) {
      white++;
    } else {
      black++;
    }
  }
  if (white + black < 4) return null;
  if (white >= 3 * black) return Side.black;
  if (black >= 3 * white) return Side.white;
  return null;
}

Side? _fromLastMoves(List<GameTree> trees) {
  var endsOnWhite = 0;
  for (final tree in trees) {
    var fen = tree.rootFen;
    var siblings = tree.children;
    while (siblings.isNotEmpty) {
      fen = siblings.first.fen;
      siblings = siblings.first.children;
    }
    // After White's move it is Black to move.
    if (!fen.whiteToMove) endsOnWhite++;
  }
  final total = trees.length;
  if (endsOnWhite * 4 >= total * 3) return Side.white;
  if ((total - endsOnWhite) * 4 >= total * 3) return Side.black;
  return null;
}
