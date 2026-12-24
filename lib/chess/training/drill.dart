/// One line being drilled: which move is on the board, what the lesson is
/// waiting for, and what the user got wrong. A value; the owner holding it
/// supplies the clock.
///
/// A line is taught in up to three passes:
///
/// 1. **Walkthrough** — only for a line never trained. Each of the user's
///    moves is shown on the board and waits for Next; then it is taken back
///    and asked for at once. Nothing here counts against the line.
/// 2. **Quiz** — the line from its start: the opponent's moves play
///    themselves, each of the user's is asked for.
/// 3. **Replay** — each move missed in the quiz, asked again on its own.
///
/// A wrong answer is logged and taken back, and the drill stops on the right
/// move until the user plays it or goes on ([Correcting]). Asking for a hint
/// counts as a miss too.
///
/// A [DrillPlan] leaves out moves the sitting has covered in other lines:
/// they play themselves, one at a time ([Passing]).
///
/// The owner calls [Drill.tick] when a timed stage ([Drill.timed]) has been on
/// screen long enough, [Drill.next] when the user asks to go on, [Drill.hint]
/// when they ask for one, and [Drill.playedElsewhere], then [Drill.answer],
/// with a move.
library;

import 'dart:math';

import 'package:dartchess/dartchess.dart' show Move;

import '../fen.dart';
import '../pgn/game_tree.dart' show MoveNode;
import '../pgn/tree_edit.dart' show moveNode;
import 'records.dart' show AttemptPhase;
import 'training_line.dart';

enum Pass { walkthrough, quiz, replay }

/// What the lesson is waiting for.
sealed class Stage {
  const Stage();
}

/// The user's move is asked for. [elsewhere] is the last move tried for it
/// that another line of the repertoire plays, [hinted] whether the piece to
/// move has been shown.
final class Asking extends Stage {
  const Asking({this.elsewhere, this.hinted = false});

  final MoveNode? elsewhere;
  final bool hinted;
}

/// A move the repertoire plays here in another line is on the board; it is
/// taken back, and this line's move asked for again.
final class Elsewhere extends Stage {
  const Elsewhere(this.move, {this.hinted = false});

  final MoveNode move;
  final bool hinted;
}

/// A move the plan does not stop at has just played itself.
final class Passing extends Stage {
  const Passing();
}

/// Walkthrough: the user's next move is on the board, to be remembered.
final class Showing extends Stage {
  const Showing();
}

/// A right answer is on the board; the replies come next.
final class Answered extends Stage {
  const Answered();
}

/// A wrong answer, [tried], is on the board.
final class Missed extends Stage {
  const Missed(this.tried);

  final MoveNode tried;
}

/// The position is back as it was and the right move is shown, until the user
/// plays it. [tried] is what they played, or null when they asked to be shown.
final class Correcting extends Stage {
  const Correcting(this.tried);

  final MoveNode? tried;
}

/// The right move is on the board after a miss.
final class Corrected extends Stage {
  const Corrected();
}

/// The line is done. [clean] is whether the quiz went without a mistake,
/// also before the line was started again.
final class Finished extends Stage {
  const Finished({required this.clean});

  final bool clean;
}

/// What one answer was, for the attempt log and the move's streak.
typedef DrillAnswer = ({
  int ply,
  Fen fen,
  String played,
  String expected,
  bool correct,
  AttemptPhase phase,
});

/// The plies of a line a drill stops at: those its walkthrough shows and
/// those its quiz asks. Null stands for every move of the user's.
final class DrillPlan {
  const DrillPlan({this.teach, this.ask});

  static const whole = DrillPlan();

  final Set<int>? teach;
  final Set<int>? ask;

  DrillPlan teachingAlso(Iterable<int> plies) => switch (teach) {
    final teach? => DrillPlan(teach: {...teach, ...plies}, ask: ask),
    null => this,
  };
}

final class Drill {
  const Drill._({
    required this.line,
    required this.plan,
    required this.pass,
    required this.shown,
    required this.stage,
    required this.replayMistakes,
    this.missed = const [],
    this.missedBefore = const {},
    this.replaying = const [],
  });

  /// The line from its start: a walkthrough first when [learn] and [plan]
  /// has something to show, else the quiz straight away. [missedBefore] are
  /// the plies already got wrong in it, when it is started again: playing
  /// them right after that is practice, not a line remembered.
  factory Drill.start(
    TrainingLine line, {
    required bool learn,
    bool replayMistakes = true,
    DrillPlan plan = DrillPlan.whole,
    Set<int> missedBefore = const {},
  }) => Drill._(
    line: line,
    missedBefore: missedBefore,
    plan: plan,
    replayMistakes: replayMistakes,
    pass: learn && plan.teach?.isEmpty != true ? Pass.walkthrough : Pass.quiz,
    shown: 0,
    stage: const Answered(),
  )._toNextAsk();

