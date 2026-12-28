import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../ui/app_action.dart';
import '../../ui/options_dialog.dart';
import 'study_actions.dart';
import 'study_chapter_edits.dart';
import 'study_recovery_dialog.dart';

/// The studies' rows of the File menu: chapters brought in, what goes out of
/// the open study, and the studies deleted.
List<AppAction> studyFileActions(BuildContext context, StudyCommands studies) {
  AppAction row(String label, Future<void> Function(BuildContext) run) =>
      AppAction(
        label,
        studies.busy ? null : () => unawaited(run(context)),
        menu: TopMenu.file,
      );
  return [
    row('Import chapters', studies.importInto),
    if (studies.hasOpenStudy) ...[
      row('Export study PGN', studies.exportPgn),
      row('Copy study PGN', (_) => studies.copyOpen()),
      if (studies.canSend) row('Send to Lichess', studies.send),
    ],
    row(
      'Deleted studies',
      (context) => showStudyRecovery(context, studies.studies),
    ),
  ];
}

/// What is done to the open study and to its chapter on the board, for the
/// Study menu. Renaming and deleting ask which of the two is meant.
List<AppAction> studyMenuActions(
  BuildContext context,
  StudyCommands studies,
  StudyChapterEdits edits,
) {
  final chapter = edits.open;
  if (chapter == null) return const [];
  AppAction row(String label, VoidCallback run) =>
      AppAction(label, studies.busy ? null : run, menu: TopMenu.study);
  (VoidCallback, String) study(Future<void> Function(BuildContext) run) =>
      (() => unawaited(run(context)), 'Study: ${studies.studies.open!.name}');
  final ofChapter = 'Chapter: ${chapter.name}';
  return [
    // A study has one write pending at a time, its save or its rename, and
    // is renamed no further until that is done.
    if (studies.retry case final retry?)
      row('Retry save', retry)
    else
      row(
        'Rename',
        () => chooseWhich(
          context,
          title: 'Rename',
          ways: [
            (() => edits.rename(context, chapter), ofChapter),
            study(studies.rename),
          ],
        ),
      ),
    row('PGN tags', () => edits.tags(context, chapter)),
    row('Set starting position', () => edits.root(context, chapter)),
    row(StudyChapterEdits.faceLabel(chapter), () => edits.turn(chapter)),
    if (edits.several)
      row('Move chapter', () => edits.moveTo(context, chapter)),
    row('Clear chapter', () => edits.clear(context, chapter)),
    row(
      'Delete',
      () => chooseWhich(
        context,
        title: 'Delete',
        ways: [
          // A study keeps its last chapter.
          if (edits.several) (() => edits.delete(context, chapter), ofChapter),
          study(studies.deleteOpen),
        ],
      ),
    ),
  ];
}
