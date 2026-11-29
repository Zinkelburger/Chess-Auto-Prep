/// How HypeBeast, the bughouse engine, is read back: the `info` lines of a
/// search, its coordinator's `hb_coord` and `hb_summary` reports and its
/// joint `bestmove`, and how its scores are shown.
///
/// HypeBeast is Fairy-Stockfish playing one seat of a bughouse table: it is
/// told both boards and the seat (a board and the colour to move there) and
/// searches that board. Its lines are that board's moves alone, scored in
/// centipawns from the side to move there. The Bughouse mode shows every
/// score in pawns from A + B's side — White on board 1, Black on board 2 —
/// so a score read for a seat of C + D changes sign ([TableScore.forSeat]).
///
/// With `Coordination` on, the engine searches the partner board first
/// (silently), then streams this board's main line, then compares the
/// moves that matter across the boards and reports them in `hb_coord`
/// before `bestmove`; its decision may differ from the main line's move.
/// [seatRows] turns what was read into the rows the mode shows, as the
/// website's driver does.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:dartchess/dartchess.dart' show Role, Side;

import 'table.dart';

/// One search line of the board searched: its MultiPV rank, how deep, its
/// score from the side to move there (centipawns or plies to mate, + when
/// the side to move is better), how many nodes the search had, and its
/// moves as plain UCI moves of that board (`e2e4`, `N@f3`, `e7e8q`).
final class SeatLine {
  const SeatLine({
    required this.multipv,
    required this.depth,
    this.seldepth = 0,
    this.nodes = 0,
    this.cp,
    this.mate,
    this.bound = false,
    this.pv = const [],
  });

  final int multipv;
  final int depth;
  final int seldepth;
  final int nodes;
  final int? cp;
  final int? mate;

  /// Whether the score is only a bound (`lowerbound`, `upperbound`).
  final bool bound;
  final List<String> pv;

  bool get scored => cp != null || mate != null;
}

/// One `info` line read, or null when it says nothing of the search: an
/// `info string`, or a line without a depth. A line with no `pv` is the
/// engine's closing verdict on its main search (`info depth 17 score cp
/// 263 nodes 1126201 time 1960`), printed just before its summary.
SeatLine? parseSeatInfo(String line) {
  if (!line.startsWith('info ') || line.startsWith('info string')) return null;
  final tokens = line.trim().split(RegExp(r'\s+'));
  int? depth;
  var seldepth = 0, multipv = 1, nodes = 0;
  int? cp, mate;
  var bound = false;
  var pv = const <String>[];
  for (var i = 1; i < tokens.length; i++) {
    int? next() => i + 1 < tokens.length ? int.tryParse(tokens[++i]) : null;
    switch (tokens[i]) {
      case 'depth':
        depth = next();
      case 'seldepth':
        seldepth = next() ?? 0;
      case 'multipv':
        multipv = next() ?? 1;
      case 'nodes':
        nodes = next() ?? 0;
      case 'score' when i + 2 < tokens.length:
        final kind = tokens[++i];
        final value = int.tryParse(tokens[++i]);
        if (kind == 'cp') cp = value;
        if (kind == 'mate') mate = value;
        if (i + 1 < tokens.length &&
            (tokens[i + 1] == 'lowerbound' || tokens[i + 1] == 'upperbound')) {
          bound = true;
          i++;
        }
      case 'pv':
        pv = List.unmodifiable(tokens.sublist(i + 1));
        i = tokens.length;
    }
  }
  if (depth == null) return null;
  return SeatLine(
    multipv: multipv,
    depth: depth,
    seldepth: seldepth,
    nodes: nodes,
    cp: cp,
    mate: mate,
    bound: bound,
    pv: pv,
  );
}

/// A move the coordinator compared, with its scores from the searching
/// side in centipawns: [l] on its board alone, [s] with what it sends the
/// partner. Either is null when the coordinator did not score it.
final class Candidate {
  const Candidate(this.move, {this.l, this.s});

