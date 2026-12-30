import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/generation/eval.dart';
import '../../chess/opponent_model.dart';
import '../../chess/pgn/tree_edit.dart' show moveNode;
import '../../chess/pv_text.dart';
import '../../chess/uci_move.dart';
import '../../diagnostics/log.dart';
import '../../engines/engine.dart';
import '../../engines/engine_line.dart';
import '../../engines/engine_supervisor.dart';
import '../../engines/fixed_depth.dart';
import '../../engines/move_policy.dart';
import '../../storage/player_reports.dart';
import '../../workspace/analysis/engine_jobs.dart';
import '../../workspace/latest.dart';
import 'player_analysis.dart';
import 'player_games.dart';
import 'practical_probe.dart';

final class PlayerWeakness {
  const PlayerWeakness(
    this.position,
    this.score,
    this.line,
    this.unseen, {
    this.practicalGain,
  });
  final double? practicalGain;
  final PlayerPosition position;

  /// From the player's perspective. Negative means a chance for us.
  final Score score;
  final List<String> line;
  final bool unseen;
  String get title =>
      unseen ? 'Strong reply absent from these games' : 'Unfavourable position';
  String get continuation => pvText(position.fen, line);

  /// The position and the reply: the same across runs and settings, so a
  /// dismissal outlives the report it was made on.
  String get key => '${position.key} ${line.firstOrNull ?? ''}';
}

/// Finite engine work over a frozen player/colour corpus. Ordinary analysis
/// keeps its own engine; stopping this job never stops the board's engine.
final class PlayerHunt extends ChangeNotifier {
  PlayerHunt(
    this.analysis,
    this.launch, {
    this.model,
    this.chosenModel,
    this._jobs,
    PlayerReports? reports,
  }) : reports = reports ?? PlayerReports() {
    analysis.addListener(_inputsChanged);
  }
  final PlayerAnalysis analysis;
  final MovePolicy? model;

  /// Which network [model] asks now, where the app has a choice of them: a
  /// report's practical chances are one model's, and are not shown for
  /// another.
  final OpponentModel Function()? chosenModel;
  final PlayerReports reports;
  Object? _inputs;
  String? _activeReportKey;
  Map<String, int> _scores = {};
  bool _practical = false;
  int _rating = 1800, _probes = 10, _depth = 14, _limit = 100;
  int _probed = 0;
  String? practicalWarning;
  final Future<EngineStart> Function() launch;

  /// The check is one of the heavy engine jobs: it does not start while
  /// another holds the machine.
  final EngineJobs? _jobs;

  /// What the run under way holds the machine as: each run its own, so one
  /// still ending never gives away what the next has taken.
  Object? _holding;
  Engine? _engine;
  Search? _search;
  bool running = false, _disposed = false;
  int done = 0, total = 0;
  final _hunts = Latest();
  String? error;
  List<PlayerWeakness> findings = [];
  PlayerCorpus? _corpus;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  int get depth => _depth;
  int get limit => _limit;
  bool get practical => _practical;
  int get rating => _rating;
  int get probes => _probes;

  /// Changes the settings of the next run, and drops the findings of other
  /// settings. Nothing changes while a run is going.
  void configure({
    int? depth,
    int? limit,
    bool? practical,
    int? rating,
    int? probes,
  }) {
    if (running) return;
    _depth = depth ?? _depth;
    _limit = limit ?? _limit;
    _practical = practical ?? _practical;
    _rating = rating ?? _rating;
    _probes = probes ?? _probes;
    _inputsChanged();
  }

  Object get _inputKey => (
    analysis.corpus,
    analysis.side,
    analysis.query,
    analysis.recentDays,
    analysis.speeds.join(','),
    analysis.minGames,
    analysis.minPly,
    depth,
    limit,
    practical,
    rating,
    probes,
    _otherModel,
  );

