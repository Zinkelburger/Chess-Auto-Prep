import 'dart:typed_data';

import 'package:onnxruntime/onnxruntime.dart';

import '../../chess/fen.dart';
import '../../diagnostics/log.dart';
import '../move_policy.dart';
import '../onnx_move_session.dart';
import 'dsc_input.dart';

/// DSC-23M-FEN, ChessDS's network for how masters play: trained on games
/// between players rated 2200 and up and fine-tuned on classical
/// over-the-board games at 2400 and up.
///
/// It reads one position and never the moves before it, which is how the
/// app asks. The bundled file is `tools/export_dsc_onnx.py`'s export of the
/// published weights; `tools/dsc_model.lock.json` says exactly which.
final class DscModel implements OpponentNetwork {
  DscModel._(this._session);

  static const List<int> _boardShape = [1, 64, dscTokenWidth];
  static const List<int> _one = [1];

  /// The game the network is told it is predicting: classical, FIDE
  /// ratings, over the board, by its own codes (`chessds_dsc/encoding.py`).
  /// That is the setting it was fine-tuned and measured on, and the one a
  /// repertoire is prepared for.
  static const int _classical = 4;
  static const int _fide = 1;
  static const int _overTheBoard = 1;

  /// Builds the session off the calling isolate from [model], the `.onnx`
  /// bytes. Nothing here throws: whatever goes wrong is [ModelUnavailable].
  static Future<ModelLoad> load({required Uint8List model}) async {
    try {
      return ModelReady(DscModel._(await OnnxMoveSession.open(model)));
    } catch (error) {
      log.e('load the DSC model', error);
      return const ModelUnavailable('DSC could not be loaded.');
    }
  }

  final OnnxMoveSession _session;

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) {
    if (_session.disposed) return Future.value(const ModelFailed(_shutDown));
    return _session.inTurn(() => _ask(fen, elo));
  }

  @override
  void dispose() => _session.dispose();

  static const String _shutDown = 'The opponent model has been shut down';

  Future<ModelAnswer> _ask(Fen fen, int elo) async {
    final input = encodeForDsc(fen);
    if (input == null) {
      log.w('read a position for DSC', fen.value);
      return const ModelFailed('That position could not be read');
    }
    if (_session.disposed) return const ModelFailed(_shutDown);
    final List<double>? logits;
    try {
      logits = await _infer(input, elo);
    } catch (error) {
      log.e('ask DSC about a position', error);
      return const ModelFailed('DSC could not answer.');
    }
    if (logits == null) {
      log.e('ask DSC about a position', 'the answer had an unknown shape');
      return const ModelFailed(
        'DSC answered in a shape this build cannot read',
      );
    }
    return ModelShares(dscShares(logits, input.legal));
  }

  /// The move head, `logits_move [1, 16384]`, for [input], or null when the
  /// model answered in an unexpected shape. Both ratings are the same
  /// number: the builder asks what a player of this strength plays against
  /// one of their own.
  Future<List<double>?> _infer(DscInput input, int elo) {
    final rating = Float32List.fromList([elo.toDouble()]);
    OrtValueTensor code(int value) => OrtValueTensor.createTensorWithDataList(
      Int64List.fromList([value]),
      _one,
    );
    return _session.firstOutput({
      'tokens': OrtValueTensor.createTensorWithDataList(
        input.tokens,
        _boardShape,
      ),
      'elo_mover': OrtValueTensor.createTensorWithDataList(rating, _one),
      'elo_opp': OrtValueTensor.createTensorWithDataList(rating, _one),
      'time_control': code(_classical),
      'rating_system': code(_fide),
      'venue': code(_overTheBoard),
    });
  }
}

/// The network's move output as a share per legal move, most likely first
/// ([sharesOfScores]): each of [legal] scored where its index says.
Map<String, double> dscShares(
  List<double> logits,
  List<({String uci, int index})> legal,
) => sharesOfScores(
  [for (final move in legal) move.uci],
  [
    for (final move in legal)
      move.index < logits.length ? logits[move.index] : missingLogit,
  ],
);
