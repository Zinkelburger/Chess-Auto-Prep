import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:dartchess/dartchess.dart';

import '../props.dart';

/// One generated repertoire line: its moves from its own start, and what the
/// file says of it.
final class LineSpec {
  const LineSpec({
    required this.start,
    required this.sans,
    this.quizStart,
    this.quizEnd,
    this.modelGame = false,
    this.id,
  });

  /// A FEN, or null for the initial position.
  final String? start;
  final List<String> sans;

  /// The plies marked `[%tstart]` and `[%tend]`.
  final int? quizStart;
  final int? quizEnd;
  final bool modelGame;

  /// A `[LineID]`, which two lines may both claim.
  final String? id;

  LineSpec take(int plies) => LineSpec(
    start: start,
    sans: sans.take(plies).toList(),
    quizStart: quizStart,
    quizEnd: quizEnd,
    modelGame: modelGame,
    id: id,
  );

  LineSpec get plain => LineSpec(start: start, sans: sans);

  String render(int index) {
    final from = start == null ? null : Setup.parseFen(start!);
    var number = from?.fullmoves ?? 1;
    var white = from == null || from.turn == Side.white;
    final moves = StringBuffer();
    for (final (ply, san) in sans.indexed) {
      moves.write('$number${white ? '.' : '...'} $san ');
      if (ply == quizStart) moves.write('{ [%tstart] } ');
      if (ply == quizEnd) moves.write('{ [%tend] } ');
      if (!white) number++;
      white = !white;
    }
    return [
      '[Event "Line $index"]',
      if (start != null) '[SetUp "1"]\n[FEN "$start"]',
      if (id != null) '[LineID "$id"]',
      if (modelGame) '[ModelGameResult "1-0"]',
      '\n$moves*\n',
    ].join('\n');
  }
}

/// A chapter of lines that share trunks, transpose into each other and part
/// at moves of either side.
final class RepertoireSpec {
  const RepertoireSpec(this.side, this.lines);

  final Side side;
  final List<LineSpec> lines;

  String render() => [
    '// Color: ${side == Side.white ? 'White' : 'Black'}\n',
    for (final (i, line) in lines.indexed) line.render(i),
  ].join('\n');

  List<TrainingLine> read(String source) => trainingLines(
    parseChapter(name: 'Main', text: render()),
    source: source,
  );

  @override
  String toString() => render();
}

/// Pawn endings with few moves transpose at every turn; the opening shares
/// trunks. One has Black to move, so plies and colours part ways.
const _starts = [
  null,
  null,
  '4k3/8/8/8/8/8/4P3/4K3 w - - 0 1',
  '4k3/4p3/8/8/8/8/4P3/4K3 b - - 3 20',
];

/// The moves a generated repertoire knows in [position]: always the same few,
/// so lines meet again and part at both sides' moves.
List<Move> _book(Position position, int width) {
  final moves = legalMovesOf(position)..sort((a, b) => a.uci.compareTo(b.uci));
  if (moves.length <= width) return moves;
  return [
    for (var i = 0; i < width; i++) moves[(i * (moves.length - 1)) ~/ width],
  ];
}

LineSpec _line(Rand rand, String? start, int width) {
  Position position = start == null
      ? Chess.initial
      : Chess.fromSetup(Setup.parseFen(start));
  final sans = <String>[];
  for (var i = rand.between(1, 9); i > 0 && !position.isGameOver; i--) {
    final moves = _book(position, width);
    if (moves.isEmpty) break;
    // Mostly the first choice, for long shared trunks.
    final move = rand.chance(60) ? moves.first : rand.pick(moves);
    final (next, san) = position.makeSan(move);
    sans.add(san);
    position = next;
  }
  final marked = rand.chance(20);
  return LineSpec(
    start: start,
    sans: sans,
    quizStart: marked && rand.nextBool() ? rand.nextInt(sans.length) : null,
    quizEnd: marked && rand.nextBool() ? rand.nextInt(sans.length) : null,
    modelGame: rand.chance(8),
    id: rand.chance(10) ? 'same' : null,
  );
}

final Generator<RepertoireSpec> repertoires = Generator(
  (rand) {
    final start = rand.pick(_starts);
    final width = rand.between(1, 3);
    return RepertoireSpec(rand.nextBool() ? Side.white : Side.black, [
      for (var i = rand.between(1, 6); i > 0; i--)
        // Now and then a line from somewhere else entirely.
        _line(rand, rand.chance(10) ? rand.pick(_starts) : start, width),
    ]);
  },
  shrinker: (spec) sync* {
    final lines = spec.lines;
    for (var i = 0; i < lines.length && lines.length > 1; i++) {
      yield RepertoireSpec(spec.side, [...lines]..removeAt(i));
    }
    for (final (i, line) in lines.indexed) {
      for (final less in [
        if (line.sans.length > 1) line.take(line.sans.length - 1),
        if (line.quizStart != null ||
            line.quizEnd != null ||
            line.modelGame ||
            line.id != null)
          line.plain,
      ]) {
        yield RepertoireSpec(spec.side, [...lines]..[i] = less);
      }
    }
  },
);