  /// The chosen model's name where it tells a report apart: only with
  /// practical chances, and not for Maia, whose reports were kept before
  /// there was a choice and keep their keys.
  String? get _otherModel => switch (chosenModel?.call()) {
    final model? when practical && model != OpponentModel.maia => model.name,
    _ => null,
  };
  String get _reportKey => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            analysis.fingerprint,
            analysis.side.name,
            analysis.query,
            analysis.recentDays,
            [for (final speed in analysis.speeds) speed.name]..sort(),
            analysis.minGames,
            analysis.minPly,
            depth,
            limit,
            practical,
            rating,
            probes,
            ?_otherModel,
          ]),
        ),
      )
      .toString();
  void _inputsChanged() {
    if (_inputs == _inputKey && !analysis.busy) return;
    // Not recorded while a load runs: the first notify after it ends, or is
    // cancelled or fails with the corpus unchanged, restores the report.
    _inputs = analysis.busy ? null : _inputKey;
    stop();
    findings = [];
    analysis.evals.clear();
    _scores = {};
    done = total = 0;
    _corpus = analysis.corpus;
    if (_corpus != null && !analysis.busy) unawaited(_restore(_hunts.now));
    _notify();
  }

  Future<void> _restore(Ticket ticket) async {
    final data = await reports.read(_reportKey);
    if (ticket.overtaken || data == null || running) return;
    try {
      final positions = {for (final p in analysis.positions) p.key: p};
      final restored = <PlayerWeakness>[];
      for (final row in data['findings'] as List) {
        final value = row as Map;
        final position = positions[value['position']];
        if (position == null) continue;
        final cp = value['cp'] as int;
        restored.add(
          PlayerWeakness(
            position,
            scoreFromPacked(cp),
            List<String>.from(value['pv'] as List),
            value['unseen'] == true,
            practicalGain: (value['practical'] as num?)?.toDouble(),
          ),
        );
      }
      final (reportDone, reportTotal) = (
        data['done'] as int,
        data['total'] as int,
      );
      final evals = Map<String, int>.from(data['evals'] as Map);
      // Everything is read before any of it is shown.
      findings = restored;
      done = reportDone;
      total = reportTotal;
      analysis.evals.addAll(evals);
      analysis.changed();
      _notify();
    } on Object catch (error) {
      // A derived cache: Analyze makes it again.
      log.w('restore a player report', error);
    }
  }

  void _keep() {
    if (_corpus == null || done == 0) return;
    final data = <String, Object?>{
      'version': 1,
      'player': analysis.player?.id,
      'done': done,
      'total': total,
      'evals': Map.of(_scores),
      'findings': [
        for (final f in findings)
          {
            'position': f.position.key,
            'cp': packedCp(f.score).cp,
            'pv': f.line,
            'unseen': f.unseen,
            'practical': f.practicalGain,
          },
      ],
    };
    final key = _activeReportKey;
    if (key == null) return;
    final writing = reports.keep(key, data);
    analysis.pending.watch(this, writing);
  }

  Future<void> start() async {
    if (running || analysis.busy || analysis.corpus == null) return;
    if (analysis.deletingPlayer) return;
    if (!_takeMachine()) return _notify();
    _corpus = analysis.corpus;
    final ticket = _hunts.begin();
    _activeReportKey = _reportKey;
    _inputs = _inputKey;
    running = true;
    done = 0;
    error = null;
    findings = [];
    analysis.evals.clear();
    _probed = 0;
    practicalWarning = null;
    final candidates = analysis.positions.toList()
      ..sort((a, b) => b.count.compareTo(a.count));
    final positions = candidates.take(limit).toList();
    total = positions.length;
    _notify();
    Engine? engine;
    try {
      if (!await analysis.currentSources()) {
        throw StateError('Saved games changed. Reload the player first.');
      }
      if (ticket.overtaken) return;
      switch (await launch()) {
        case Started(engine: final started):
          engine = started;
        case StartFailed(:final reason):
          throw StateError(reason);
      }
      if (ticket.overtaken) return;
      _engine = engine;
      final scores = _scores = <String, int>{};
      // Looked up once per run; the first entry per key, as before.
      final corpusAt = <String, PlayerPosition>{};
      for (final at in _corpus!.positions) {
        corpusAt.putIfAbsent(at.key, () => at);
      }
      for (final position in positions) {
        if (ticket.overtaken) return;
        await _evaluate(engine, position, corpusAt, scores, ticket);
        if (ticket.overtaken) return;
        done++;
        _notify();
      }
      final current = await analysis.currentSources();
      // A run overtaken meanwhile leaves the findings to the one after it.
      if (ticket.overtaken) return;
      if (!current) {
        findings = [];
        throw StateError(
          'Games changed during analysis. Reload and run again.',
        );
      }
      analysis.evals.addAll(scores);
      // Kept before the listeners hear of it, in case one ends this run.
      _keep();
      analysis.changed();
    } on Object catch (e) {
      if (ticket.current) error = '$e';
    } finally {
      await engine?.quit();
      if (ticket.current) {
        _release();
        running = false;
        _engine = null;
        _search = null;
        _notify();
      }
    }
  }

  Future<void> _evaluate(
    Engine engine,
    PlayerPosition position,
    Map<String, PlayerPosition> corpusAt,
    Map<String, int> scores,
    Ticket ticket,
  ) async {
    final ourTurn = position.fen.whiteToMove == (position.side == Side.white);
    final lines = await _lines(
      engine,
      position.fen,
      ticket,
      multiPv: !ourTurn && practical ? 3 : 1,
    );
    if (ticket.overtaken) return;
    final best = lines.first;
    final score = ourTurn ? best.score : best.score.negated;
    final cp = packedCp(score).cp;
    scores[position.key] = cp;
    // Presence is taken from the full corpus, while frequency is from the
    // filtered view. Missing evidence is never called a forced refutation.
    final unseen =
        !ourTurn &&
        best.pv.isNotEmpty &&
        !_met(position, best.pv.first, corpusAt);
    if (cp <= -50 || (unseen && cp <= 30)) {
      findings = _worthTelling([
        ...findings,
        PlayerWeakness(position, score, best.pv, unseen),
      ]);
    }
    if (!ourTurn) await _probe(engine, position, lines, ticket);
  }

  Future<List<EngineLine>> _lines(
    Engine engine,
    Fen fen,
    Ticket ticket, {
    int multiPv = 1,
  }) async {
    final search = engine.analyse(fen, multiPv: multiPv, depth: depth);
    _search = search;
    final lines = await lastLines(search);
    if (ticket.overtaken) return const [];
    // A line without moves is of a game that is over, whatever its depth.
    bool counts(EngineLine line) => settledAt(line, depth) || line.pv.isEmpty;
    final best = lines[1];
    if (best == null || !counts(best)) {
      throw StateError(
        'The engine stopped before reaching the requested depth.',
      );
    }
    return [
      for (final n in lines.keys.toList()..sort())
        if (counts(lines[n]!)) lines[n]!,
    ];
  }

  Future<void> _probe(
    Engine engine,
    PlayerPosition position,
    List<EngineLine> lines,
    Ticket ticket,
  ) async {
    final model = this.model;
    if (!practical ||
        model == null ||
        _probed >= probes ||
        practicalWarning != null) {
      return;
    }
    _probed++;
    final best = lines.first;
    final baseline = expectedScore(packedCp(best.score));
    for (final candidate in lines) {
      if (ticket.overtaken) return;
      if (packedCp(best.score).cp - packedCp(candidate.score).cp > 50) continue;
      try {
        final estimate = await practicalScore(
          start: position.fen,
          candidate: candidate,
          model: model,
          rating: rating,
          cancelled: () => ticket.overtaken,
          evaluate: (fen) async =>
              (await _lines(engine, fen, ticket)).firstOrNull,
        );
        if (ticket.overtaken) return;
        if (estimate != null && estimate > baseline + .05) {
          findings.add(
            PlayerWeakness(
              position,
              candidate.score.negated,
              candidate.pv,
              false,
              practicalGain: estimate - baseline,
            ),
          );
        }
      } on Object catch (e) {
        if (ticket.current) practicalWarning = 'Practical search skipped: $e';
        return;
      }
    }
  }

  /// Whether the run may start; [error] says what it waits for when not.
  bool _takeMachine() {
    final jobs = _jobs;
    if (jobs == null) return true;
    final run = Object();
    const kind = EngineJobKind.playerCheck;
    if (!jobs.take(run, 'checking a player', kind: kind)) {
      error = jobs.blockingMessage;
      return false;
    }
    _holding = run;
    return true;
  }

  void _release() {
    if (_holding case final run?) _jobs?.release(run);
    _holding = null;
  }

  void stop() {
    if (running) _keep();
    _release();
    _activeReportKey = null;
    _hunts.cancel();
    final search = _search, engine = _engine;
    _search = null;
    _engine = null;
    running = false;
    if (search != null) unawaited(search.stop());
    if (engine != null) unawaited(engine.quit());
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _hunts.close();
    analysis.removeListener(_inputsChanged);
    stop();
    super.dispose();
  }
}