  final String move;
  final int? l;
  final int? s;

  /// The score shown for it: [s], else [l].
  int? get score => s ?? l;
}

/// The engine's own score and line for the move it decided on, from the
/// searching side: centipawns, or moves to mate ([mate], + when the side
/// searching mates), how deep, and the line from the move on.
typedef DecisionLine = ({
  String move,
  int? cp,
  int? mate,
  int depth,
  List<String> pv,
});

/// The coordinator's report: why it chose as it did, the moves it compared
/// in the order it printed them, and — from engine versions after v1.1.2 —
/// its own line for the move it decided on.
final class Coordination {
  const Coordination(this.reason, this.candidates, {this.decisionLine});

  final String reason;
  final List<Candidate> candidates;
  final DecisionLine? decisionLine;
}

/// The JSON of an `info string hb_coord` line, or null when it does not
/// read. A report without candidates (a mate the team wins outright, or a
/// seat that sits) has an empty list. Its `decision_line`, when there is
/// one that reads, is [Coordination.decisionLine].
Coordination? parseCoordination(String json) {
  final Object? raw;
  try {
    raw = jsonDecode(json);
  } on FormatException {
    return null;
  }
  if (raw is! Map<String, Object?>) return null;
  int? score(Object? value) => value is num ? value.round() : null;
  return Coordination(
    raw['reason'] is String ? raw['reason']! as String : '',
    List.unmodifiable([
      if (raw['candidates'] case final List<Object?> candidates)
        for (final candidate in candidates)
          if (candidate case {'move': final String move})
            Candidate(move, l: score(candidate['L']), s: score(candidate['S'])),
    ]),
    decisionLine: switch (raw['decision_line']) {
      {'move': final String move} && final Map<String, Object?> line
          when move.isNotEmpty &&
              (score(line['cp']) != null || score(line['mate']) != null) =>
        (
          move: move,
          cp: score(line['mate']) == null ? score(line['cp']) : null,
          mate: score(line['mate']),
          depth: score(line['depth']) ?? 0,
          pv: List<String>.unmodifiable(switch (line['pv']) {
            final List<Object?> pv when pv.firstOrNull == move =>
              pv.whereType<String>(),
            _ => [move],
          }),
        ),
      _ => null,
    },
  );
}

/// The `key=value` pairs of an `info string hb_summary` line. A value the
/// engine writes with spaces in it (`hold=partner_cp=209 mated_plies=2 …`)
/// is cut at its first space and its other words read as pairs of their
/// own; the summary's keys come in alphabetical order, so a key written
/// twice that way keeps the engine's own value when it comes later.
Map<String, String> parseSummary(String text) => {
  for (final pair in text.trim().split(RegExp(r'\s+')))
    if (pair.indexOf('=') case final at when at > 0)
      pair.substring(0, at): pair.substring(at + 1),
};

/// A score as `hb_summary` writes it (`main_score_cp`): centipawns from the
/// searching side, or a mate as 100000 less the plies to it (negative when
/// the side searching is mated). Read as centipawns or moves to mate, as
/// an `info` line has it; null for `none` or a value that does not read.
({int? cp, int? mate})? parseSummaryScore(String? text) {
  final value = int.tryParse(text ?? '');
  if (value == null) return null;
  if (value.abs() < _summaryMate) return (cp: value, mate: null);
  final plies = 100000 - value.abs();
  return (cp: null, mate: value > 0 ? (plies + 1) ~/ 2 : -(plies ~/ 2));
}

/// Where `hb_summary`'s mates start: centipawn scores stay far below it
/// (the engine's largest is about 15000), its mates above 99000.
const _summaryMate = 50000;

/// What one more piece in a colour's hand gains it on a board: centipawns
/// from that colour's side ([cp]), or a mate the piece makes possible.
final class PieceGain {
  const PieceGain(int this.cp) : mate = false;
  const PieceGain.mate() : cp = null, mate = true;

