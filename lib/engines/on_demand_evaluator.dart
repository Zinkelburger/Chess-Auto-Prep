import 'package:dartchess/dartchess.dart' show Position;

import '../chess/generation/sources.dart';
import 'engine_supervisor.dart';
import 'fixed_depth.dart';

/// How deep the mainline book's engine looks where ChessDB knows nothing.
/// The book is the objectively best line, and few positions need it, so it
/// is far deeper than a search's.
const bookEngineDepth = 30;

/// When a position has had enough of the engine short of [bookEngineDepth]: a
/// tangled one on few cores can take longer than the engine is given.
const bookEngineEnough = (after: Duration(minutes: 2), depth: 20);

/// A fixed-depth engine started at the first question, for a job that
/// seldom has one: most mainline books never need theirs.
///
/// Once [quit], or once it would not start, every question is
/// [EvaluationUnavailable]; one under way when it quits is too.
final class OnDemandEvaluator implements PositionEvaluator {
  OnDemandEvaluator(this._start, {required this.depth, this.enough});

  final Future<EngineStart> Function() _start;
  final int depth;

  /// See [FixedDepthEvaluator.enough].
  final ({Duration after, int depth})? enough;

  /// How many positions the engine was asked about.
  int get asked => _asked;
  int _asked = 0;

  Future<EngineStart>? _started;
  bool _quit = false;

  @override
  Future<EvaluationResult> evaluate(Position position) async {
    if (_quit) return _stopped;
    _asked++;
    final started = await (_started ??= _start());
    if (_quit) return _stopped;
    return switch (started) {
      StartFailed(:final reason) => EvaluationUnavailable(reason),
      Started(:final engine) => FixedDepthEvaluator(
        engine,
        depth: depth,
        enough: enough,
      ).evaluate(position),
    };
  }

  static const _stopped = EvaluationUnavailable('the engine was stopped');

  /// Ends the engine, if it ever started. Asked again it waits for the same
  /// end.
  Future<void> quit() => _quitting ??= () async {
    _quit = true;
    if (_started case final started?) {
      if (await started case Started(:final engine)) await engine.quit();
    }
  }();
  Future<void>? _quitting;
}
