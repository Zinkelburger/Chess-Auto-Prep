import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/generation/draft_lines.dart' show expectedIn;
import '../../chess/opponent_model.dart';
import '../../chess/pgn/game_tree.dart' show GameTree, NodePath;
import '../../chess/pgn/move_label.dart';
import '../../chess/pgn/tree_edit.dart';
import '../../chess/uci_move.dart';
import '../../diagnostics/log.dart';
import '../../engines/move_policy.dart';
import '../../storage/chapter_files.dart' show ChapterRef;
import '../../storage/settings_store.dart';
import '../document/document_session.dart';
import '../latest.dart';
import 'book_moves.dart' show chapterNameIn;
import 'gap_hunt.dart';
import 'gap_walk.dart' show GapWalk, MissingReply, indexOfReply;

/// What a reply row says when the position after it is answered by another
/// line of the open chapter rather than by another chapter.
const hereLabel = 'this chapter';

/// `31%`, or `<1%` for a share the chapter plays but the model barely does.
String percentOf(double share) {
  final percent = (share * 100).round();
  return percent < 1 && share > 0 ? '<1%' : '$percent%';
}

/// One move the model expects at the position on the board.
final class ReplyRow {
  const ReplyRow({
    required this.uci,
    required this.san,
    required this.label,
    required this.share,
    required this.after,
    required this.inRepertoire,
    required this.gap,
    this.elsewhere,
    this.by,
    this.covered,
    this.expected,
  });

  /// Standard UCI, as the model names it.
  final String uci;

  final String san;

  /// `5.` or `5...`, what a line's first move is numbered with.
  final String label;

  /// How often a player of the chosen rating plays it here.
  final double share;

  /// The position it leaves behind, for the small board under the pointer.
  final Fen after;

  /// The open file plays it here; the analysis board is no file.
  final bool inRepertoire;

  /// The opponent plays it often enough to need an answer, and no chapter of
  /// the book in use has one: the row the user is here to fill.
  final bool gap;

  /// The chapter of the book that answers the position after it, when this
  /// chapter does not play it: the answer is on another page.
  final String? elsewhere;

  /// Our move that comes to a line of [elsewhere] by another order of moves,
  /// when no line answers the reply itself.
  final String? by;

  /// How much of what the opponent plays after this reply of theirs the book
  /// answers, as the last walk found it; null where it cannot say
  /// ([GapWalk.coveredAt]).
  final double? covered;

  /// What a search said to expect of this move of ours, in centipawns from
  /// White's side, or null when no run reached it. Read from the document,
  /// never computed here.
  final int? expected;
}

/// What the Replies table shows for the position on the board.
sealed class RepliesState {
  const RepliesState();
}

/// Nothing is open.
final class RepliesEmpty extends RepliesState {
  const RepliesEmpty();
}

/// The model has been asked and has not answered yet.
final class RepliesPending extends RepliesState {
  const RepliesPending();
}

final class RepliesShown extends RepliesState {
  const RepliesShown(this.rows, {required this.ourMove});

  /// Most likely first, the moves worth a row.
  final List<ReplyRow> rows;

  /// It is the repertoire's own side to move, so the rows are candidates
  /// for us rather than replies to prepare for.
  final bool ourMove;
}

final class RepliesFailed extends RepliesState {
  const RepliesFailed(this.reason);

  /// Plain English, from the model.
  final String reason;
}

/// The position, the numbers and the document a Replies table is for. The
/// path is part of it: two lines may reach one position, and the ticks and
/// gaps are the line's the board is on.
typedef _TableKey = ({
  Fen fen,
  NodePath path,
  OpponentModel model,
  int elo,
  int onceIn,
  GapWalk? walk,
  GameTree? tree,
  Side side,
});

/// The Replies table: what the opponent model expects at the position on
/// the board, each move marked with whether the chapter plays it, whether
/// another chapter of the book answers it and whether it is a gap.
///
/// Asks the [ReplyModel] again when the board is on another position, the
/// rating or the floor changed, or the [GapHunt] finished a walk whose
/// gaps it marks; notifies only then. Never holds a copy of the
/// tree or the cursor.
final class Replies extends ChangeNotifier {
  Replies({
    required this._session,
    required this._model,
    required this._settings,
    required this._gaps,
  }) {
    _session.anyChange.addListener(_follow);
    _settings.addListener(_follow);
    _gaps.addListener(_follow);
    _follow();
  }

  /// A reply rarer than this at the position on the board gets no row,
  /// unless the chapter plays it: the table is for what happens, not for
  /// every legal move.
  static const shownFrom = 0.01;

  final DocumentSession _session;
  final ReplyModel _model;
  final SettingsStore _settings;
  final GapHunt _gaps;

  RepliesState _table = const RepliesEmpty();

  /// What the table on screen was worked out for. The tree is part of it:
  /// the ticks and stored values come from the document, so another game at
  /// the same position (a viewer file's next game, a study's next chapter)
  /// or an edit marks the rows again from the shares already asked.
  _TableKey? _tableFor;

  /// One ticket per ask: an answer for a table no longer wanted is dropped.
  final _asks = Latest();

  RepliesState get table => _table;

  /// The rating the shares are predicted for.
  int get elo => _settings.value.opponentElo;

  /// A reply rarer than one game in this many is left out of the gaps.
  int get onceIn => _settings.value.coverOnceIn;

  /// Who predicts them, as the status line names it: `Maia 2200`.
  String get opponent => _settings.value.opponentModel.at(elo);

