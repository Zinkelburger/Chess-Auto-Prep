import 'dart:async';

import 'package:dartchess/dartchess.dart' show Position;

import '../../chess/explorer_choice.dart';
import '../../chess/fen.dart';
import '../../chess/generation/mainline_book.dart' show PracticeMove;
import '../../chess/generation/played_policy.dart';
import '../../chess/generation/sources.dart';
import '../../engines/move_policy.dart';
import '../../net/lichess_explorer.dart';
import '../../storage/master_book.dart';
import '../../storage/master_games_import.dart' show bookPlies;
import 'search_states.dart';

// The opponents a search from the board plays against: the opponent model
// for the practical search, the masters' games for the mainline book. And
// what the engine told it that the tree does not keep.

/// An opponent model as the search's opponent, at one rating.
///
/// The model answers with shares over the legal moves, most likely first,
/// which is already a policy; a position it cannot read is a position the
/// search stops at, as the algorithm requires.
final class ModelOpponent implements OpponentPolicy {
  const ModelOpponent(this.model, {required this.elo});

  final MovePolicy model;
  final int elo;

  @override
  Future<PolicyResult> policyFor(Position position) async =>
      switch (await model.policy(Fen(position.fen), elo)) {
        ModelShares(:final shares) => PolicyFound(Policy(shares)),
        ModelFailed(:final reason) => PolicyUnavailable(reason),
      };
}

/// What a database of games said when asked about one position.
sealed class PlayedLookup {
  const PlayedLookup();
}

/// The replies played there, which may be none; [whenNone] says why there
/// are none, when that is not that nobody was there.
final class PlayedFound extends PlayedLookup {
  const PlayedFound(this.moves, {this.whenNone});

  final List<PracticeMove> moves;
  final String? whenNone;
}

/// The database could not be asked; [reason] is a sentence for the screen.
final class PlayedUnavailable extends PlayedLookup {
  const PlayedUnavailable(this.reason);

  final String reason;
}

typedef PlayedAt = Future<PlayedLookup> Function(Fen fen);

/// A database of games as the search's opponent: at each position the
/// replies played there, weighted by their games.
///
/// One position has one source, and its answer says which ([RepliesFrom]).
/// Where the database has fewer than [fallbackUnder] games and there is a
/// [fallback], the fallback answers that position whole; the two are never
/// blended, and the search turns whichever answered into shares of one.
/// With no fallback the database answers wherever it has a game and the
/// search stops where it has none.
/// A database that cannot be asked stops the search: a lost connection is
/// not a reason to change the opponent.
///
/// A position is asked about once, since a run meets many positions twice.
final class DatabaseOpponent implements OpponentPolicy {
  DatabaseOpponent({
    required this.name,
    required this._played,
    this.fallback,
    this.fallbackUnder = 1,
  });

  /// What the database is called, for the sentence said when it is empty.
  final String name;
  final PlayedAt _played;
  final OpponentPolicy? fallback;
  final int fallbackUnder;
  final _asked = <String, Future<PolicyResult>>{};

  @override
  Future<PolicyResult> policyFor(Position position) =>
      _asked[Fen(position.fen).position] ??= _ask(position);

  Future<PolicyResult> _ask(Position position) async {
    final lookup = await _played(Fen(position.fen));
    if (lookup is! PlayedFound) {
      return PolicyUnavailable((lookup as PlayedUnavailable).reason);
    }
    final (:policy, :games) = playedPolicy(position, lookup.moves);
    final fallback = this.fallback;
    if (fallback != null && games < fallbackUnder) {
      return switch (await fallback.policyFor(position)) {
        PolicyFound(:final policy) => PolicyFound(
          policy,
          from: RepliesFrom.maia,
        ),
        final PolicyUnavailable unavailable => unavailable,
      };
    }
    if (games == 0) {
      return PolicyUnavailable(
        lookup.whenNone ?? '$name has no games at this position',
      );
    }
    return PolicyFound(policy, from: RepliesFrom.games);
  }
}

/// Lichess's explorer, narrowed as [choice] says, asked for the replies.
PlayedAt lichessPlayed(LichessExplorer explorer, ExplorerChoice choice) =>
    (fen) async => switch (await explorer.fetch(ExplorerQuery(fen, choice))) {
      ExplorerFetched(:final answer) => PlayedFound([
        for (final move in answer.moves) (uci: move.uci, games: move.games),
      ]),
      ExplorerNotFetched(:final sentence) => PlayedUnavailable(sentence),
    };

