import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/pgn/chapter_line.dart';
import '../../chess/pgn/study.dart';
import '../../chess/pgn/study_cleanup.dart';
import '../../storage/chapter_files.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/file_names.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/menu_entry.dart';
import '../../ui/name_dialog.dart';
import '../../ui/pane_header.dart';
import '../../ui/row_actions.dart';
import '../../ui/searched_scroll.dart';
import '../../ui/status_bar.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/board/board_editor.dart';
import '../../workspace/document/document_session.dart';
import 'chapter_dialogs.dart';
import 'chapter_position_dialog.dart';
import 'studies.dart';
import 'studies_state.dart';
import 'study_actions.dart';
import 'study_chapter_list.dart';
import 'study_commands.dart';
import 'study_recovery_dialog.dart';

/// Opens one chapter of a study in the workspace.
typedef OpenChapter = void Function(ChapterRef study, int chapter);

/// A searchable study picker and a focused list of the current chapters.
///
/// Everything on this panel is one of two things: an operation on a whole
/// file, which belongs to [Studies], or an edit to the chapters of the file
/// the workspace has open, which is a command over the session. The panel
/// itself keeps only what the user has typed into the search field.
class StudyPanel extends StatefulWidget {
  const StudyPanel({
    super.key,
    required this.studies,
    required this.session,
    required this.onOpen,
    this.onTrain,
    this.onLichessLogin,
    this.trailing,
  });

  final Studies studies;
  final DocumentSession session;
  final OpenChapter onOpen;
  final VoidCallback? onTrain;

  /// The Lichess login, for a send that needs one; true once logged in.
  final Future<bool> Function(BuildContext)? onLichessLogin;

  /// What sits in the toolbar's corner: the host's toggle for the pane.
  final Widget? trailing;

  @override
  State<StudyPanel> createState() => _StudyPanelState();
}

class _StudyPanelState extends State<StudyPanel> {
  final _search = TextEditingController();
  final _scroll = SearchedScroll();

  /// The study that was open when the list of studies was asked for: the
  /// list shows until another study opens, from here or the Actions menu.
  String? _choosingFrom;
  bool get _choosingStudy =>
      _choosingFrom != null && _choosingFrom == _studies.open?.path;

