import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/pv_text.dart';
import '../../chess/repetition.dart';
import '../../chess/threat.dart';
import '../../diagnostics/log.dart';
import '../../engines/engine.dart';
import '../../engines/engine_line.dart';
import '../../engines/engine_supervisor.dart';
import '../board/board_claim.dart';
import '../document/document_session.dart';
import '../latest.dart';

sealed class EngineState {
  const EngineState();
}

final class EngineOff extends EngineState {
  const EngineOff();
}

final class EngineStarting extends EngineState {
  const EngineStarting();
}

final class EngineRunning extends EngineState {
  const EngineRunning(this.name, {this.notice});

  /// What the engine calls itself (UCI `id name`).
  final String name;

  /// Why this is not the engine the user chose, when it is not.
  final String? notice;
}

final class EngineFailed extends EngineState {
  const EngineFailed(this.reason);

  final String reason;
}

/// The engine is up but not following the board: another job has the
/// engines for now, and [reason] says which.
final class EnginePaused extends EngineState {
  const EnginePaused(this.reason);

  final String reason;
}

/// What the engine thinks of one position: the lines it has said something
/// about, in MultiPV order, scores from White's side.
///
/// A line is found by its own [EngineLine.multiPv] number, never by its
/// place in [lines], because a tick can carry 1 and 3 without 2 and the
/// third-best line must not be read as the best one.
final class AnalysisSnapshot {
  const AnalysisSnapshot({required this.fen, required this.lines});

  final Fen fen;
  final List<EngineLine> lines;

  /// The [multiPv]-th best line, or null when this snapshot has none.
  EngineLine? line(int multiPv) =>
      lines.where((line) => line.multiPv == multiPv).firstOrNull;

  EngineLine? get best => line(1);
}

/// What the side not to move would play if it were its turn: the first
/// move of the engine's best line in [fen] with the turn passed, as UCI.
typedef Threat = ({Fen fen, String uci});

/// How deep the look for a threat goes. A fixed depth, so that search ends
/// on its own, a moment before the board's own lines start behind it.
const threatDepth = 12;

/// Keeps the engine on the cursor position and publishes what it finds.
///
/// Owns the engine's lifetime for the workspace: [enable] starts it,
/// [disable] quits it. A snapshot goes out at most every 200 ms with the
/// latest of every line, so a fast engine cannot flood the UI, and at once
/// when a search ends. Knows nothing of the document beyond its position.
///
/// With the threat shown, each position is first searched with the turn
/// passed, to [threatDepth], on the same engine: the engine takes one
/// search at a time, and the board's lines queue behind that short one
/// rather than share the machine with a second process.
final class EngineAnalysis extends ChangeNotifier {
  /// [launch] is asked for an engine each time the analysis is enabled.
  ///
  /// [_elsewhere] is a position the board shows in place of the document's
  /// — the explorer Book's free board — which the engine follows while it is
  /// there.
  EngineAnalysis(
    this._session,
    this._launch, {
    this._multiPv = 3,
    this._elsewhere,
    this._switched,
  }) {
    _session.anyChange.addListener(_follow);
    _elsewhere?.addListener(_follow);
  }

  final DocumentSession _session;
  final ValueListenable<BoardClaim?>? _elsewhere;
  final Future<EngineStart> Function() _launch;

  /// Told when the user flips the switch, so the choice outlives the run.
  final void Function(bool on)? _switched;
  int _multiPv;

  /// How many lines each search asks for and the pane shows.
  int get multiPv => _multiPv;

  /// Asks for [lines] from now on: the search under way is started again
  /// with the new count, so the pane never shows rows a search will not
  /// have.
  void setLines(int lines) {
    if (lines == _multiPv) return;
    _multiPv = lines;
    _stopFollowing();
    _follow();
    _notify();
  }

  /// Quits the engine and starts another, for a change to how it runs —
  /// its threads or its table — that only a fresh process takes.
  Future<void> restart() async {
    if (!enabled) return;
    await disable();
    await enable();
  }

  /// Whether each position is also searched for what the other side
  /// threatens; off until the user's setting says otherwise.
  bool get threatShown => _threatShown;
  bool _threatShown = false;

  /// Shows or stops showing [threat]. Turning it on starts the position
  /// again, threat first; turning it off leaves the lines as they are.
  void showThreat(bool on) {
    if (on == _threatShown) return;
    _threatShown = on;
    if (on) {
      _stopFollowing();
      _follow();
    } else {
      _following?.stopThreat();
      _threat.value = null;
    }
    _notify();
  }