  void _follow() {
    if (_session.chapter == null) {
      if (_table is RepliesEmpty) return;
      _table = const RepliesEmpty();
      _tableFor = null;
      _asks.cancel();
      notifyListeners();
      return;
    }
    final s = _settings.value;
    final wanted = (
      fen: _session.cursor.fen,
      path: _session.cursor.value,
      model: s.opponentModel,
      elo: s.opponentElo,
      onceIn: s.coverOnceIn,
      walk: _gaps.currentWalk,
      tree: _session.tree,
      side: _gaps.side,
    );
    if (wanted == _tableFor) return;
    unawaited(_retable(wanted));
  }

  /// Tells the pane before it waits, so a table for another position never
  /// stays on screen while the model is asked.
  Future<void> _retable(_TableKey wanted) async {
    final ticket = _asks.begin();
    _tableFor = wanted;
    _table = const RepliesPending();
    notifyListeners();
    final answer = await _model.answerAt(wanted.fen);
    if (ticket.overtaken) return;
    _table = switch (answer) {
      ModelShares(:final shares) => _rowsOf(wanted.fen, shares),
      ModelFailed(:final reason) => RepliesFailed(reason),
    };
    notifyListeners();
  }

  RepliesShown _rowsOf(Fen fen, Map<String, double> shares) {
    final tree = _session.tree!;
    final cursor = _session.cursor.value;
    final siblings = tree.nodeAt(cursor)?.children ?? tree.children;
    final ourMove = fen.whiteToMove == (_gaps.side == Side.white);
    final walk = ourMove ? null : _gaps.currentWalk;
    final rows = <ReplyRow>[];
    for (final MapEntry(key: uci, value: share) in shares.entries) {
      final at = indexOfReply(fen, siblings, uci);
      final played = at >= 0;
      final move = parseUci(uci);
      final node = move == null ? null : moveNode(fen, move);
      if (node == null) continue;
      final after = node.fen.position;
      final open = !played && walk?.gapAt(after) is MissingReply;
      if (share < shownFrom && !played && !open) continue;
      final answer = played || walk == null ? null : _answerTo(walk, after);
      rows.add(
        ReplyRow(
          uci: uci,
          san: node.san,
          label: moveNumberLabel(node, startsLine: true),
          share: share,
          after: node.fen,
          inRepertoire: played && !_session.isScratch,
          gap: open,
          elsewhere: answer?.chapter,
          by: answer?.by,
          covered: walk?.coveredAt(after),
          expected: ourMove && played
              ? expectedIn(
                  siblings[at].comment,
                )?.forUs(Side.white, _gaps.side).cp
              : null,
        ),
      );
    }
    return RepliesShown(List.unmodifiable(rows), ourMove: ourMove);
  }

  /// The chapter that answers [position], the open one first, or the one a
  /// move of ours comes to from there, and that move.
  ({String chapter, String? by})? _answerTo(GapWalk walk, String position) {
    final book = walk.book;
    if (book.answersInOpen(position)) return (chapter: hereLabel, by: null);
    String named(ChapterRef ref) =>
        chapterNameIn(_session.source?.repertoire, ref);
    if (book.answeredBy(position) case final chapter?) {
      return (chapter: named(chapter), by: null);
    }
    final into = walk.intoBook(position);
    if (into == null) return null;
    final after = into.fen.position;
    if (book.opens(after)) return (chapter: hereLabel, by: into.san);
    final place = book.placeOf(after);
    return place == null ? null : (chapter: named(place.ref), by: into.san);
  }

  @override
  void dispose() {
    _asks.close();
    _session.anyChange.removeListener(_follow);
    _settings.removeListener(_follow);
    _gaps.removeListener(_follow);
    super.dispose();
  }
}

/// The answers of the opponent model the settings choose, at the rating
/// they name, each position asked once: the Replies table and the gap walk
/// ask about the same positions, and a chapter walked once is cheap to walk
/// again after an edit.
///
/// The move counters are not part of the position Maia sees, so they are
/// not part of the key; DSC reads the half-move clock, and the first answer
/// for a position stands for the others. Answers stay for the session, each
/// model's and each rating's apart; a failure is not kept, so the next ask
/// tries again.
final class ReplyModel {
  ReplyModel({required this._models, required this._settings});

  final OpponentModels _models;
  final SettingsStore _settings;
  final _cache = <String, Map<String, double>>{};

  /// The model and rating the settings choose now, for a job to ask from
  /// start to end whatever the user chooses meanwhile.
  ChosenReplies get chosen => ChosenReplies._(
    this,
    _settings.value.opponentModel,
    _settings.value.opponentElo,
  );

  /// The chosen model's answer for [fen] at the chosen rating.
  Future<ModelAnswer> answerAt(Fen fen) => chosen.answerAt(fen);

  Future<ModelAnswer> _ask(OpponentModel model, int elo, Fen fen) async {
    final key = '${model.name}|${fen.position}|$elo';
    final cached = _cache[key];
    if (cached != null) return ModelShares(cached);
    final answer = await _models.of(model).policy(fen, elo);
    if (answer case ModelShares(:final shares)) _cache[key] = shares;
    if (answer case ModelFailed(:final reason)) {
      log.w('predict replies at ${fen.value}', reason);
    }
    return answer;
  }

  /// The shares at [fen], or null when the model could not say.
  Future<Map<String, double>?> sharesAt(Fen fen) => chosen.sharesAt(fen);
}

/// One model at one rating, asked through the [ReplyModel]'s kept answers.
final class ChosenReplies {
  const ChosenReplies._(this._replies, this.model, this._elo);

  final ReplyModel _replies;
  final OpponentModel model;
  final int _elo;

  Future<ModelAnswer> answerAt(Fen fen) => _replies._ask(model, _elo, fen);

  /// The shares at [fen], or null when the model could not say.
  Future<Map<String, double>?> sharesAt(Fen fen) async =>
      switch (await answerAt(fen)) {
        ModelShares(:final shares) => shares,
        ModelFailed() => null,
      };
}
