import '../fen.dart';
import '../pgn/tree_edit.dart' show nullMoveSan;
import 'drill.dart';
import 'records.dart' show AttemptPhase;
import 'schedule.dart';
import 'training_line.dart';

/// A move by what it does on the board: the position it is played in and the
/// one it reaches, so two roads to a position share the moves from there.
typedef _Move = (String from, String to);

/// What a sitting knows of the moves its lines share.
///
/// Repertoire lines open alike: five lines of a variation can hold the same
/// eight moves. Within one sitting a move is asked until it is answered right
/// in a quiz; from then on it plays itself in the lines that follow. Missing
/// a move undoes that, so it is asked again wherever it comes up.
///
/// What was answered is known by the positions, so it outlives an edit to the
/// lines it was answered in ([follow]).
final class SittingMoves {
  /// [scope] is every line of the repertoire being trained, whether or not
  /// this sitting drills it; [learned] those of them the user already knows.
  SittingMoves({
    required Iterable<TrainingLine> scope,
    required Iterable<TrainingLine> learned,
  }) : _scope = [...scope],
       _learnedLines = [...learned];

  List<TrainingLine> _scope;
  List<TrainingLine> _learnedLines;

  /// The scope as it stands now, after its files changed. What the sitting
  /// asks a line again when it comes round stays with one that still asks
  /// the same; [now] gives a line as it stands, or null when it is gone.
  void follow({
    required Iterable<TrainingLine> scope,
    required Iterable<TrainingLine> learned,
    required TrainingLine? Function(TrainingLine line) now,
  }) {
    final before = {for (final line in _scope) line.key: line};
    final again = {..._again};
    _again.clear();
    for (final MapEntry(:key, :value) in again.entries) {
      final was = before[key];
      final line = was == null ? null : now(was);
      if (line != null && line.asksAs(was!)) _again[line.key] = value;
    }
    _scope = [...scope];
    _learnedLines = [...learned];
    _repertoire = null;
    _learned = null;
  }

  /// The user's moves of the whole repertoire, asked for at the first answer
  /// a line does not take.
  Set<_Move>? _repertoire;
  Set<_Move> _playedInScope() => {
    for (final line in _scope)
      if (!line.modelGame)
        for (var ply = 0; ply < line.moves.length; ply++)
          if (_ownMove(line, ply)) _moveAt(line, ply),
  };

  Set<_Move>? _learned;
  Set<_Move> _playedInLearned() => {
    for (final line in _learnedLines)
      for (var ply = line.quizStart; ply < line.quizEnd; ply++)
        if (line.isYours(ply)) _moveAt(line, ply),
  };

  /// Shown and then played back in a walkthrough of this sitting.
  final _taught = <_Move>{};

  /// Answered right in a quiz of this sitting, and not missed since.
  final _answered = <_Move>{};

  /// Missed in a quiz of this sitting, and not played right since, in a quiz
  /// or after being shown again.
  final _missed = <_Move>{};

  /// The plies a line rated Again is asked when it comes round.
  final _again = <LineKey, Set<int>>{};

  /// Whether a line of the repertoire plays from [from] to [to], for the side
  /// to move there.
  bool plays(Fen from, Fen to) =>
      (_repertoire ??= _playedInScope()).contains((from.position, to.position));

  /// What [line] is drilled on next: the moves the sitting has not covered.
  /// One whose moves were all covered is still asked its last, so that no
  /// line is graded on nothing.
  DrillPlan planFor(TrainingLine line) {
    final yours = [
      for (var ply = line.quizStart; ply < line.quizEnd; ply++)
        if (line.isYours(ply)) ply,
    ];
    final again = _again[line.key] ?? const <int>{};
    final ask = {
      for (final ply in yours)
        if (again.contains(ply) || !_answered.contains(_moveAt(line, ply))) ply,
    };
    return DrillPlan(
      teach: {
        for (final ply in yours)
          if (!_knows(_moveAt(line, ply))) ply,
      },
      ask: ask.isEmpty ? {yours.last} : ask,
    );
  }

  bool _knows(_Move move) =>
      !_missed.contains(move) &&
      (_answered.contains(move) ||
          _taught.contains(move) ||
          (_learned ??= _playedInLearned()).contains(move));

  /// Takes in one answer given on [line]. A replay comes right after the
  /// correction, so getting it right there does not show the move is known.
  void answered(TrainingLine line, DrillAnswer answer) {
    final move = _moveAt(line, answer.ply);
    switch (answer.phase) {
      case AttemptPhase.learning:
        if (!answer.correct) break;
        _taught.add(move);
        _missed.remove(move);
      case AttemptPhase.drilling when answer.correct:
        _answered.add(move);
        _missed.remove(move);
      case AttemptPhase.drilling:
        missed(line, answer.ply);
      case AttemptPhase.replaying:
        break;
    }
  }

  /// The move of [line] at [ply] was not known when a quiz asked for it.
  void missed(TrainingLine line, int ply) {
    final move = _moveAt(line, ply);
    _answered.remove(move);
    _missed.add(move);
  }

  /// [drill]'s line was rated [rating]. After Again it comes round asking
  /// what was missed in it, or — the user calling a clean line forgotten —
  /// all it asked this time.
  void rated(Drill drill, Rating rating) {
    final key = drill.line.key;
    if (rating != Rating.again) {
      _again.remove(key);
    } else {
      final missed = {...drill.missedBefore, ...drill.missed};
      _again[key] = missed.isEmpty ? drill.asked : missed;
    }
  }

  static bool _ownMove(TrainingLine line, int ply) =>
      line.moverAt(ply) == line.side && line.moves[ply].san != nullMoveSan;

  static _Move _moveAt(TrainingLine line, int ply) =>
      (line.fenBefore(ply).position, line.moves[ply].fen.position);
}
