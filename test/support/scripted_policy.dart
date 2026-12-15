import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/opponent_model.dart';
import 'package:chess_auto_prep/engines/move_policy.dart';

/// An opponent model with no opinion about anything, for tests whose
/// subject is not the Replies table: it answers at once and asks for no
/// native runtime.
final class NoOpinion implements MovePolicy {
  const NoOpinion();

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) async =>
      const ModelFailed('no model in this test');
}

/// A policy of its own for each opponent model, so a test can tell which
/// one was asked.
final class EachModel implements OpponentModels {
  const EachModel({required this.maia, required this.dsc});

  final MovePolicy maia;
  final MovePolicy dsc;

  @override
  MovePolicy of(OpponentModel model) => switch (model) {
    OpponentModel.maia => maia,
    OpponentModel.dsc => dsc,
  };
}