  final int? cp;
  final bool mate;

  @override
  bool operator ==(Object other) =>
      other is PieceGain && other.cp == cp && other.mate == mate;

  @override
  int get hashCode => Object.hash(cp, mate);

  @override
  String toString() => mate ? 'mate' : '$cp';
}

/// The pieces a hand holds, pawn to queen, as the hands show them.
const handRoles = [Role.pawn, Role.knight, Role.bishop, Role.rook, Role.queen];

/// What one more piece in hand is worth on [board], to each colour: the
/// engine's `hb_values` table, measured to [depth], either on the board
/// itself ([onBoard], by `hbvalues`) or by the partner board's search,
/// which measures it to price what captures there send here.
final class PieceValues {
  const PieceValues({
    required this.board,
    required this.onBoard,
    required this.depth,
    required this.gains,
  });

  final BoardNumber board;
  final bool onBoard;
  final int depth;

  /// Each colour's gain for each piece; a piece left out was not measured.
  final Map<(Side, Role), PieceGain> gains;

  PieceGain? gain(Side side, Role role) => gains[(side, role)];

  /// The table to show of two for one board: the deeper, and at equal
  /// depth the one measured on the board itself.
  static PieceValues? deeper(PieceValues? a, PieceValues? b) {
    if (a == null || b == null) return a ?? b;
    if (a.depth != b.depth) return a.depth > b.depth ? a : b;
    return b.onBoard && !a.onBoard ? b : a;
  }
}

/// The JSON of an `info string hb_values` line, or null when it does not
/// read: `board` A or B (the board the values are for), `source`
/// (`partner` or `board`), `depth`, and `white` and `black` with `P N B R
/// Q` each a gain in centipawns, `"mate"`, or null for one not measured.
PieceValues? parsePieceValues(String json) {
  final Object? raw;
  try {
    raw = jsonDecode(json);
  } on FormatException {
    return null;
  }
  if (raw is! Map<String, Object?>) return null;
  final board = switch (raw['board']) {
    'A' => BoardNumber.one,
    'B' => BoardNumber.two,
    _ => null,
  };
  final depth = raw['depth'];
  if (board == null || depth is! num) return null;
  const letters = {
    Role.pawn: 'P',
    Role.knight: 'N',
    Role.bishop: 'B',
    Role.rook: 'R',
    Role.queen: 'Q',
  };
  return PieceValues(
    board: board,
    onBoard: raw['source'] == 'board',
    depth: depth.round(),
    gains: Map.unmodifiable({
      for (final side in Side.values)
        if (raw[side.name] case final Map<String, Object?> colour)
          for (final role in handRoles)
            (side, role): ?switch (colour[letters[role]]) {
              final num cp => PieceGain(cp.round()),
              'mate' => const PieceGain.mate(),
              _ => null,
            },
    }),
  );
}

/// What a seat chose on its board: a move, or to sit ([move] null).
final class SeatDecision {
  const SeatDecision(this.move);

  final String? move;

  bool get sits => move == null;

  @override
  bool operator ==(Object other) => other is SeatDecision && other.move == move;

  @override
  int get hashCode => move.hashCode;

  @override
  String toString() => move ?? 'pass';
}

/// `bestmove (g8f6,pass)` → the seat's half for [board]: a move, or a sit
/// for `pass`. Null for `(none)` (no legal move) or a line that does not
/// read. A plain `bestmove e2e4` is read as that move.
SeatDecision? parseBestMove(String line, BoardNumber board) {
  final fields = line.trim().split(RegExp(r'\s+'));
  if (fields.length < 2 || fields.first != 'bestmove') return null;
  final token = fields[1];
  final String half;
  if (token.startsWith('(') && token.endsWith(')') && token.contains(',')) {
    final halves = token.substring(1, token.length - 1).split(',');
    if (halves.length != 2) return null;
    half = halves[board == BoardNumber.one ? 0 : 1].trim();
  } else {
    half = token;
  }
  return switch (half) {
    'pass' => const SeatDecision(null),
    '' || 'none' || '(none)' || '0000' => null,
    _ => SeatDecision(half),
  };
}