  final TrainingLine line;
  final DrillPlan plan;
  final bool replayMistakes;
  final Pass pass;

  /// How many of the line's moves are on the board.
  final int shown;
  final Stage stage;

  /// The plies the quiz got wrong, in order.
  final List<int> missed;

  /// The plies got wrong before the line was started again.
  final Set<int> missedBefore;

  /// The missed plies the replay has still to ask, the current one first.
  final List<int> replaying;

  /// The plies the quiz asks for.
  Set<int> get asked => {
    for (var ply = line.quizStart; ply < line.quizEnd; ply++)
      if (line.isYours(ply) && (plan.ask?.contains(ply) ?? true)) ply,
  };

  /// The ply asked for or shown: the one after the moves on the board, or
  /// the one on top of them once it has been played or while it is shown.
  int get ply => switch (stage) {
    Showing() || Corrected() || Answered() || Passing() => shown - 1,
    _ => shown,
  };

  /// The position on the board.
  Fen get fen => switch (stage) {
    Missed(tried: final move) || Elsewhere(:final move) => move.fen,
    _ => line.fenBefore(shown),
  };

  /// The move that reached [fen], for the board's highlight.
  String? get lastMove => switch (stage) {
    Missed(tried: final move) || Elsewhere(:final move) => move.uci,
    _ => shown == 0 ? null : line.moves[shown - 1].uci,
  };

  /// The move the lesson is about: the one to play, being shown, or being
  /// corrected.
  MoveNode get move => line.moves[ply];

  /// Whether a move is waited for: the one asked for, or the right one after
  /// a miss.
  bool get takesMoves => stage is Asking || stage is Correcting;

  /// Whether a timed stage is on screen: [tick] moves it on.
  bool get timed => switch (stage) {
    Answered() || Missed() || Corrected() || Elsewhere() || Passing() => true,
    Asking() || Showing() || Correcting() || Finished() => false,
  };

  /// Whether nothing more will be asked, which settles the line's grade
  /// before its last moves have played themselves or its last miss has been
  /// put right: whether it went without a mistake, or null while there is
  /// something to answer.
  bool? get settled => switch (played.stage) {
    Finished(:final clean) => clean,
    _ => null,
  };

  /// The drill with all it still shows by itself gone by.
  Drill get played {
    var drill = this;
    while (drill.timed || drill.stage is Correcting) {
      drill = drill.stage is Correcting ? drill._corrected() : drill.tick();
    }
    return drill;
  }

  /// This drill over [line], the same moves as its file has them now.
  Drill over(TrainingLine line) => _with(line: line);

  /// The drill with the user's move [uci] on the board when it is not this
  /// line's but [repertoire] plays it here: neither right nor wrong. Null for
  /// any other move.
  Drill? playedElsewhere(
    String uci,
    bool Function(Fen from, Fen to) repertoire,
  ) {
    final stage = this.stage;
    if (stage is! Asking) return null;
    final node = _moveOf(uci);
    if (node == null || _isExpected(node) || !repertoire(fen, node.fen)) {
      return null;
    }
    return _with(stage: Elsewhere(node, hinted: stage.hinted));
  }

  /// The user's move, as UCI, and what of it is to be recorded. The right move
  /// played once it has been shown or hinted at proves nothing in a quiz or
  /// a replay, so it has no record; in a walkthrough that is how a move is
  /// learned. Null when no move is waited for, the move is not legal on the
  /// board, or it is not the one a correction waits for.
  (Drill, DrillAnswer?)? answer(String uci) {
    if (!takesMoves) return null;
    final before = fen;
    final node = _moveOf(uci);
    if (node == null) return null;
    final expected = line.moves[shown];
    final correct = _isExpected(node);
    if (stage is Correcting && !correct) return null;
    final helped = switch (stage) {
      Correcting() || Asking(hinted: true) => true,
      _ => false,
    };
    final record = (
      ply: shown,
      fen: before,
      played: node.san,
      expected: expected.san,
      correct: correct,
      phase: _phase,
    );
    if (correct) {
      return helped
          ? (_corrected(), pass == Pass.walkthrough ? record : null)
          : (_with(shown: shown + 1, stage: const Answered()), record);
    }
    return (_with(stage: Missed(node), missed: _missedNow), record);
  }