/// The master games on this machine, asked for the replies.
PlayedAt twicPlayed(MasterBook book) =>
    (fen) async => switch (await book.lookup(fen, classicalOnly: false)) {
      BookFound(:final answer) => PlayedFound(
        [for (final move in answer.moves) (uci: move.uci, games: move.games)],
        whenNone: fen.ply < bookPlies
            ? null
            : 'The TWIC table stops at move ${bookPlies ~/ 2}',
      ),
      BookAbsent() => const PlayedUnavailable(
        'There are no TWIC games on this computer. Get them in Databases.',
      ),
      BookUnreadable() || BookClassicalIncomplete() => const PlayedUnavailable(
        'The TWIC games on this computer could not be read.',
      ),
    };

/// The opponent [request] asks for: its model, or a database with the
/// model behind it where the request says so.
OpponentPolicy opponentFor(
  SearchRequest request, {
  required OpponentModels models,
  required LichessExplorer explorer,
  required MasterBook book,
}) {
  final model = ModelOpponent(models.of(request.model), elo: request.elo);
  final played = switch (request.replies) {
    ReplySource.maia => null,
    ReplySource.masters => lichessPlayed(explorer, const ExplorerChoice()),
    ReplySource.lichess => lichessPlayed(explorer, request.lichess),
    ReplySource.twic => twicPlayed(book),
  };
  if (played == null) return model;
  final under = request.fallbackUnder;
  return DatabaseOpponent(
    name: request.replies.label,
    played: played,
    fallback: under == null ? null : model,
    fallbackUnder: under ?? 1,
  );
}

/// The replies masters played, in the games on this machine, as the
/// mainline book follows them.
final class MastersPlayed {
  const MastersPlayed(this._book);

  final MasterBook _book;

  /// The replies masters played at [fen], most played first, over the
  /// board or not; none where the games cannot be read.
  Future<List<PracticeMove>> at(Fen fen) async => switch (await _book.lookup(
    fen,
    classicalOnly: false,
  )) {
    BookFound(:final answer) => [
      for (final move in answer.moves) (uci: move.uci, games: move.games),
    ],
    BookAbsent() || BookUnreadable() || BookClassicalIncomplete() => const [],
  };
}

/// The engine's shortlist at each position, asked once a run: a position
/// reached by two move orders gets the same moves of ours both times, where
/// two engine searches of it can rank near-equal moves differently.
///
/// Keyed by the four-field position and the count; a ranking that failed is
/// asked again.
final class CandidateAnswers implements CandidateSource {
  CandidateAnswers(this.source);

  final CandidateSource source;
  final _asked = <(String, int), Future<List<String>?>>{};

  @override
  Future<List<String>?> candidates(Position position, int count) {
    final key = (Fen(position.fen).position, count);
    if (_asked[key] case final asked?) return asked;
    // Stored before it can fail, so a source that throws at once is
    // forgotten too.
    final asking = Future.sync(() => source.candidates(position, count));
    _asked[key] = asking;
    unawaited(
      asking.then<void>((ranked) {
        if (ranked == null) _forget(key, asking);
      }, onError: (Object _) => _forget(key, asking)),
    );
    return asking;
  }

  /// Drops [asking], unless a later ask has already taken its place.
  void _forget((String, int) key, Future<List<String>?> asking) {
    if (identical(_asked[key], asking)) unawaited(_asked.remove(key));
  }
}

/// What the engine said during one owner's searches that the tree does not
/// keep: the depth each score was reached at, and the engine's best line.
/// Only answers the evaluator actually supplied are recorded — a cached
/// score has no line — and both are session-local: a saved tree records
/// neither.
///
/// Keyed by the four-field position, since neither depends on the clocks.
///
/// A position is asked about once: a run searches the board for both sides
/// at the same time, the two meet many of the same positions, and both
/// must hold the one score for each.
final class EngineAnswers implements PositionEvaluator {
  EngineAnswers(this.evaluator, {required this.depths, required this.lines});

  final PositionEvaluator evaluator;
  final Map<String, int> depths;
  final Map<String, List<String>> lines;
  final _asked = <String, Future<EvaluationResult>>{};

  @override
  Future<EvaluationResult> evaluate(Position position) =>
      _asked[position.fen] ??= _ask(position);

  Future<EvaluationResult> _ask(Position position) async {
    final result = await evaluationOf(evaluator, position);
    if (result case Evaluated(:final depth, :final pv)) {
      final key = Fen(position.fen).position;
      if (depth != null) depths[key] = depth;
      if (pv.isNotEmpty) lines[key] = pv;
    }
    return result;
  }
}