/// What a search has shown so far: its lines by MultiPV rank, the
/// coordinator's report once printed, the size of the search, and the
/// engine's summary of its decision (`hb_summary`, just before `bestmove`).
final class SeatReport {
  const SeatReport({
    this.lines = const [],
    this.coordination,
    this.nodes = 0,
    this.summary = const {},
    this.error,
    this.values,
  });

  /// The last table of what one more piece in hand is worth that the
  /// search printed (`hb_values`): for the partner board in a coordinated
  /// search, for the board measured in `hbvalues`.
  final PieceValues? values;

  final List<SeatLine> lines;
  final Coordination? coordination;
  final int nodes;
  final Map<String, String> summary;

  /// What the engine said went wrong (`info string hb_error …`), without
  /// its `hb_error`: `position illegal move …`. A search that printed one
  /// answered something other than the question asked.
  final String? error;

  SeatLine? get main => lines.where((line) => line.multipv == 1).firstOrNull;

  /// The score of the engine's main search on its board, from the side to
  /// move there: the last iteration it completed (`main_score_cp`), which
  /// stands for the board when the decision has no score of its own. Null
  /// before the summary, or when the main search did not end exactly.
  ({int? cp, int? mate})? get mainScore =>
      parseSummaryScore(summary['main_score_cp']);

  /// Why the engine decided as it did (`hold_mated`, `kept_main`, …).
  String? get reason => summary['reason'];
}

/// Reads one search's output line by line into a [SeatReport].
///
/// - A MultiPV 1 line with only a bound is noise and is passed over; a
///   later rank may only ever have bounds and is kept.
/// - The engine prints a block per iteration, line 1 first. The lines shown
///   are the last block in which every line was searched at line 1's depth:
///   a line one or more depths behind line 1 is from an earlier iteration.
///   A block is shown once it has as many lines as the one before it, so
///   rows do not drop out while the next block is printed. The last block
///   of a stopped search usually fails this (the lines its unfinished
///   iteration did not reach keep the previous depth's score under the new
///   depth's number, or the previous depth's), and the block before it
///   stays; [seatRows] sorts the lines by score.
/// - A search that ends on time may still print a level last block with a
///   line cut short under a provisional score (an aspiration window widened,
///   printed without a bound). The engine's closing line without a pv
///   (`info depth 13 score cp -113 …`) names the depth it completed: the
///   lines shown are then the last level block at that depth or less.
/// - An `info string hb_error …` is kept as [SeatReport.error].
final class SeatReader {
  /// The block being printed, the last one shown, and every level block
  /// shown before it, for the closing line to go back to.
  var _block = <int, SeatLine>{};
  var _shown = <int, SeatLine>{};
  final _levels = <Map<int, SeatLine>>[];
  Coordination? _coordination;
  int _nodes = 0;
  int? _totalNodes;
  Map<String, String> _summary = const {};
  String? _error;
  PieceValues? _values;

  SeatReport get report => SeatReport(
    lines: List.unmodifiable(
      _shown.values.toList()..sort((a, b) => a.multipv.compareTo(b.multipv)),
    ),
    coordination: _coordination,
    nodes: _totalNodes ?? _nodes,
    summary: _summary,
    error: _error,
    values: _values,
  );