/// Whether the player's games hold [reply] from [position], or the position
/// it leads to by another order of moves.
bool _met(
  PlayerPosition position,
  String reply,
  Map<String, PlayerPosition> corpusAt,
) {
  if (corpusAt[position.key]!.moves.containsKey(
    _asPlayed(position.fen, reply),
  )) {
    return true;
  }
  final move = parseUci(reply);
  final after = move == null ? null : moveNode(position.fen, move)?.fen;
  return after != null &&
      corpusAt.containsKey('${position.side.name}:${after.position}');
}

/// How much worse than a bad position before it a position must be to be
/// news of its own, in centipawns.
const _newsCp = 25;

/// [findings] by games and badness, without the unfavourable positions that
/// only go on from one listed already: a line half a pawn worse stays so on
/// every move after it, and is one weakness, not ten.
List<PlayerWeakness> _worthTelling(List<PlayerWeakness> findings) {
  int cpOf(PlayerWeakness f) => packedCp(f.score).cp;
  bool goesOnFrom(PlayerWeakness later, PlayerWeakness earlier) =>
      cpOf(earlier) <= -50 &&
      earlier.practicalGain == null &&
      earlier.position.start == later.position.start &&
      earlier.position.line.length < later.position.line.length &&
      listEquals(
        earlier.position.line,
        later.position.line.sublist(0, earlier.position.line.length),
      ) &&
      cpOf(later) > cpOf(earlier) - _newsCp;
  return [
    for (final f in findings)
      if (f.unseen ||
          f.practicalGain != null ||
          !findings.any((earlier) => goesOnFrom(f, earlier)))
        f,
  ]..sort(
    (a, b) => (b.position.count * (-cpOf(b) + 100)).compareTo(
      a.position.count * (-cpOf(a) + 100),
    ),
  );
}

/// [uci] spelled as the games' moves are: castling king onto rook (`e8h8`)
/// where the engine names it king to its square (`e8g8`).
String _asPlayed(Fen fen, String uci) => switch (parseUci(uci)) {
  final move? => moveNode(fen, move)?.uci ?? uci,
  null => uci,
};

Score scoreFromPacked(int cp) {
  if (cp.abs() < mateSaturationCp) return Centipawns(cp);
  if (cp == mateBaseCp) return const MateIn(0).negated;
  return MateIn((mateBaseCp - cp.abs()) * cp.sign);
}