  /// The threat in the position analysed, once its search has ended; null
  /// while it is looked for, when it is not shown and when there is none.
  ValueListenable<Threat?> get threat => _threat;
  final _threat = ValueNotifier<Threat?>(null);

  EngineState _state = const EngineOff();
  Engine? _engine;

  /// The position analysed: the board's, which is the free board's while
  /// [_elsewhere] holds one, and a comment's line while one is shown.
  Fen get position => _claim?.fen ?? _session.cursor.boardFen;

  BoardClaim? get _claim => _shown ?? _elsewhere?.value;

  /// The position [show]n in place of any other.
  BoardClaim? _shown;

  /// Follows [claim] while its owner has it on the board, and null the board
  /// again.
  void show(BoardClaim? claim) {
    if (identical(claim, _shown)) return;
    _shown = claim;
    _follow();
    _notify();
  }

  PlayedFrom? get _played => switch (_claim) {
    final claim? => claim.played,
    null => _session.cursor.boardPlayed,
  };

  /// Who is keeping the analysis off the board, and why, oldest first. One
  /// entry per holder, so a search that ends during a training sitting does
  /// not bring back the lines the sitting hides.
  final _pauses = Map<Object, String>.identity();

  /// The jobs the engine shares the machine with, oldest first: the threads
  /// each leaves it, and what the pane says of it.
  final _shares = Map<Object, ({String reason, int cores})>.identity();

  /// The threads a search may use now; null for the engine's own.
  int? get _threads => _shares.values.map((share) => share.cores).minOrNull;
  _Following? _following;
  AnalysisSnapshot? _snapshot;

  /// Counts the times the engine has been asked for, so a launch that lands
  /// after a [disable] or a second [enable] is dropped instead of adopted.
  final _starts = Latest();

  /// Whether an engine that stopped answering has already been replaced
  /// since the analysis was switched on. One that wedges twice is not going
  /// to work, and a pane that restarts for ever never says so.
  bool _replaced = false;
  late final _buffer = _LineBuffer(
    every: const Duration(milliseconds: 200),
    onFlush: _publish,
  );
  bool _disposed = false;

  EngineState get state => switch (pausedFor) {
    final reason? when _state is EngineRunning => EnginePaused(reason),
    _ => switch ((_state, _shares.values.lastOrNull?.reason)) {
      (EngineRunning(:final name, :final notice), final reason?) =>
        EngineRunning(name, notice: [?notice, reason].join(' · ')),
      _ => _state,
    },
  };

  /// Always for the [position]: asked by somebody who heard of a move before
  /// this did, it has nothing yet rather than the last position's lines.
  AnalysisSnapshot? get snapshot =>
      _snapshot?.fen == position ? _snapshot : null;

  bool get enabled => _state is EngineStarting || _state is EngineRunning;

  bool get paused => _pauses.isNotEmpty;

  /// Whether a job has part of the machine ([share]).
  bool get sharing => _shares.isNotEmpty;

  /// Why the engine is paused: the reason of the latest [pause] still held;
  /// null while it is not paused.
  String? get pausedFor => _pauses.values.lastOrNull;

  /// Stops following the board for [holder] and says [reason] in the pane,
  /// keeping the engine warm, until [holder] resumes: it hides an answer,
  /// or needs the machine to itself.
  void pause(Object holder, String reason) {
    _shares.remove(holder);
    _pauses
      ..remove(holder)
      ..[holder] = reason;
    _stopFollowing();
    _clearSnapshot();
    _notify();
  }

  /// Goes on following the board, on [cores] threads, while [holder] has
  /// the rest of the machine, and says [reason] beside the lines, until
  /// [holder] resumes.
  void share(Object holder, String reason, {required int cores}) {
    _pauses.remove(holder);
    _shares
      ..remove(holder)
      ..[holder] = (reason: reason, cores: cores);
    _follow();
    _notify();
  }

  /// Lets go of [holder]'s pause or share. The board is followed again, from
  /// the position it is on now, once no other holder is keeping it paused.
  void resume(Object holder) {
    final paused = _pauses.remove(holder) != null;
    final shared = _shares.remove(holder) != null;
    if (!paused && !shared) return;
    _follow();
    _notify();
  }