  /// Reads [line]; true when the report changed.
  bool read(String line) {
    if (line.startsWith('info string ')) return _string(line.substring(12));
    final info = parseSeatInfo(line);
    if (info == null) return false;
    final grew = info.nodes > _nodes;
    if (grew) _nodes = info.nodes;
    if (info.pv.isEmpty) return _closed(info.depth) || grew;
    if (info.bound && info.multipv == 1) return grew;
    if (info.multipv == 1) {
      _block = {1: info};
    } else {
      _block[info.multipv] = info;
    }
    final depth = _block[1]?.depth;
    final level = depth != null && _block.values.every((l) => l.depth == depth);
    if (!level || _block.length < _shown.length) return grew;
    _shown = Map.of(_block);
    _levels.add(_shown);
    return true;
  }

  /// The closing line: the search completed [depth]. True when the lines
  /// shown went back to a block at that depth.
  bool _closed(int depth) {
    final kept = _levels.lastWhere(
      (block) => block[1]!.depth <= depth,
      orElse: () => _shown,
    );
    if (identical(kept, _shown)) return false;
    _shown = kept;
    return true;
  }

  bool _string(String text) {
    final space = text.indexOf(' ');
    final kind = space < 0 ? text : text.substring(0, space);
    final body = space < 0 ? '' : text.substring(space + 1);
    switch (kind) {
      case 'hb_coord':
        final coordination = parseCoordination(body);
        if (coordination == null) return false;
        _coordination = coordination;
        return true;
      case 'hb_error':
        _error ??= body;
        return true;
      case 'hb_values':
        final values = parsePieceValues(body);
        if (values == null) return false;
        _values = values;
        return true;
      case 'hb_summary':
        _summary = Map.unmodifiable(parseSummary(body));
        _totalNodes =
            int.tryParse(_summary['total_nodes'] ?? '') ?? _totalNodes;
        return true;
    }
    return false;
  }
}

/// One row the mode shows for a board: the move ([move] null for a sit),
/// its score from the side to move (none when the engine did not score
/// it), and the board's moves from it on. [clipped] when the score is the
/// coordinator's and sits at its ±2000 limit: the move is at least that
/// good, or that bad.
typedef SeatRow = ({
  String? move,
  int? cp,
  int? mate,
  List<String> pv,
  bool clipped,
});

/// The coordinator's scores stop at this many centipawns either way.
const coordinatorClip = 2000;

/// The rows for a seat's search, at most [count].
///
/// Searched alone ([coordinated] false): the lines best first by score for
/// the side to move (a mate for it first, the quicker the better; one
/// against it last), each with its whole line.
///
/// With the coordinator: while it searches, the main line; once [decision]
/// is known, the decision first (a sit as a row of its own, with no score),
/// then the other moves the coordinator compared, best first by `S`, else
/// `L`, then those it did not score. One board's rows share one scale: when
/// the coordinator scored the decision, every row has the coordinator's
/// score, the decision's too. A row's line is the engine's own line for
/// the decision ([Coordination.decisionLine]) when it gave one, the main
/// line for the main line's move, else that one move; a score at the
/// coordinator's limit gives way to a mate that line knows. A decision the
/// coordinator did not score has the score of the engine's line for it,
/// or of the main line when it is the main line's move.
List<SeatRow> seatRows(
  SeatReport report, {
  required bool coordinated,
  SeatDecision? decision,
  required int count,
}) {
  SeatRow rowOf(SeatLine line) => (
    move: line.pv.first,
    cp: line.cp,
    mate: line.mate,
    pv: line.pv,
    clipped: false,
  );
  if (!coordinated) {
    final lines = report.lines.where((line) => line.pv.isNotEmpty).toList()
      ..sort((a, b) {
        final better = _strength(b).compareTo(_strength(a));
        return better != 0 ? better : a.multipv.compareTo(b.multipv);
      });
    return [for (final line in lines.take(count)) rowOf(line)];
  }
  final main = report.main;
  if (decision == null) return [if (main != null) rowOf(main)];
  final candidates = report.coordination?.candidates ?? const <Candidate>[];
  final decided = report.coordination?.decisionLine;
  List<String> lineFor(String move) => decided?.move == move
      ? decided!.pv
      : main?.pv.first == move
      ? main!.pv
      : [move];
  int? mateFor(String move) => decided?.move == move
      ? decided!.mate
      : main?.pv.first == move
      ? main!.mate
      : null;
  SeatRow compared(String move, int? score) {
    if (score == null && main?.pv.first == move) return rowOf(main!);
    final clipped = score != null && score.abs() >= coordinatorClip;
    // A mate the engine's line knows says more than the limit.
    final mate = clipped ? mateFor(move) : null;
    return (
      move: move,
      cp: mate == null ? score : null,
      mate: mate,
      pv: lineFor(move),
      clipped: clipped && mate == null,
    );
  }

  final scored = candidates.where((c) => c.score != null).toList()
    ..sort((a, b) => b.score!.compareTo(a.score!));
  final rows = <SeatRow>[
    switch (decision.move) {
      null => (move: null, cp: null, mate: null, pv: const [], clipped: false),
      final move => switch (candidates
          .where((c) => c.move == move)
          .firstOrNull
          ?.score) {
        final score? => compared(move, score),
        null when decided != null && decided.move == move => (
          move: move,
          cp: decided.cp,
          mate: decided.mate,
          pv: decided.pv,
          clipped: false,
        ),
        null => compared(move, null),
      },
    },
  ];
  for (final candidate in [
    ...scored,
    ...candidates.where((c) => c.score == null),
  ]) {
    if (rows.length >= count) break;
    if (rows.any((row) => row.move == candidate.move)) continue;
    rows.add(compared(candidate.move, candidate.score));
  }
  return rows.take(count).toList();
}