  /// The window's status bar, kept because a save that failed is said there
  /// even when this panel has gone meanwhile.
  Say? _status;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_followOpened);
  }

  @override
  void didUpdateWidget(StudyPanel old) {
    super.didUpdateWidget(old);
    if (old.session == widget.session) return;
    old.session.removeListener(_followOpened);
    widget.session.addListener(_followOpened);
    _choosingFrom = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _status = StatusScope.of(context);
  }

  @override
  void dispose() {
    widget.session.removeListener(_followOpened);
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Another study on the board, or none, ends the choosing, so coming back
  /// to the first one by its tab shows its chapters.
  void _followOpened() {
    if (_choosingFrom != _studies.open?.path) _choosingFrom = null;
  }

  Studies get _studies => widget.studies;

  StudyCommands get _commands => StudyCommands(
    studies: _studies,
    session: widget.session,
    became: _became,
    say: _say,
    onLichessLogin: widget.onLichessLogin,
  );

  /// A change that did not happen says why in the window's status bar.
  void _say(String sentence) {
    if (mounted) _status?.call(sentence);
  }

  /// Shows what became of a change, and opens what it produced.
  ///
  /// Nothing happens when this panel is gone: a download that finishes after
  /// the user has left Study mode must not drive the workspace onto the
  /// study it fetched, over whatever they opened instead. Only a study
  /// still waiting to be saved is said, with its retry.
  void _became(StudyResult result) {
    if (result is StudyProblem && (mounted || result.retry != null)) {
      _status?.call(result.sentence, action: retryAction(result, _became));
    }
    if (!mounted) return;
    switch (result) {
      case StudyProblem():
        break;
      case StudyDone(:final opened, :final chapter):
        if (opened != null) {
          setState(() => _choosingFrom = null);
          widget.onOpen(opened, chapter ?? 0);
        }
    }
  }

  ChapterLine? _line(StudyChapter chapter) =>
      widget.session.chapter?.lines.elementAtOrNull(chapter.index);
  bool _same(StudyChapter chapter, ChapterLine line) =>
      mounted && identical(_line(chapter), line);
  Future<void> _tags(StudyChapter chapter) async {
    final line = _line(chapter);
    if (line == null) return;
    final study = widget.session.chapter;
    final values = await showStudyTags(
      context,
      line.tags,
      study: study == null ? '' : studyNameOf(study),
    );
    if (values == null || !_same(chapter, line)) return;
    _edited(setStudyTags(widget.session, chapter.index, values));
    // A chapter still called `Chapter N` takes its players' names, as
    // Lichess names a game it imports.
    final white = values['White']?.trim() ?? '';
    final black = values['Black']?.trim() ?? '';
    if (_numbered.hasMatch(chapter.name) &&
        white.isNotEmpty &&
        black.isNotEmpty) {
      _edited(
        renameStudyChapter(
          widget.session,
          index: chapter.index,
          name: '$white - $black',
        ),
      );
    }
  }

  static final _numbered = RegExp(r'^Chapter \d+$');

  Future<void> _root(StudyChapter chapter) async {
    final line = _line(chapter);
    final tree = line?.tree;
    if (tree == null) return;
    final root = await showBoardEditor(
      context,
      initial: tree.rootFen,
      title: 'Set starting position',
    );
    if (root == null || !mounted || !_same(chapter, line!)) return;
    final count = studyContentCount(tree);
    if (count.moves > 0) {
      final yes = await confirmAction(
        context,
        title: 'Replace starting position?',
        message:
            'Replace the starting position of "${chapter.name}" and remove its ${count.moves == 1 ? '1 move' : '${count.moves} moves'}? This edit can be undone.',
        confirm: 'Replace position',
      );
      if (!yes || !_same(chapter, line)) return;
    }
    _edited(setStudyRoot(widget.session, chapter.index, root));
  }

  Future<void> _clean(StudyChapter chapter, {required bool annotations}) async {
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
    if (!yes || !_same(chapter, line!)) return;
    _edited(
      clearStudyContent(
        widget.session,
        chapter.index,
        annotations: annotations,
      ),
    );
  }

  Future<void> _renameChapter(StudyChapter chapter) async {
    final name = await showNameDialog(
      context,
      title: 'Rename chapter',
      label: 'Chapter name',
      confirm: 'Rename',
      initial: chapter.name,
      validator: chapterNameProblem,
    );
    if (name == null || name == chapter.name || !mounted) return;
    _edited(
      renameStudyChapter(widget.session, index: chapter.index, name: name),
    );
  }

  Future<void> _deleteChapter(StudyChapter chapter) async {
    if (_studies.chapters.length <= 1) {
      _say('A study needs at least one chapter.');
      return;
    }
    final yes = await confirmAction(
      context,
      title: 'Delete chapter “${chapter.name}”?',
      message:
          'Its moves and comments go with it. The rest of the study is '
          'untouched.',
      confirm: 'Delete',
    );
    if (!yes || !mounted) return;
    _edited(deleteStudyChapter(widget.session, index: chapter.index));
  }

  /// A chapter edit says nothing when it happened, and one sentence when it
  /// did not.
  void _edited(String? refusal) {
    if (refusal != null) _say(refusal);
  }

  Future<void> _moveTo(StudyChapter chapter) async {
    final line = _line(chapter);
    if (line == null) return;
    final to = await showChapterPosition(
      context,
      chapter.ordinal,
      _studies.chapters.length,
    );
    if (to == null || !_same(chapter, line)) return;
    _edited(
      moveStudyChapter(
        widget.session,
        index: chapter.index,
        by: to - chapter.ordinal,
      ),
    );
  }

  ChapterActions _actionsFor(StudyChapter chapter) => (
    rename: () => _renameChapter(chapter),
    tags: () => unawaited(_tags(chapter)),
    root: () => unawaited(_root(chapter)),
    clearAnnotations: () => unawaited(_clean(chapter, annotations: true)),
    clearVariations: () => unawaited(_clean(chapter, annotations: false)),
    face: (side) => _edited(
      setStudyChapterOrientation(
        widget.session,
        index: chapter.index,
        orientation: side,
      ),
    ),
    move: (by) =>
        _edited(moveStudyChapter(widget.session, index: chapter.index, by: by)),
    copyPgn: () => _commands.copy(_studies.pgnOfChapter(chapter.index)),
    remove: () => _deleteChapter(chapter),
    moveTo: () => _moveTo(chapter),
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_studies, widget.session]),
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context),
          if (_shown != null && widget.onTrain != null)
            _StudyLine(
              chapters: _studies.chapters.length,
              onTrain: _studies.busy ? null : widget.onTrain,
            ),
          Expanded(child: _body(context)),
          ColumnFoot(
            icon: AppIcons.restore,
            label: _studies.canRetryRestore
                ? 'Deleted studies · restore pending'
                : 'Deleted studies',
            onPressed: _studies.busy
                ? null
                : () => showStudyRecovery(context, _studies),
          ),
        ],
      ),
    );
  }

  /// The study whose chapters are listed; null while the studies are.
  ChapterRef? get _shown => _choosingStudy ? null : _studies.open;

  Widget _header(BuildContext context) {
    final commands = _commands;
    return switch (_shown) {
      final study? => PaneHeader(
        study.name,
        leading: ToolButton(
          icon: AppIcons.back,
          tooltip: 'Back to studies',
          onPressed: () => setState(() => _choosingFrom = study.path),
        ),
        actions: [
          RowActions(
            tooltip: 'Study actions',
            children: _studyActions(context, commands),
          ),
        ],
        trailing: widget.trailing,
      ),
      null => PaneHeader(
        'Your studies',
        actions: [
          ToolButton(
            icon: AppIcons.open,
            tooltip: 'Import chapters…',
            onPressed: commands.busy
                ? null
                : () => unawaited(commands.importInto(context)),
          ),
        ],
        trailing: widget.trailing,
      ),
    };
  }

  /// What is done to the whole study: what comes in and goes out, then the
  /// file itself.
  List<Widget> _studyActions(BuildContext context, StudyCommands commands) {
    MenuEntry entry(String label, IconData icon, VoidCallback run) =>
        rowAction(label, run, busy: commands.busy, icon: icon);
    return [
      entry(
        'Import chapters…',
        AppIcons.open,
        () => unawaited(commands.importInto(context)),
      ),
      if (commands.canSend)
        entry(
          'Send to Lichess…',
          AppIcons.send,
          () => unawaited(commands.send(context)),
        ),
      entry(
        'Rename study…',
        AppIcons.edit,
        () => unawaited(commands.rename(context)),
      ),
      entry(
        'Export study PGN…',
        AppIcons.saveCopy,
        () => unawaited(commands.exportPgn(context)),
      ),
      entry(
        'Copy study PGN',
        AppIcons.copy,
        () => unawaited(commands.copyOpen()),
      ),
      // A study has one write pending at a time: its save or its rename.
      if (commands.retry case final retry?)
        rowAction('Retry save', retry, busy: commands.busy),
      entry(
        'Delete study…',
        AppIcons.delete,
        () => unawaited(commands.deleteOpen(context)),
      ),
    ];
  }

  Widget _body(BuildContext context) => switch (_studies.state) {
    StudiesLoading() => const ListMessage.loading(
      'Reading studies…',
      inset: Space.m,
    ),
    StudiesLoadFailed() => ListMessage(
      'Could not read your studies folder.',
      inset: Space.m,
      action: OutlinedButton(
        onPressed: _studies.refresh,
        child: const Text('Try again'),
      ),
    ),
    StudiesLoaded() => _listed(context),
  };

  Widget _listed(BuildContext context) {
    final commands = _commands;
    if (_shown case final study?) {
      return StudyChapterList(
        key: ValueKey(study.path),
        chapters: _studies.chapters,
        active: _studies.openChapter,
        busy: _studies.busy,
        onOpen: (index) => widget.onOpen(study, index),
        actionsFor: _actionsFor,
        onReorder: (from, to) => _edited(
          moveStudyChapter(widget.session, index: from, by: to - from),
        ),
        onNew: () => unawaited(commands.addChapter(context)),
      );
    }
    if (_studies.studies.isEmpty) {
      return ListMessage(
        'No studies yet.',
        inset: Space.m,
        action: FilledButton.icon(
          onPressed: _studies.busy
              ? null
              : () => unawaited(commands.create(context)),
          icon: const Icon(AppIcons.add, size: IconSize.action),
          label: const Text('New study…'),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SearchLine(
          controller: _search,
          hint: 'Search studies',
          onChanged: (words) {
            _studies.search(words);
            _scroll.searched(words);
          },
          actions: [
            ColumnButton(
              icon: AppIcons.add,
              tooltip: 'New study…',
              onPressed: _studies.busy
                  ? null
                  : () => unawaited(commands.create(context)),
            ),
          ],
        ),
        Expanded(child: _studyRows(context, commands)),
      ],
    );
  }

  Widget _studyRows(BuildContext context, StudyCommands commands) {
    final visible = _studies.visible;
    if (visible.isEmpty) {
      return ListMessage(
        'Nothing matches "${_studies.query}".',
        inset: Space.m,
      );
    }
    return ListView.builder(
      controller: _scroll.controller,
      itemCount: visible.length,
      itemExtent: rowExtent(context, listRowHeight),
      itemBuilder: (context, index) {
        final study = visible[index];
        return StudyRow(
          study: study,
          open: study == _studies.open,
          busy: _studies.busy,
          onOpen: () {
            setState(() => _choosingFrom = null);
            widget.onOpen(study, 0);
          },
          onCopyPgn: () => unawaited(commands.copyOpen()),
          onDelete: () => unawaited(commands.delete(context, study)),
        );
      },
    );
  }
}

