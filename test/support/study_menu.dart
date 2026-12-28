import 'package:chess_auto_prep/features/study/studies_state.dart';
import 'package:chess_auto_prep/features/study/study_actions.dart';
import 'package:chess_auto_prep/features/study/study_chapter_edits.dart';
import 'package:chess_auto_prep/features/study/study_menu.dart';
import 'package:chess_auto_prep/features/study/study_panel.dart';
import 'package:chess_auto_prep/ui/status_bar.dart';
import 'package:flutter/widgets.dart';

import 'menus.dart';
import 'study_fixture.dart';

/// [child], the study panel, under one button with the rows that Study has in
/// the File and Study menus, wired as the window does: what a change makes
/// goes to [onOpen], and what went wrong to the status bar.
class StudyUnderMenu extends StatelessWidget {
  const StudyUnderMenu({
    super.key,
    required this.study,
    required this.onOpen,
    required this.child,
  });

  final StudyFixture study;
  final OpenChapter onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) => UnderMenu(
    actions: (context) {
      final commands = StudyCommands(
        studies: study.studies,
        session: study.session,
        became: (result) => _became(StatusScope.of(context), result),
        say: StatusScope.of(context),
      );
      return [
        ...studyFileActions(context, commands),
        ...studyMenuActions(context, commands, StudyChapterEdits(commands)),
      ];
    },
    child: child,
  );

  void _became(Say say, StudyResult result) {
    switch (result) {
      case final StudyProblem problem:
        say(
          problem.sentence,
          action: retryAction(problem, (again) => _became(say, again)),
        );
      case StudyDone(:final opened?, :final chapter):
        onOpen(opened, chapter ?? 0);
      case StudyDone():
        break;
    }
  }
}