/// How good [line] is for the side to move, for sorting: any mate for it
/// beats any score, the quicker the better; any mate against it is worse
/// than any score, the slower the better; no score is last.
double _strength(SeatLine line) => switch ((line.cp, line.mate)) {
  (_, final int mate) => mate > 0 ? 1e6 - mate : -1e6 - mate,
  (final int cp, _) => cp.toDouble(),
  _ => double.negativeInfinity,
};

/// lila's winning chances of a centipawn score, −1 to 1.
double winningChances(int cp) => 2 / (1 + math.exp(-0.00368208 * cp)) - 1;

double? _chances(int? cp, int? mate) => switch ((cp, mate)) {
  (_, final int mate) => mate > 0 ? 1 : -1,
  (final int cp, _) => winningChances(cp),
  _ => null,
};

/// How far each of [rows] falls behind the best for the side to move, 0 to
/// 1: half the difference in lila's winning chances, as lila measures how
/// much thinner to draw an engine move's arrow than its best one; a mate
/// counts as the whole chance. The first row is the best (0); a row with
/// no score is 1, beyond any arrow. When the first row has no score the
/// others are measured from the best scored one.
List<double> rowShifts(List<SeatRow> rows) {
  final chances = [for (final row in rows) _chances(row.cp, row.mate)];
  final best =
      chances.firstOrNull ??
      chances.nonNulls.fold<double?>(
        null,
        (best, c) => best == null || c > best ? c : best,
      );
  return [
    for (final (i, chance) in chances.indexed)
      i == 0
          ? 0
          : chance == null || best == null
          ? 1
          : ((best - chance) / 2).clamp(0.0, 1.0),
  ];
}

/// A score in pawns from A + B's side — White on board 1, Black on board 2
/// — or plies to mate, + when A + B mate; empty when there is none.
final class TableScore {
  const TableScore({this.cp, this.mate, this.clipped = false});

  /// A score read from the side to move on [board], whose seat is of
  /// [team]: the sign changes for C + D. [clipped] as [TableScore.clipped].
  factory TableScore.forSeat({
    int? cp,
    int? mate,
    required Team team,
    bool clipped = false,
  }) {
    final sign = team == Team.ab ? 1 : -1;
    return TableScore(
      cp: cp == null ? null : sign * cp,
      mate: mate == null ? null : sign * mate,
      clipped: clipped && cp != null,
    );
  }

