import '../../chess/generation/search_config.dart';
import '../../chess/generation/search_node.dart';
import '../../chess/generation/tree_wire_v4.dart';
import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/generation_trees.dart';
import '../../storage/operation_id.dart';
import '../../storage/pending_writes.dart';
import 'search_states.dart';

/// Keeps the trees searches build beside their chapters. A write that fails
/// retains its destination and frozen content until a retry succeeds or it
/// is given up, and no search starts meanwhile.
final class SearchTreeSaver {
  SearchTreeSaver({
    required this._pending,
    required this._keep,
    required this._changed,
  });

  final PendingWrites _pending;
  final TreeKeeper? _keep;

  /// Told when [problem] or [canRetry] may have changed.
  final void Function() _changed;
  final _resource = Object();

  /// Why the last tree is not saved; null when it is.
  String? problem;
  bool get canRetry => _pending.unfinished(_resource).isNotEmpty;

  Future<void> retry() async {
    try {
      await _pending.retry(_resource);
    } on Object catch (error) {
      log.w('retry search tree', error);
    }
    problem = !canRetry ? null : 'The search tree still needs saving.';
    _changed();
  }

  void discard() {
    for (final entry in _pending.unfinished(_resource)) {
      entry.discard();
    }
    if (!canRetry) problem = null;
    _changed();
  }

  Future<void> save(
    ChapterRef source,
    SearchNode tree,
    SearchConfig config,
    bool complete,
    SearchRequest request,
  ) async {
    final runId = newOperationId();
    final bytes = await encodeSearchTree(
      tree,
      config,
      complete: complete,
      evalDepth: request.evalDepth,
      opponentRating: request.treeRating,
      evaluationSource: request.treeSource,
      replySource: request.replyKey,
    );
    final entry = _pending.accept<void>(
      resource: _resource,
      label: 'Search tree',
      work: () => _keep!(source, bytes, runId: runId),
      problem: (_) => null,
    );
    try {
      await entry.run();
      if (!canRetry) problem = null;
    } on Object catch (error) {
      problem = 'The search tree could not be saved. Retry saving it.';
      log.w('save search tree', error);
    }
    _changed();
  }
}