  /// The user's own switch: on or off, and the choice is kept for the next
  /// launch. What a mode turns off for itself ([disable]) is not a choice.
  Future<void> turn(bool on) {
    _switched?.call(on);
    return on ? enable() : disable();
  }

  Future<void> enable() async {
    if (enabled) return;
    _replaced = false;
    await _start((reason) => reason);
  }

  /// Asks for an engine and takes it up, or reports why there is none.
  /// [failure] turns a launch failure into the sentence the pane shows, so a
  /// restart can say what it was recovering from.
  Future<void> _start(String Function(String reason) failure) async {
    final ticket = _starts.begin();
    _set(const EngineStarting());
    final start = await _launch();
    if (ticket.overtaken) {
      // Turned off, or gone, while the engine was coming up.
      if (start case Started(:final engine)) unawaited(engine.quit());
      return;
    }
    switch (start) {
      case StartFailed(:final reason):
        _set(EngineFailed(failure(reason)));
      case Started(:final engine, :final notice):
        _engine = engine;
        unawaited(engine.exited.then((exit) => _lost(engine, exit)));
        _set(EngineRunning(engine.name, notice: notice));
        _follow();
    }
  }

  Future<void> disable() async {
    _starts.cancel();
    final engine = _engine;
    _engine = null;
    _stopFollowing();
    _snapshot = null;
    _threat.value = null;
    _set(const EngineOff());
    await engine?.quit();
  }

  /// Analyses the position the board shows. That is the session's cursor
  /// position, and the start position before a chapter is open: the board
  /// is on screen either way, and a switch that says on with blank rows
  /// under it reads as an engine that does not work.
  void _follow() {
    final engine = _engine;
    if (engine == null || paused) {
      // Nothing is searching, so the last score is about a position the
      // cursor has left; the pane and the bar must not keep showing it.
      _clearSnapshot();
      return;
    }
    final fen = position;
    final played = _played;
    final threads = _threads;
    if (_following?.isOn(fen, played, threads) ?? false) return;
    _stopFollowing();
    if (_threat.value?.fen != fen) _threat.value = null;
    // Asked for first, so the engine runs it to its depth and then starts
    // the lines, which wait for it.
    final threat = _threatShown ? _lookForThreat(engine, fen) : null;
    final search = engine.analyse(
      fen,
      multiPv: multiPv,
      played: played,
      threads: threads,
    );
    _following = _Following(
      fen: fen,
      played: played,
      threads: threads,
      search: search,
      subscription: search.lines.listen((line) {
        // A line nobody asked for, whatever the engine means by it.
        if (line.multiPv < 1 || line.multiPv > multiPv) return;
        _buffer.add(line.forWhite(whiteToMove: fen.whiteToMove));
      }, onDone: _buffer.flush),
      threat: threat,
    );
    _snapshot = null;
    _notify();
  }

  /// Searches [fen] with the turn passed and publishes the best move found
  /// when the search ends at its depth. A look that is stopped — the
  /// cursor moved, the threat was turned off — is no longer listened to,
  /// so its shallow answer never lands; nor does one that ends short of
  /// [threatDepth] for any other reason, such as the engine exiting or a
  /// search that failed.
  _Look? _lookForThreat(Engine engine, Fen fen) {
    final passed = threatFen(fen);
    if (passed == null) return null;
    final search = engine.analyse(
      passed,
      multiPv: 1,
      depth: threatDepth,
      threads: _threads,
    );
    EngineLine? best;
    var failed = false;
    return (
      search: search,
      subscription: search.lines.listen(
        (line) {
          if (line.multiPv == 1) best = _playable(passed, line);
        },
        onError: (Object error) {
          failed = true;
          log.w('look for the threat in ${passed.value}', error);
        },
        onDone: () {
          if (failed) return;
          if (best case final line? when _reachedThreatDepth(line)) {
            _threat.value = (fen: fen, uci: line.pv.first);
          }
        },
      ),
    );
  }

  void _stopFollowing() {
    final following = _following;
    _following = null;
    _buffer.clear();
    if (following == null) return;
    following.stopThreat();
    unawaited(following.subscription.cancel());
    unawaited(following.search.stop());
  }

  void _publish(List<EngineLine> lines) {
    final fen = _following?.fen;
    if (fen == null) return;
    _snapshot = AnalysisSnapshot(
      fen: fen,
      lines: [for (final line in lines) _playable(fen, line)],
    );
    _notify();
  }

