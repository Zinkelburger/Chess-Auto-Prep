import '../fen.dart';
import '../generation/eval.dart';
import '../pgn/tree_edit.dart' show positionOf;
import 'puzzle.dart';

/// Which moves answer a puzzle. The question is what was better than the
/// move played in the game, and often more than one move was: every move
/// that keeps what the best one keeps is right, whichever of them the
/// engine happened to put first.

/// The mover's winning chances ([winningChances], −1 to 1) a move has to give
/// up against the best one to be wrong: half of what the review calls an
/// inaccuracy, since a short search is that far out about a move now and
/// then, and a move clearly worse must not pass. 27 centipawns in a level
/// position, more when one side is winning.
const answerTolerance = 0.05;

/// The winning chances a move has to give up for the review to mark it.
const _marked = 0.1;

/// A position more than this many first moves answer asks nothing: whatever
/// is played but the mistake is right.
const mostAnswers = 4;

/// The moves of [lines] that answer, best first: the engine's ranking of a
/// position, scores from the side to move in packed centipawns
/// ([mateBaseCp]). With [mate], what was missed was the mate itself, and
/// only a move that still mates answers.
List<({String uci, int cp})> answersAmong(
  List<({String uci, int cp})> lines, {
  bool mate = false,
}) {
  if (lines.isEmpty) return const [];
  final best = lines.first.cp;
  return [
    for (final line in lines)
      if (answersBeside(best, line.cp, mate: mate)) line,
  ];
}

/// Whether a move worth [cp] answers where the best is worth [best].
bool answersBeside(int best, int cp, {bool mate = false}) =>
    mate && Eval(best).mating
    ? Eval(cp).mating
    : winningChances(best) - winningChances(cp) < answerTolerance;

/// The right moves at each of the solver's turns in a puzzle, as SAN: the
/// stored answer's first, then those as good, and [moreAnswers] after them
/// where there may be others. Null where nobody has looked.
typedef RightAnswers = List<List<String>>;

/// Ends the moves of a turn at which not every move was looked at: one that
/// is not among them is judged by itself once somebody plays it.
const moreAnswers = '*';

/// The position at each of the solver's turns along [answer] from [fen],
/// as far as its moves can be played.
List<Fen> turnsOf(Fen fen, List<String> answer) {
  final turns = <Fen>[];
  var position = positionOf(fen);
  for (final (ply, san) in answer.indexed) {
    final move = position?.parseSan(san);
    if (move == null) break;
    if (ply.isEven) turns.add(Fen(position!.fen));
    position = position!.play(move);
  }
  return turns;
}

/// The `Answers` header: the turns apart by blanks, the moves of one turn
/// by slashes, as `Bf4/Bd3/Bd2 Qxe5/*`.
String writtenAnswers(RightAnswers answers) =>
    answers.map((turn) => turn.join('/')).join(' ');

/// Reads [writtenAnswers] back; null when it is not there or is not one
/// turn for each of the solver's moves in [answer], as after the answer
/// was changed by hand.
RightAnswers? readAnswers(String? header, List<String> answer) {
  final text = header?.trim() ?? '';
  if (text.isEmpty) return null;
  final turns = [for (final turn in text.split(_blanks)) turn.split('/')];
  if (turns.length != (answer.length + 1) ~/ 2) return null;
  for (final (at, turn) in turns.indexed) {
    if (!turn.contains(answer[at * 2])) return null;
  }
  return turns;
}

final _blanks = RegExp(r'\s+');

/// The longest mate that is an exercise to find while winning anyway.
const _shortMate = 3;

/// Whether a mistake that took the mover from [before] to [after], packed
/// centipawns from their side, is one to practise. A review marks more than
/// that: a mate walked into when all was lost, or a long one let go with a
/// queen up. Where the result was decided and stays so there is nothing to
/// learn but a short mate missed, as Lichess has it (`evalSwings`).
bool worthSolving(int before, int after) =>
    _changedResult(before, after) || _letMateGo(before, after);

/// Whether what a mistake missed was a short mate rather than the win: the
/// move played still won easily, so only a mate answers.
bool missedMate(PuzzleNote? note) {
  if (note == null) return false;
  final before = _packed(note.before), after = _packed(note.after);
  if (before == null || after == null) return false;
  return !_changedResult(before, after) && _letMateGo(before, after);
}

/// In how many moves the best move of a puzzle mates by its [note], or null
/// when it does not.
int? mateMissed(PuzzleNote? note) {
  final before = _packed(note?.before ?? '');
  return before != null && Eval(before).mating ? mateBaseCp - before : null;
}

bool _changedResult(int before, int after) =>
    winningChances(before) - winningChances(after) >= _marked;

bool _letMateGo(int before, int after) =>
    before >= mateBaseCp - _shortMate && !Eval(after).mating;

/// A note's evaluation, `+0.6` or `#-4`, in packed centipawns.
int? _packed(String written) {
  if (written.startsWith('#')) {
    final mate = int.tryParse(written.substring(1));
    if (mate == null) return null;
    return mate < 0 ? -mateBaseCp - mate : mateBaseCp - mate;
  }
  final pawns = double.tryParse(written);
  return pawns == null ? null : (pawns * 100).round();
}
