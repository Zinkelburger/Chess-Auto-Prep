import 'dart:async';

import '../features/library/library.dart';
import '../features/library/library_messages.dart' show linesNotMoved;
import '../features/library/library_state.dart';
import '../storage/chapter_files.dart';
import '../workspace/document/document_session.dart';
import '../workspace/document/generated_draft.dart';
import '../workspace/search/fill_gaps.dart';
import '../workspace/search/search_results.dart' show DraftOffer;
import 'workspace_requests.dart';

/// What the Expectimax foot offers while a draft chapter is on the board:
/// the chapter its lines are proposed for, and the way to move them all
/// there in one step. Null on any other board, on a draft with no lines,
/// and where the chapter the draft was made for has gone or been renamed
/// (its lines still move one by one from the outline).
DraftOffer? draftOffer({
  required DocumentSession session,
  required Library library,
  required WorkspaceRequests requests,
  required FillGaps fill,
}) {
  final open = session.source;
  final chapter = session.chapter;
  if (open == null ||
      chapter == null ||
      chapter.lines.isEmpty ||
      session.readOnly != null) {
    return null;
  }
  for (final folder in library.repertoires) {
    // The listing's own entry: it is the one that knows the heading.
    final draft = folder.chapters
        .where((ref) => ref.path == open.path && ref.section == open.section)
        .firstOrNull;
    if (draft == null) continue;
    if (!draft.heading.draft) return null;
    final into = chapterDraftedFor(draft, folder.chapters);
    if (into == null) return null;
    return (
      chapter: into.name,
      lines: chapter.lines.length,
      add: () => unawaited(
        _addAll(
          draft: draft,
          into: into,
          session: session,
          library: library,
          requests: requests,
          fill: fill,
        ),
      ),
    );
  }
  return null;
}

/// Moves every line of the draft on the board into [into], opens that
/// chapter where the draft was being read, closes the draft's tab and puts the emptied draft with the
/// deleted chapters. What could not be done is said in the bar and
/// everything stays where it was.
Future<void> _addAll({
  required ChapterRef draft,
  required ChapterRef into,
  required DocumentSession session,
  required Library library,
  required WorkspaceRequests requests,
  required FillGaps fill,
}) async {
  final chapter = session.chapter;
  final open = session.source;
  if (library.busy ||
      chapter == null ||
      open == null ||
      open.path != draft.path ||
      open.section != draft.section) {
    return;
  }
  final count = chapter.lines.length;
  final at = [
    for (final move in session.tree!.lineTo(session.cursor.value)) move.san,
  ];
  final moved = await library.moveLines(
    games: {for (var game = 0; game < count; game++) game},
    to: into,
  );
  if (moved is! LibraryDone) {
    requests.say(linesNotMoved(moved));
    return;
  }
  final lines = count == 1 ? '1 line' : '$count lines';
  // The draft is deleted only once another chapter is on the board, and
  // only when it could be: an empty draft left behind loses nothing.
  if (await requests.readInRepertoires(into, at) is RequestDone) {
    await requests.documents.close(open);
    if (await library.deleteChapter(draft) is LibraryDone) {
      fill.draftAdded(draft);
    }
  }
  requests.say('$lines added to ${into.name}', problem: false);
}