  /// The two boards' scores together: the team's chances follow the plain
  /// sum of both boards' scores, with forced mates apart, so a mate on
  /// either board is the score (of two, the quicker); otherwise the
  /// centipawns add. A sum with a clipped score in it is itself only a
  /// bound, when all its clipped scores lean the same way; leaning both
  /// ways it is the plain sum. Empty when none of [scores] holds anything.
  factory TableScore.sum(Iterable<TableScore> scores) {
    final mates = [for (final score in scores) ?score.mate]
      ..sort((a, b) => a.abs().compareTo(b.abs()));
    if (mates.isNotEmpty) return TableScore(mate: mates.first);
    final cps = [for (final score in scores) ?score.cp];
    if (cps.isEmpty) return const TableScore();
    final leans = {
      for (final score in scores)
        if (score.clipped) score.cp!.sign,
    };
    final sum = cps.fold<int>(0, (sum, cp) => sum + cp);
    return TableScore(
      cp: sum,
      clipped: leans.length == 1 && leans.single == sum.sign,
    );
  }

  final int? cp;
  final int? mate;

  /// Whether [cp] is only a bound: the coordinator's scores stop at ±20
  /// pawns, so one there is at least that much.
  final bool clipped;

  bool get isEmpty => cp == null && mate == null;

  /// `+0.25`, `-1.40`, `#3`, `#-2`, a bound as whole pawns (`>+20`,
  /// `<-20`), or `—` when there is nothing.
  String get text => switch ((cp, mate)) {
    (_, final int mate) => mate >= 0 ? '#$mate' : '#-${-mate}',
    (final int cp, _) when clipped =>
      cp > 0 ? '>+${cp ~/ 100}' : '<-${-cp ~/ 100}',
    (final int cp, _) => _pawns(cp),
    _ => '—',
  };

  @override
  bool operator ==(Object other) =>
      other is TableScore &&
      other.cp == cp &&
      other.mate == mate &&
      other.clipped == clipped;

  @override
  int get hashCode => Object.hash(cp, mate, clipped);

  @override
  String toString() => text;
}

String _pawns(int cp) {
  if (cp == 0) return '0.00';
  final text = (cp.abs() / 100).toStringAsFixed(2);
  return cp > 0 ? '+$text' : '-$text';
}

/// What each seat's clock reads, for the engine's sitting rules, which
/// need all four.
final class TableClocks {
  const TableClocks({
    required this.a,
    required this.b,
    required this.c,
    required this.d,
  });

  final Duration a;
  final Duration b;
  final Duration c;
  final Duration d;

  /// The engine's `Clocks` option: milliseconds for White and Black on
  /// board A, then on board B — seats A, C, D and B.
  String get option =>
      [a, c, d, b].map((clock) => clock.inMilliseconds).join(',');

  /// Whether [team] is ahead on time as the engine and the arena count it:
  /// its player on board 1 against the same colour on board 2, A against
  /// D for A + B, C against B for C + D.
  bool ahead(Team team) => team == Team.ab ? a > d : c > b;

  @override
  bool operator ==(Object other) =>
      other is TableClocks &&
      other.a == a &&
      other.b == b &&
      other.c == c &&
      other.d == d;

  @override
  int get hashCode => Object.hash(a, b, c, d);

  @override
  String toString() => option;
}

/// The engine's `Seat` and `Team` options for searching [board] of
/// [position] for its side to move: `Ablack`, and the team by its colour
/// on board 1 (`white` is White on board 1 and Black on board 2).
({String seat, String team}) seatOptions(
  TablePosition position,
  BoardNumber board,
) {
  final mover = position.mover(board);
  final turn = position.turn(board).name;
  return (
    seat: '${board == BoardNumber.one ? 'A' : 'B'}$turn',
    team: mover.team == Team.ab ? 'white' : 'black',
  );
}
