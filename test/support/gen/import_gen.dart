/// Files somebody else wrote, for the import laws: games of real moves
/// ([growTree]) under the headers a Lichess study, a Chessable course, a
/// ChessBase export or a plain collection gives them, with null moves,
/// repeated games, a reply bracketed twice, results, ids two games share and
/// games reading cannot take whole. [renderChapter] writes them the many
/// ways files in the wild do and says what each game means.
library;

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart';

import '../props.dart';
import 'pgn_gen.dart';
import 'tree_gen.dart';

/// How a file names its chapters and lines.
enum CourseShape { lichess, whiteChapters, blackChapters, eventChapters, plain }

/// A file of games to import.
final class CourseSpec {
  const CourseSpec(this.shape, this.file);

  final CourseShape shape;
  final ChapterSpec file;

  RenderedChapter render() => renderChapter(file);

  CourseSpec withGames(List<ChapterGame> games) =>
      CourseSpec(shape, file.copyWith(games: games));

  @override
  String toString() => 'CourseSpec(${shape.name}\n${render().text}\n)';
}

/// One root-to-leaf line of a source game, with everything the file wrote
/// along it.
typedef SourceLine = ({
  int game,
  Fen root,
  String? intro,
  List<MoveNode> moves,
});

/// Every root-to-leaf line of [tree], in the order the brackets nest.
List<SourceLine> sourceLines(GameTree tree, {int game = 0}) {
  final lines = <SourceLine>[];
  void walk(List<MoveNode> siblings, List<MoveNode> above) {
    for (final node in siblings) {
      final here = [...above, node];
      if (node.children.isEmpty) {
        lines.add((
          game: game,
          root: tree.rootFen,
          intro: tree.rootComment,
          moves: here,
        ));
      }
      walk(node.children, here);
    }
  }

  walk(tree.children, const []);
  return lines;
}

/// What an imported line must say, as one string: where it starts, then its
/// moves as the file spelled them, each with its glyphs and the words around
/// it. A note written before a move is read after the move above it, the
/// only place left once the brackets are gone, so it is counted there.
String annotated(Fen root, String? intro, List<MoveNode> moves) {
  final notes = <List<String>>[
    [?intro],
    for (final node in moves) [?node.comment],
  ];
  for (final (ply, node) in moves.indexed) {
    if (node.startingComment case final note?) notes[ply].add(note);
  }
  String words(int at) => notes[at]
      .join(' ')
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .join(' ');
  return [
    '${root.position} {${words(0)}}',
    for (final (ply, node) in moves.indexed)
      '${node.spelling ?? node.san} ${node.nags} {${words(ply + 1)}}',
  ].join(' | ');
}

/// Files to import, of up to [maxGames] games.
Generator<CourseSpec> courseSpecs({int maxGames = 6, int maxPlies = 6}) =>
    Generator((r) => _course(r, maxGames, maxPlies), shrinker: _shrunk);

CourseSpec _course(Rand r, int maxGames, int maxPlies) {
  final shape = r.pick(CourseShape.values);
  final games = <ChapterGame>[];
  for (var i = r.between(1, maxGames); i > 0; i--) {
    games.add(
      games.isNotEmpty && r.chance(12)
          ? r.pick(games)
          : _game(r, shape, games, maxPlies),
    );
  }
  return CourseSpec(
    shape,
    ChapterSpec(
      games: games,
      bom: r.chance(10),
      preamble: [
        if (r.chance(15)) r.pick(const ['// Color: Black', '// Color: White']),
        if (r.chance(10)) '% exported by a tool',
      ],
      newlines: r.chance(70) ? Newlines.lf : r.pick(Newlines.values),
      width: r.chance(50) ? 1000 : r.pick(const [30, 79]),
    ),
  );
}