  void _clearSnapshot() {
    final had = _snapshot != null;
    // First, for whoever hears that the threat went and looks here.
    _snapshot = null;
    _threat.value = null;
    if (had) _notify();
  }

  /// The engine has gone. One that was killed for saying nothing is replaced
  /// once, because the position on the board still wants an evaluation and a
  /// fresh process usually gives one; anything else, and the pane says the
  /// engine stopped.
  void _lost(Engine engine, EngineExit exit) {
    if (_engine != engine) return; // we quit it ourselves
    final name = engine.name;
    _engine = null;
    _stopFollowing();
    _snapshot = null;
    _threat.value = null;
    if (exit == EngineExit.unresponsive && !_replaced) {
      _replaced = true;
      log.w('restart $name', 'it stopped answering and was killed');
      unawaited(
        _start(
          (reason) =>
              '$name did not answer and was restarted; the '
              'engine started in its place did not run: $reason',
        ),
      );
      return;
    }
    final (action, sentence) = exit == EngineExit.unresponsive
        ? ('engine $name stopped answering again', '$name is not answering')
        : ('engine $name exited on its own', '$name stopped unexpectedly');
    log.w(action);
    _set(EngineFailed(sentence));
  }

  void _set(EngineState state) {
    _state = state;
    _notify();
  }

  /// A search or an engine exit can land after the workspace has gone.
  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _starts.close();
    _session.anyChange.removeListener(_follow);
    _elsewhere?.removeListener(_follow);
    _stopFollowing();
    unawaited(_engine?.quit());
    _engine = null;
    _threat.dispose();
    super.dispose();
  }
}

/// [line] as far as its moves can be played from [fen]: half a line, or
/// one for another position, still gives its score, but no move nobody can
/// play is shown or drawn.
EngineLine _playable(Fen fen, EngineLine line) {
  final played = pvMoves(fen, line.pv).length;
  return played == line.pv.length
      ? line
      : line.withPv(line.pv.sublist(0, played));
}

/// Whether [line] is the threat search's verdict: it reached [threatDepth],
/// or it is a mate, where an engine may stop deepening early.
bool _reachedThreatDepth(EngineLine line) =>
    line.pv.isNotEmpty && (line.depth >= threatDepth || line.score is MateIn);

/// A search for a threat and the one listening to it.
typedef _Look = ({Search search, StreamSubscription<EngineLine> subscription});

final class _Following {
  _Following({
    required this.fen,
    required this.played,
    required this.threads,
    required this.search,
    required this.subscription,
    required this.threat,
  });

  final Fen fen;
  final PlayedFrom? played;
  final int? threads;
  final Search search;
  final StreamSubscription<EngineLine> subscription;
  _Look? threat;

  /// Whether this is [fen] with the same positions before it, since by
  /// another road a move may be a repetition that was none, on [threads].
  bool isOn(Fen fen, PlayedFrom? played, int? threads) =>
      fen == this.fen &&
      threads == this.threads &&
      played?.root == this.played?.root &&
      listEquals(played?.moves, this.played?.moves);

  /// Ends the look for a threat, if one is on; the lines queued behind it
  /// start at once.
  void stopThreat() {
    final look = threat;
    threat = null;
    if (look == null) return;
    unawaited(look.subscription.cancel());
    unawaited(look.search.stop());
  }
}

/// The latest line per MultiPV number, handed out at most once per [every]:
/// the first line after a flush starts the clock, and whatever has arrived
/// when it rings goes out together. A number the engine has not revisited
/// keeps the line it last gave, on purpose, so a deepening line does not
/// blink out of the pane between the ticks that mention it.
final class _LineBuffer {
  _LineBuffer({required this.every, required this.onFlush});

  final Duration every;
  final void Function(List<EngineLine> lines) onFlush;
  final _latest = <int, EngineLine>{};
  Timer? _timer;

  void add(EngineLine line) {
    _latest[line.multiPv] = line;
    _timer ??= Timer(every, flush);
  }

  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_latest.isEmpty) return;
    final lines = _latest.values.toList()
      ..sort((a, b) => a.multiPv.compareTo(b.multiPv));
    onFlush(List.unmodifiable(lines));
  }

  void clear() {
    _timer?.cancel();
    _timer = null;
    _latest.clear();
  }
}
