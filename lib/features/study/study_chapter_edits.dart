import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/pgn/chapter_line.dart';
import '../../chess/pgn/study.dart';
import '../../chess/pgn/study_cleanup.dart';
import '../../ui/app_action.dart';
import '../../ui/app_icons.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/file_names.dart';
import '../../ui/name_dialog.dart';
import '../../ui/options_dialog.dart';
import '../../workspace/board/board_editor.dart';
import '../../workspace/document/document_session.dart';
import 'chapter_dialogs.dart';
import 'chapter_position_dialog.dart';
import 'studies.dart';
import 'study_actions.dart';
import 'study_chapter_commands.dart';

/// What is done to a chapter of the open study, the same from its row in the
/// list and, for the one on the board, from the Study menu: each asks what it
/// has to, then edits the file. A chapter that changed while it was asked
/// about is left alone.
final class StudyChapterEdits {
  const StudyChapterEdits(this._commands, {this.onAddToStudy});

  final StudyCommands _commands;

  /// Copies the chapter on the board into another study; null where there is
  /// no way to.
  final VoidCallback? onAddToStudy;

  Studies get _studies => _commands.studies;
  DocumentSession get _session => _commands.session;

  /// The chapter on the board; null while no study is open.
  StudyChapter? get open => switch (_studies.openChapter) {
    final index? => _studies.chapters.elementAtOrNull(index),
    null => null,
  };

  bool get several => _studies.chapters.length > 1;

  /// The menu of [chapter]'s row.
  List<AppAction> rows(BuildContext context, StudyChapter chapter) {
    AppAction row(String label, VoidCallback run, {IconData? icon}) =>
        AppAction(label, _studies.busy ? null : run, icon: icon);
    return [
      row('Rename', () => rename(context, chapter), icon: AppIcons.edit),
      row('PGN tags', () => tags(context, chapter)),
      row('Set starting position', () => root(context, chapter)),
      row(faceLabel(chapter), () => turn(chapter)),
      if (several) ...[
        row('Move to position', () => moveTo(context, chapter)),
        row('Move up', () => _move(chapter, -1), icon: AppIcons.moveUp),
        row('Move down', () => _move(chapter, 1), icon: AppIcons.moveDown),
      ],
      row(
        'Copy chapter PGN',
        () => _commands.copy(_studies.pgnOfChapter(chapter.index)),
        icon: AppIcons.copy,
      ),
      if (onAddToStudy case final add? when chapter.index == open?.index)
        row('Add to another study', add, icon: AppIcons.add),
      row('Clear chapter', () => clear(context, chapter)),
      if (several)
        row(
          'Delete chapter',
          () => delete(context, chapter),
          icon: AppIcons.delete,
        ),
    ];
  }

  /// Which way the board turns for [chapter] when asked to.
  static String faceLabel(StudyChapter chapter) =>
      chapter.orientation == Side.white ? 'Face Black' : 'Face White';

  /// Kept in the study, so the chapter opens from that side.
  void turn(StudyChapter chapter) => _edited(
    setStudyChapterOrientation(
      _session,
      index: chapter.index,
      orientation: chapter.orientation.opposite,
    ),
  );

  Future<void> rename(BuildContext context, StudyChapter chapter) async {
    final name = await showNameDialog(
      context,
      title: 'Rename chapter',
      label: 'Chapter name',
      confirm: 'Rename',
      initial: chapter.name,
      validator: chapterNameProblem,
    );
    if (name == null || name == chapter.name || !context.mounted) return;
    _edited(renameStudyChapter(_session, index: chapter.index, name: name));
  }

  Future<void> tags(BuildContext context, StudyChapter chapter) async {
    final line = _line(chapter);
    if (line == null) return;
    final study = _session.chapter;
    final values = await showStudyTags(
      context,
      line.tags,
      study: study == null ? '' : studyNameOf(study),
    );
    if (values == null || !context.mounted || !_same(chapter, line)) return;
    _edited(setStudyTags(_session, chapter.index, values));
    // A chapter still called `Chapter N` takes its players' names, as
    // Lichess names a game it imports.
    final white = values['White']?.trim() ?? '';
    final black = values['Black']?.trim() ?? '';
    if (_numbered.hasMatch(chapter.name) &&
        white.isNotEmpty &&
        black.isNotEmpty) {
      _edited(
        renameStudyChapter(
          _session,
          index: chapter.index,
          name: '$white - $black',
        ),
      );
    }
  }

