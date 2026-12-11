import 'dart:typed_data';

import 'package:onnxruntime/onnxruntime.dart';

import '../../chess/fen.dart';
import '../../diagnostics/log.dart';
import '../move_policy.dart';
import '../onnx_move_session.dart';
import 'maia_input.dart';
import 'maia_vocabulary.dart';

/// Maia-3, the network that answers how a human of a given rating plays.
///
/// One model serves the whole app: the session holds 45 MB of weights.
/// Positions go in one at a time, and every answer is either a policy or a
/// sentence saying why there is none.
final class MaiaModel implements OpponentNetwork {
  MaiaModel._(this._session, this._vocabulary);

  /// The board input as the network declares it.
  static const List<int> _boardShape = [1, 64, 12];
  static const List<int> _ratingShape = [1];

  /// Builds the session off the calling isolate. [model] is the `.onnx`
  /// bytes, [moveVocabulary] the JSON text of `all_moves_maia3.json`.
  ///
  /// Nothing here throws: a build without the runtime, a damaged asset or a
  /// machine the library will not load on all come back as
  /// [ModelUnavailable].
  static Future<ModelLoad> load({
    required Uint8List model,
    required String moveVocabulary,
  }) async {
    final vocabulary = MaiaVocabulary.parse(moveVocabulary);
    if (vocabulary == null) {
      log.e('read the Maia move list', 'the text is not a move table');
      return const ModelUnavailable(
        'The move list this build ships is damaged',
      );
    }
    try {
      return ModelReady(
        MaiaModel._(await OnnxMoveSession.open(model), vocabulary),
      );
    } catch (error) {
      log.e('load the Maia model', error);
      return const ModelUnavailable('Maia could not be loaded.');
    }
  }

  final OnnxMoveSession _session;
  final MaiaVocabulary _vocabulary;

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) {
    if (_session.disposed) return Future.value(const ModelFailed(_shutDown));
    return _session.inTurn(() => _ask(fen, elo));
  }

  @override
  void dispose() => _session.dispose();

  static const String _shutDown = 'The opponent model has been shut down';

  Future<ModelAnswer> _ask(Fen fen, int elo) async {
    final input = encodeForMaia(fen, _vocabulary);
    if (input == null) {
      log.w('read a position for Maia', fen.value);
      return const ModelFailed('That position could not be read');
    }
    if (_session.disposed) return const ModelFailed(_shutDown);
    final List<double>? logits;
    try {
      logits = await _infer(input, elo);
    } catch (error) {
      log.e('ask Maia about a position', error);
      return const ModelFailed('Maia could not answer.');
    }
    if (logits == null) {
      log.e('ask Maia about a position', 'the answer had an unknown shape');
      return const ModelFailed(
        'Maia answered in a shape this build cannot read',
      );
    }
    return ModelShares(
      sharesFromLogits(
        logits,
        input.legalMask,
        mirrored: input.mirrored,
        vocabulary: _vocabulary,
      ),
    );
  }

  /// The move head, `logits_move [1, 4352]`, for [input], or null when the
  /// model answered in an unexpected shape. Both ratings are the same
  /// number: the builder asks what a player of this strength plays against
  /// one of their own.
  Future<List<double>?> _infer(MaiaInput input, int elo) {
    final rating = Float32List.fromList([elo.toDouble()]);
    return _session.firstOutput({
      'tokens': OrtValueTensor.createTensorWithDataList(
        input.tokens,
        _boardShape,
      ),
      'elo_self': OrtValueTensor.createTensorWithDataList(rating, _ratingShape),
      'elo_oppo': OrtValueTensor.createTensorWithDataList(rating, _ratingShape),
    });
  }
}

/// The network's move output as a share per legal move, most likely first
/// ([sharesOfScores]): the entries [legalMask] marks, each under its move's
/// name.
///
/// When the position was [mirrored] to put White on the move, the names are
/// mirrored back to the board the caller asked about.
Map<String, double> sharesFromLogits(
  List<double> logits,
  Float32List legalMask, {
  required bool mirrored,
  required MaiaVocabulary vocabulary,
}) {
  final names = <String>[];
  final scores = <double>[];
  for (var i = 0; i < legalMask.length; i++) {
    if (legalMask[i] <= 0) continue;
    names.add(_nameOf(vocabulary, i, mirrored: mirrored));
    scores.add(i < logits.length ? logits[i] : missingLogit);
  }
  return sharesOfScores(names, scores);
}

String _nameOf(MaiaVocabulary vocabulary, int index, {required bool mirrored}) {
  final name = vocabulary.nameAt(index);
  return mirrored ? mirrorUci(name) : name;
}