ChapterGame _game(
  Rand r,
  CourseShape shape,
  List<ChapterGame> before,
  int maxPlies,
) {
  final root = r.chance(75) ? treeRoots.first : r.pick(treeRoots);
  var children = growTree(r, root, r.between(0, maxPlies), spellings: true);
  // The same moves under another title, as a course that lists a line twice.
  if (before.isNotEmpty && r.chance(15)) {
    final other = r.pick(before).tree;
    if (other.rootFen == root) children = other.children;
  }
  if (children.isNotEmpty && r.chance(12)) {
    children = [...children, _again(r, children.first)];
  }
  if (r.chance(8)) children = [_waiting(r, root)];
  final tree = GameTree(
    rootFen: root,
    rootComment: r.chance(25) ? treeComment(r) : null,
    children: children,
  );
  final illegal = children.isNotEmpty && r.chance(6);
  return ChapterGame(
    headers: _headers(r, shape, root),
    tree: tree,
    terminator: r.pick(const [null, '*', '*', '*', '*', '1-0']),
    separator: r.pick(const ['\n', '\n', '\n', '']),
    illegalAt: illegal ? const NodePath.root().mainChild : null,
    escapeLine: r.chance(4),
    style: r.nextInt(1 << 30),
  );
}

/// The first move bracketed again with another continuation, as an author
/// writes a second idea against the same reply.
MoveNode _again(Rand r, MoveNode node) => MoveNode(
  san: node.san,
  uci: node.uci,
  fen: node.fen,
  comment: r.nextBool() ? treeComment(r) : null,
  children: node.uci == '0000' ? const [] : growTree(r, node.fen, 2),
);

/// Chessable's introduction: nobody moves, and the theory hangs under it.
MoveNode _waiting(Rand r, Fen root) {
  final position = positionOf(root)!;
  final (node, after) = nullMovePlayed(
    position,
    spelling: r.pick(const ['--', 'Z0', '0000']),
  );
  final playable = positionOf(Fen(after.fen)) != null;
  return node.copyWith(
    comment: r.nextBool() ? treeComment(r) : null,
    children: playable ? growTree(r, node.fen, r.between(0, 3)) : const [],
  );
}

const _chapters = ['1) Intro', '2) 3...c6', 'The "Main" line', 'Model Games'];
const _titles = ['Main line', 'Early ...Bf5', r'a "q" b\c', '4.c3 [x]', '?'];

List<HeaderSpec> _headers(Rand r, CourseShape shape, Fen root) {
  final chapter = r.chance(90) ? r.pick(_chapters) : '?';
  final title = r.pick(_titles);
  HeaderSpec tag(String key, String value) => HeaderSpec.tag(
    key,
    value,
    raw: r.chance(5) && !value.contains(RegExp(r'["\\]'))
        ? '[$key "$value" ]'
        : null,
  );
  return [
    ...switch (shape) {
      CourseShape.lichess => [
        tag('Event', 'Study: $chapter'),
        if (chapter != '?') tag('ChapterName', chapter),
        if (r.chance(50))
          tag('Orientation', r.pick(const ['white', 'black', 'black'])),
      ],
      CourseShape.whiteChapters => [
        tag('Event', '?'),
        tag('White', chapter),
        tag('Black', title),
      ],
      CourseShape.blackChapters => [
        tag('Event', '?'),
        tag('White', title),
        tag('Black', chapter),
      ],
      CourseShape.eventChapters => [tag('Event', chapter), tag('White', title)],
      CourseShape.plain => [
        tag('Event', r.pick(const ['?', 'Practice'])),
        tag('White', r.pick(const ['?', 'Carlsen, M', 'Short, N'])),
        tag('Black', r.pick(const ['?', 'Caruana, F'])),
      ],
    },
    if (r.chance(60)) tag('Result', r.pick(const ['*', '*', '*', '0-1'])),
    if (r.chance(10)) tag('LineID', r.pick(const ['same', 'x'])),
    if (r.chance(5)) const HeaderSpec.line('[Broken]'),
    if (root != treeRoots.first) ...[tag('SetUp', '1'), tag('FEN', root.value)],
  ];
}

Iterable<CourseSpec> _shrunk(CourseSpec c) =>
    chapterSpecs().shrink(c.file).map((file) => CourseSpec(c.shape, file));

/// The tags of [truth] by name, the first of each.
Map<String, String> tagsOf(GameTruth truth) {
  final tags = <String, String>{};
  for (final (:text, trailer: _) in truth.headers) {
    final match = RegExp(r'^\[(\w+)\s+"(.*)"\s*\]$').firstMatch(text);
    if (match == null) continue;
    tags.putIfAbsent(
      match[1]!,
      () => match[2]!.replaceAllMapped(RegExp(r'\\(["\\])'), (m) => m[1]!),
    );
  }
  return tags;
}

/// Whether the file says [truth] is somebody's finished game.
bool finished(GameTruth truth) =>
    isFinishedResult(tagsOf(truth)['Result'] ?? truth.terminator);
