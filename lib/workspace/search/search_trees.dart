import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart' show listEquals;

import '../../chess/generation/mainline_book.dart' show withLinesReopened;
import '../../chess/generation/search_node.dart';
import '../../chess/generation/search_seed.dart';
import '../../storage/generation_trees.dart';
import '../document/document_session.dart';
import 'search_states.dart';

/// The trees the searches of this window found, and where the board is in
/// them: the last run's, the same run's for the other side, and the runs
/// before, so going back shows their values and goes on from them.
///
/// A search that starts here goes on from a tree of the same settings that
/// holds the board's position ([seedAtBoard]), else from the newest one
/// saved beside the chapter ([seedFor]).
final class SearchTrees {
  SearchTrees({required this._session, required this._load});

  final DocumentSession _session;
  final TreeLoader? _load;

  /// The last run's tree, as far as it has got.
  SearchFound? found;

  /// The same run searched for the other side, as far as it has got: what
  /// each move is worth when that side is the prepared one. Only a search
  /// asked for both sides builds one.
  SearchFound? mirror;

  final _history = <SearchFound>[];

  /// Retain previous roots so going back can display and resume their values.
  /// A board two move orders reach is two of them: a tree is read by the
  /// moves that led to it.
  void remember() {
    for (final found in [?found, ?mirror]) {
      _history.removeWhere(
        (old) =>
            old.tree.fen == found.tree.fen &&
            old.target.rootFen == found.target.rootFen &&
            listEquals(old.target.sans, found.target.sans) &&
            old.side == found.side &&
            old.request.compatibleWith(found.request),
      );
      _history.add(found);
      if (_history.length > 32) _history.removeAt(0);
    }
  }

  /// The board's position in the newest tree searched for [side], the
  /// bottom of the board unless another is asked for.
  SearchNode? nodeAtBoard({SearchRequest? request, Side? side}) =>
      _foundAtBoard(request: request, side: side)?.node;

  /// Whether going on from the board with [request] would add nothing to the
  /// tree that holds it: a search is that deep there, and a mainline book was
  /// finished from this very board, following as many replies as far. A book
  /// branches from where it was started, so from a position inside it there
  /// is always more to follow.
  bool doneAtBoard(SearchRequest request) {
    final at = _foundAtBoard(request: request);
    if (at == null) return false;
    if (request.method == SearchMethod.mainline) {
      final (:node, :found) = at;
      return found.complete &&
          identical(node, found.tree) &&
          found.request.branchPlies >= request.branchPlies &&
          found.request.replyFloor <= request.replyFloor;
    }
    final depth = request.depthPlies;
    return depth != null &&
        searchedTo(at.node, depth, replyFloor: request.replyFloor);
  }

  /// [nodeAtBoard] as a search goes on from it, playing [pins]: a choice
  /// its run made by a chapter move since dropped is made again, and a
  /// mainline book entered part way runs its lines to full length from there
  /// ([withLinesReopened]).
  SearchNode? seedAtBoard(
    SearchRequest request,
    Side side,
    Map<String, Set<String>> pins,
  ) {
    final at = _foundAtBoard(request: request, side: side);
    if (at == null) return null;
    final (:node, :found) = at;
    final into =
        _session.tree!.lineTo(_session.cursor.value).length -
        found.target.sans.length;
    return forgetDroppedPins(
      request.method == SearchMethod.mainline
          ? withLinesReopened(node, plies: into)
          : node,
      found.target.pins,
      pins,
    );
  }

  ({SearchNode node, SearchFound found})? _foundAtBoard({
    SearchRequest? request,
    Side? side,
  }) {
    final tree = _session.tree;
    if (tree == null) return null;
    side ??= _session.orientation;
    final sans = [
      for (final move in tree.lineTo(_session.cursor.value)) move.san,
    ];
    final searches = [?found, ?mirror, ..._history.reversed];
    // Prefer an exact root, keeping newest-first order within each group.
    // List.sort is not stable, so sorting only by root can show an older run.
    ({SearchNode node, SearchFound found})? subtree;
    for (final found in searches) {
      if (found.side != side ||
          (request != null && !found.request.compatibleWith(request))) {
        continue;
      }
      final node = found.at(tree.rootFen, sans);
      if (node == null) continue;
      if (found.tree.fen == _session.cursor.fen) {
        return (node: node, found: found);
      }
      subtree ??= (node: node, found: found);
    }
    return subtree;
  }

  /// The tree a search of [target], the board's line, for [side] goes on
  /// from: one this window holds, else the newest saved beside the chapter;
  /// or why there is none.
  Future<SearchSeed> seedFor(
    SearchRequest request,
    Side side,
    SearchTarget? target,
  ) async {
    final pins = target == null
        ? const <String, Set<String>>{}
        : side == target.side
        ? target.pins
        : target.mirror.pins;
    if (seedAtBoard(request, side, pins) case final node?) {
      return SeedFound(node);
    }
    final source = _session.source;
    final load = _load;
    return source == null || load == null
        ? const NoSeed('No saved search is available for this board.')
        : savedSeed(
            load(source, _session.cursor.fen),
            request,
            side,
            pins: pins,
          );
  }
}
