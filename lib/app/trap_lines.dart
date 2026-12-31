import 'dart:async';

import '../chess/generation/draft_chapter.dart' show linesAdded;
import '../chess/pgn/tree_edit.dart' show pathOfSans;
import '../storage/finds_store.dart';
import '../storage/operation_id.dart';
import '../workspace/document/document_session.dart';
import 'workspace_requests.dart';

/// `Add` and `Add all` in the Traps list: the lines of [finds] go into the
/// open chapter as one edit, which one undo takes back, and the board goes to
/// the first of them there. From a line looked at for a chapter, that chapter
/// comes up first.
///
/// A line the chapter cannot hold, for the other side or from another start,
/// is left out, and the status bar says how many went in.
Future<void> addFinds(
  List<KeptFind> finds, {
  required WorkspaceRequests requests,
  required DocumentSession session,
}) async {
  if (finds.isEmpty) return;
  if (session.lookedAt?.from case final from?) {
    final documents = requests.documents;
    if (documents.tabs.isOpen(from)) {
      await documents.select(from);
    } else if (await requests.open(from) is! RequestDone) {
      return;
    }
    if (session.source != from) return;
  }
  final source = session.source;
  final chapter = session.chapter;
  if (source == null || chapter == null || chapter.game != null) {
    return requests.status.say('Open a repertoire chapter to add lines to it.');
  }
  final lines = [
    for (final kept in finds)
      if (kept.side == chapter.side &&
          kept.rootFen.position == chapter.tree.rootFen.position)
        kept.find,
  ];
  if (lines.isEmpty) {
    return requests.status.say(
      '${source.name} starts elsewhere or is for the other side.',
    );
  }
  final seed = newOperationId();
  var added = 0;
  // Written at once, unless moves wait to be saved: then it waits with them.
  final refused = session.apply(writes: !session.hasHeldEdits, (chapter) {
    final result = linesAdded(chapter, [
      for (final find in lines) find.sans,
    ], seed: seed);
    added = result.added;
    return result.edit;
  });
  if (refused != null) {
    return requests.status.say('Could not add to ${source.name}: $refused.');
  }
  if (session.source != source) return;
  if (session.tree case final tree?) {
    final first = lines.first;
    final at = pathOfSans(tree, first.sans.take(first.ply).toList());
    if (at != null) session.cursor.goTo(at);
  }
  requests.status.say(switch (added) {
    0 => '${source.name} already has ${lines.length == 1 ? 'it' : 'them'}',
    1 => '1 line added to ${source.name}',
    _ => '$added lines added to ${source.name}',
  }, problem: false);
}