  /// The misses with the move asked for among them. Only the quiz counts any.
  List<int> get _missedNow => pass == Pass.quiz && !missed.contains(shown)
      ? [...missed, shown]
      : missed;

  /// Help with the move asked for: the piece first, then the move. Null when
  /// none is asked for.
  Drill? hint() => switch (stage) {
    Asking(hinted: true) => _with(stage: const Correcting(null)),
    Asking(:final elsewhere) => _with(
      stage: Asking(elsewhere: elsewhere, hinted: true),
      missed: _missedNow,
    ),
    _ => null,
  };

  Drill _corrected() => _with(shown: shown + 1, stage: const Corrected());

  MoveNode? _moveOf(String uci) {
    final move = Move.parse(uci);
    return move == null ? null : moveNode(fen, move);
  }

  bool _isExpected(MoveNode node) =>
      node.fen.position == line.moves[shown].fen.position;

  /// The user goes on: the move being shown is taken back and asked for, the
  /// right one plays itself after a miss, and what shows by itself is over at
  /// once, moves playing themselves all of them.
  Drill next() {
    switch (stage) {
      case Showing():
        return _with(shown: shown - 1, stage: const Asking());
      case Correcting():
        return _corrected();
      case Passing():
        var drill = this;
        while (drill.stage is Passing) {
          drill = drill.tick();
        }
        return drill;
      case _:
        return tick();
    }
  }

  /// Moves a timed stage on.
  Drill tick() => switch (stage) {
    Missed(:final tried) => _with(stage: Correcting(tried)),
    Elsewhere(:final move, :final hinted) => _with(
      stage: Asking(elsewhere: move, hinted: hinted),
    ),
    Answered() || Corrected() || Passing() => _toNextAsk(),
    _ => this,
  };

  AttemptPhase get _phase => switch (pass) {
    Pass.walkthrough => AttemptPhase.learning,
    Pass.quiz => AttemptPhase.drilling,
    Pass.replay => AttemptPhase.replaying,
  };

  /// Plays the opponent's moves up to the user's next one and asks for it
  /// (or, in the walkthrough, shows it); past the end of the line, the next
  /// pass. A move the plan does not stop at goes by on its own first.
  Drill _toNextAsk() {
    if (pass == Pass.replay) return _nextReplay();
    // The moves before a study's quiz are its setup and are there at once.
    final from = max(shown, line.quizStart);
    var at = from;
    while (at < line.quizEnd && !line.isYours(at)) {
      at++;
    }
    if (at == line.quizEnd) return _passDone();
    if (pass == Pass.quiz) {
      return plan.ask?.contains(at) ?? true
          ? _with(shown: at, stage: const Asking())
          : _with(shown: from + 1, stage: const Passing());
    }
    if (plan.teach case final teach?) {
      if (!teach.any((ply) => ply >= at)) return _passDone();
      if (!teach.contains(at)) {
        return _with(shown: from + 1, stage: const Passing());
      }
    }
    // The walkthrough lets the opponent's reply be seen before the next move
    // to remember goes on top of it.
    return at > shown
        ? _with(shown: at, stage: const Answered())
        : _with(shown: at + 1, stage: const Showing());
  }

  Drill _passDone() => switch (pass) {
    Pass.walkthrough => _with(pass: Pass.quiz, shown: 0)._toNextAsk(),
    Pass.quiz when replayMistakes && missed.isNotEmpty => _with(
      pass: Pass.replay,
      replaying: [...missed]..sort(),
    )._ask(),
    _ => _finished(),
  };

  /// The whole line on the board as far as the quiz goes, the opponent's
  /// last moves included.
  Drill _finished() => _with(
    shown: line.quizEnd,
    stage: Finished(clean: missed.isEmpty && missedBefore.isEmpty),
  );

  /// Replay: the next missed ply, once the current one has been answered.
  Drill _nextReplay() {
    final left = replaying.skip(1).toList();
    if (left.isEmpty) return _finished();
    return _with(replaying: left)._ask();
  }

  Drill _ask() => _with(shown: replaying.first, stage: const Asking());

  Drill _with({
    TrainingLine? line,
    Pass? pass,
    int? shown,
    Stage? stage,
    List<int>? missed,
    List<int>? replaying,
  }) => Drill._(
    line: line ?? this.line,
    plan: plan,
    replayMistakes: replayMistakes,
    missedBefore: missedBefore,
    pass: pass ?? this.pass,
    shown: shown ?? this.shown,
    stage: stage ?? this.stage,
    missed: missed ?? this.missed,
    replaying: replaying ?? this.replaying,
  );
}
