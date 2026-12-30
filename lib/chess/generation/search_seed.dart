import 'dart:convert';
import 'dart:isolate';

import 'package:dartchess/dartchess.dart' show Side;

import 'search_node.dart';
import 'tree_wire_v4.dart';
import 'tree_wire_v4_reader.dart';

/// The tree a search goes on from, or why there is none.
sealed class SearchSeed {
  const SearchSeed();
}

final class SeedFound extends SearchSeed {
  const SeedFound(this.tree);

  final SearchNode tree;
}

/// Nothing to go on from. [reason] is a sentence for the screen.
final class NoSeed extends SearchSeed {
  const NoSeed(this.reason);

  final String reason;
}

/// The saved tree [text] as the seed of a search that goes on from it, read
/// on another isolate; or why it cannot be one — a sentence for the screen.
///
/// A seed must have been built with the same [evaluationSource],
/// [replySource], [opponentRating] and [evalDepth], for [side], with no
/// loss window: a tree built otherwise holds values this search would not have
/// given, and mixing the two would change what the tree means. A finished
/// exhaustive tree (an MCP chapter search) seeds a run; a shortlisted one
/// must have shortlisted as this one does, [candidateMoves] of ours and
/// replies down to [replyFloor]. A tree saved before the opponent's replies
/// were cut to [replyMass] and [maxReplies] comes back cut ([cutReplies]);
/// one cut differently is refused.
///
/// [pins] are the chapter's moves the new search plays: a choice the saved
/// tree made by a chapter move it no longer has comes back unexpanded
/// ([forgetDroppedPins]), to be made again.
Future<SearchSeed> readSearchSeed(
  String text, {
  required int opponentRating,
  required Side side,
  required String evaluationSource,
  required int? evalDepth,
  String? replySource = maiaReplySource,
  int candidateMoves = 4,
  double replyFloor = 0.01,
  double? replyMass,
  int? maxReplies,
  Map<String, Set<String>> pins = const {},
}) => Isolate.run(() {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException catch (error) {
    return NoSeed('the file is not JSON: ${error.message}');
  }
  if (json is Map<String, Object?>) {
    if ((json['v2_evaluation_source'] ?? 'stockfish') != evaluationSource) {
      return const NoSeed(
        'Choose the evaluation source used by this saved search.',
      );
    }
    if (replySource != null &&
        (json['v2_reply_source'] ?? maiaReplySource) != replySource) {
      return const NoSeed('Choose the reply source used by this saved search.');
    }
    final config = json['config'];
    if (config is! Map ||
        config['maia_elo'] != opponentRating ||
        (evalDepth != null && config['eval_depth'] != evalDepth)) {
      return const NoSeed(
        'Use the original opponent rating and evaluation settings to resume.',
      );
    }
  }
  final saved = json is Map<String, Object?>
      ? _savedPins(json['v2_pins'])
      : const <String, Set<String>>{};
  return switch (readTreeV4(json)) {
    TreeDecoded(:final root, :final config)
        when config.side == side &&
            config.lossLimitCp == null &&
            ((config.replyFloor == 0 && config.maxOurMoves == null) ||
                (config.rootMoves != null &&
                    config.replyFloor == replyFloor &&
                    config.maxOurMoves == candidateMoves)) &&
            ((config.replyMass == replyMass &&
                    config.maxReplies == maxReplies) ||
                (config.replyMass == null && config.maxReplies == null)) =>
      SeedFound(
        forgetDroppedPins(
          config.replyMass == replyMass && config.maxReplies == maxReplies
              ? root
              : cutReplies(root, mass: replyMass, most: maxReplies),
          saved,
          pins,
        ),
      ),
    TreeDecoded() => const NoSeed(
      'The saved search uses different search settings or side.',
    ),
    TreeUnsupported(:final reason) => NoSeed(reason),
    TreeMalformed(:final detail) => NoSeed(detail),
  };
});

/// The chapter's moves a saved tree played (`v2_pins`); none when it does
/// not say or says it in a shape this reader does not know.
Map<String, Set<String>> _savedPins(Object? value) => {
  if (value is Map)
    for (final MapEntry(:key, :value) in value.entries)
      if (key is String && value is List) key: {...value.whereType<String>()},
};
