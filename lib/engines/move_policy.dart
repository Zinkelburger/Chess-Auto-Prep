import 'dart:math' as math;

import '../chess/fen.dart';
import '../chess/opponent_model.dart';

/// How likely each legal move is at [fen] for a player rated [elo].
///
/// This is the opponent model the repertoire builder plans against: which
/// replies are common enough to need an answer, and which are rare enough to
/// leave alone. Asking never throws, because a position the model cannot
/// read is something the screen has to be able to say.
abstract interface class MovePolicy {
  Future<ModelAnswer> policy(Fen fen, int elo);
}

sealed class ModelAnswer {
  const ModelAnswer();
}

/// Standard UCI → share, most likely first, legal moves only, summing to 1.
final class ModelShares extends ModelAnswer {
  const ModelShares(this.shares);

  final Map<String, double> shares;
}

/// Plain English for the screen and the log: what could not be done.
final class ModelFailed extends ModelAnswer {
  const ModelFailed(this.reason);

  final String reason;
}

/// The opponent models the app has, each asked as a [MovePolicy] of its own.
///
/// Whoever asks names the model: a search keeps the one it started with,
/// and a table drawn for one model is never filled from the other.
abstract interface class OpponentModels {
  /// The one [policy] whichever model is asked for: a test's scripted
  /// opponent, or a build with a single network.
  const factory OpponentModels.same(MovePolicy policy) = _SameModel;

  MovePolicy of(OpponentModel model);
}

final class _SameModel implements OpponentModels {
  const _SameModel(this._policy);

  final MovePolicy _policy;

  @override
  MovePolicy of(OpponentModel model) => _policy;
}

/// The model a setting names, looked up afresh at every question: for an
/// asker that keeps one [MovePolicy] while the choice may change under it.
final class ChosenModel implements MovePolicy {
  const ChosenModel(this._models, this._chosen);

  final OpponentModels _models;
  final OpponentModel Function() _chosen;

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) =>
      _models.of(_chosen()).policy(fen, elo);
}

/// A network that has been loaded and holds its weights until disposed.
abstract interface class OpponentNetwork implements MovePolicy {
  /// Releases the weights once the question being answered is done. Asking
  /// afterwards is answered, not an error.
  void dispose();
}

/// What loading a network came to. A build without the runtime, a damaged
/// asset or a machine the library will not load on is [ModelUnavailable],
/// because the app has to be able to say "no opponent model" and carry on
/// with the rest of the repertoire work.
sealed class ModelLoad {
  const ModelLoad();
}

final class ModelReady extends ModelLoad {
  const ModelReady(this.model);

  final OpponentNetwork model;
}

final class ModelUnavailable extends ModelLoad {
  const ModelUnavailable(this.reason);

  final String reason;
}

/// A network's scores for the legal moves as a share each, most likely
/// first: [names] and [scores] run side by side.
///
/// Softmax over the legal moves only, so the moves that can actually be
/// played share the whole 1.0 between them: a position with two legal moves
/// gives two numbers, not the width of the network's output. Shares are
/// what the builder needs, because the question is always "how much of the
/// opponent's play goes down this move", never "what is this move worth".
///
/// Worked example: two legal moves scored 3.0 and 1.0 come back as 0.881
/// and 0.119, because e^2 : e^0 is about 7.4 : 1.
Map<String, double> sharesOfScores(List<String> names, List<double> scores) {
  if (names.isEmpty) return const {};
  // The highest score is taken out before the exponential so a large one
  // cannot overflow; it cancels in the division.
  final highest = scores.reduce(math.max);
  final weights = [for (final score in scores) math.exp(score - highest)];
  final total = weights.reduce((a, b) => a + b);
  final shares = <MapEntry<String, double>>[
    for (var i = 0; i < names.length; i++)
      MapEntry(names[i], weights[i] / total),
  ]..sort((a, b) => b.value.compareTo(a.value));
  return Map.fromEntries(shares);
}

/// What a legal move the network produced no number for is scored. Low
/// enough that the softmax makes it zero without making the others NaN.
const double missingLogit = -9999.0;