  static final _numbered = RegExp(r'^Chapter \d+$');

  Future<void> root(BuildContext context, StudyChapter chapter) async {
    final line = _line(chapter);
    final tree = line?.tree;
    if (tree == null) return;
    final root = await showBoardEditor(
      context,
      initial: tree.rootFen,
      title: 'Set starting position',
    );
    if (root == null || !context.mounted || !_same(chapter, line!)) return;
    final count = studyContentCount(tree);
    if (count.moves > 0) {
      final yes = await confirmAction(
        context,
        title: 'Replace starting position?',
        message:
            'Replace the starting position of "${chapter.name}" and remove its ${count.moves == 1 ? '1 move' : '${count.moves} moves'}? This edit can be undone.',
        confirm: 'Replace position',
      );
      if (!yes || !context.mounted || !_same(chapter, line)) return;
    }
    _edited(setStudyRoot(_session, chapter.index, root));
  }

  /// Everything written about the moves, or every move off the main line.
  Future<void> clear(BuildContext context, StudyChapter chapter) => chooseWhich(
    context,
    title: 'Clear chapter',
    ways: [
      (
        () => unawaited(_clean(context, chapter, annotations: true)),
        'Comments, glyphs and shapes',
      ),
      (
        () => unawaited(_clean(context, chapter, annotations: false)),
        'Variations',
      ),
    ],
  );

  Future<void> _clean(
    BuildContext context,
    StudyChapter chapter, {
    required bool annotations,
  }) async {
    final line = _line(chapter);
    final tree = line?.tree;
    if (tree == null) return;
    final count = studyContentCount(tree);
    final yes = await confirmAction(
      context,
      title: annotations ? 'Clear annotations?' : 'Clear variations?',
      message: annotations
          ? 'Remove ${count.comments == 1 ? '1 comment' : '${count.comments} comments'} and all glyphs and shapes from "${chapter.name}"? The moves stay.'
          : 'Remove ${count.sidelines == 1 ? '1 sideline move and its' : '${count.sidelines} sideline moves and their'} annotations from "${chapter.name}"? The main line and its notes stay.',
      confirm: 'Clear',
    );
    if (!yes || !context.mounted || !_same(chapter, line!)) return;
    _edited(
      clearStudyContent(_session, chapter.index, annotations: annotations),
    );
  }

  Future<void> delete(BuildContext context, StudyChapter chapter) async {
    final yes = await confirmAction(
      context,
      title: 'Delete chapter “${chapter.name}”?',
      message:
          'Its moves and comments go with it. The rest of the study is '
          'untouched.',
      confirm: 'Delete',
    );
    if (!yes || !context.mounted) return;
    _edited(deleteStudyChapter(_session, index: chapter.index));
  }

  Future<void> moveTo(BuildContext context, StudyChapter chapter) async {
    final line = _line(chapter);
    if (line == null) return;
    final to = await showChapterPosition(
      context,
      chapter.ordinal,
      _studies.chapters.length,
    );
    if (to == null || !context.mounted || !_same(chapter, line)) return;
    _move(chapter, to - chapter.ordinal);
  }

  void _move(StudyChapter chapter, int by) =>
      _edited(moveStudyChapter(_session, index: chapter.index, by: by));

  ChapterLine? _line(StudyChapter chapter) =>
      _session.chapter?.lines.elementAtOrNull(chapter.index);

  bool _same(StudyChapter chapter, ChapterLine line) =>
      identical(_line(chapter), line);

  /// An edit says nothing when it happened, and one sentence when it did not.
  void _edited(String? refusal) {
    if (refusal != null) _commands.say(refusal);
  }
}
