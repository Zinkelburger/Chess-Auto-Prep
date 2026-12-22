import 'package:flutter/foundation.dart';

import 'engine_analysis.dart';

enum EngineJobKind {
  search('Expectimax search', sharesBoard: true),
  makingLines('Preparing repertoire lines', sharesBoard: true),
  audit('Chapter audit', sharesBoard: true),
  review('Game review', sharesBoard: true),
  gamesReview('Review of your games', sharesBoard: true),
  playerCheck('Player check', sharesBoard: true),

  /// The board's engine would give the answers away.
  solitaire('Solitaire chess', sharesBoard: false),

  /// Both sides of a game must find the same machine.
  tournament('Engine tournament', sharesBoard: false);

  const EngineJobKind(this.label, {required this.sharesBoard});
  final String label;

  /// Whether the board engines go on beside it, on a few cores.
  final bool sharesBoard;
}

/// The one heavy engine job the machine runs at a time: a search from the
/// board, the engine lines a draft is finished with, a chapter audit, a game
/// review, the review of the user's own games, the check of a player's, an
/// engine tournament. Each starts its own engines, so two at
/// once would each get half the machine and both run slowly.
///
/// The board engines (the board's and the Analysis tab's, of which only the
/// one on screen searches) go on beside a job that can run for hours, on
/// [boardCores] threads that the job's engine is started without
/// (`Settings.jobCoresOn`). Beside one that needs the machine to itself or
/// hides an answer ([EngineJobKind.sharesBoard]) they are paused.
///
/// A job [take]s the machine before it starts an engine and [release]s it
/// when the engine is gone; a job that finds another holding it does not
/// start. Notifies when the holder changes, so every owner whose start
/// depends on it can say again whether it may start. A job that ends after
/// the window is taken down still releases it, quietly.
final class EngineJobs extends ChangeNotifier {
  EngineJobs(
    EngineAnalysis board, {
    EngineAnalysis? analysisTab,
    this.boardCores = _one,
  }) : _boards = [board, ?analysisTab];

  /// The threads a board engine has beside a job; with none it is paused.
  final int Function() boardCores;
  static int _one() => 1;

  final List<EngineAnalysis> _boards;
  Object? _holder;
  bool _disposed = false;
  EngineJobKind? _activeKind;
  EngineJobKind? get activeKind => _activeKind;
  String get blockingMessage =>
      '${_activeKind?.label ?? 'Another engine job'} is running. '
      'Use the running-task button at the top to return to it.';

  /// Whether a job other than [job] holds the machine.
  bool heldByOther(Object job) => _holder != null && !identical(_holder, job);

  /// Takes the machine for [job] and slows or pauses the board engines,
  /// whose pane says so while it is [doing] that: `searching`. False,
  /// changing nothing, when another job holds it; taking it again for the
  /// same job only changes what it is doing.
  bool take(Object job, String doing, {required EngineJobKind kind}) {
    if (heldByOther(job)) return false;
    final changed = _holder == null || kind != _activeKind;
    _activeKind = kind;
    _holder = job;
    final cores = kind.sharesBoard ? boardCores() : 0;
    for (final board in _boards) {
      if (cores > 0) {
        board.share(job, 'Slower while $doing', cores: cores);
      } else {
        board.pause(job, 'Paused while $doing');
      }
    }
    if (changed && !_disposed) notifyListeners();
    return true;
  }

  /// Gives the machine back and lets the board engines follow their boards
  /// on their own threads again. Nothing happens unless [job] holds it.
  void release(Object job) {
    if (!identical(_holder, job)) return;
    _holder = null;
    _activeKind = null;
    for (final board in _boards) {
      board.resume(job);
    }
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