/// Under the study's name: how many chapters it has, and the training of
/// them all.
class _StudyLine extends StatelessWidget {
  const _StudyLine({required this.chapters, required this.onTrain});

  final int chapters;
  final VoidCallback? onTrain;

  @override
  Widget build(BuildContext context) => SummaryLine(
    // Whole or not at all: the button is what the line is for.
    summary: LayoutBuilder(
      builder: (context, room) {
        final words = chapters == 1 ? '1 chapter' : '$chapters chapters';
        final ink = DefaultTextStyle.of(context).style;
        return Text(
          wordsWidth(context, words, ink) <= room.maxWidth ? words : '',
          maxLines: 1,
        );
      },
    ),
    action: OutlinedButton(
      onPressed: onTrain,
      style: const ButtonStyle(visualDensity: VisualDensity.compact),
      child: const Text('Train study'),
    ),
  );
}

/// One study in the list; the open one is highlighted.
class StudyRow extends StatelessWidget {
  const StudyRow({
    super.key,
    required this.study,
    required this.open,
    required this.busy,
    required this.onOpen,
    required this.onCopyPgn,
    required this.onDelete,
  });

  final ChapterRef study;

  /// This is the study the workspace has open.
  final bool open;

  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onCopyPgn;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => ListRow(
    selected: open,
    onTap: onOpen,
    menu: [
      // Only the open study's text is in hand; another one would have to be
      // read from disk first.
      rowAction(
        'Copy study PGN',
        onCopyPgn,
        busy: busy || !open,
        icon: AppIcons.copy,
      ),
      rowAction('Delete study…', onDelete, busy: busy, icon: AppIcons.delete),
    ],
    child: Tooltip(
      message: study.name,
      child: Text(study.name, overflow: TextOverflow.ellipsis),
    ),
  );
}
