import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/openings.dart';
import '../../chess/pgn/study.dart';
import '../../storage/chapter_files.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/menu_entry.dart';
import '../../ui/pane_header.dart';
import '../../ui/searched_scroll.dart';
import '../../ui/status_bar.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/document/document_session.dart';
import '../../workspace/explorer/opening_names.dart';
import 'studies.dart';
import 'studies_state.dart';
import 'study_actions.dart';
import 'study_chapter_commands.dart';
import 'study_chapter_edits.dart';
import 'study_chapter_list.dart';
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
    this.onAddToStudy,
    this.onLichessLogin,
    this.openings,
  });

  final Studies studies;
  final DocumentSession session;
  final OpenChapter onOpen;
  final VoidCallback? onTrain;

  /// See [StudyChapterEdits.onAddToStudy].
  final VoidCallback? onAddToStudy;

  /// The Lichess login, for a send that needs one; true once logged in.
  final Future<bool> Function(BuildContext)? onLichessLogin;

  /// The names of the openings, which the search over the chapters knows.
  final OpeningNames? openings;

  @override
  State<StudyPanel> createState() => _StudyPanelState();
}

class _StudyPanelState extends State<StudyPanel> {
  final _search = TextEditingController();
  final _scroll = SearchedScroll();

  /// The study that was open when the list of studies was asked for: the
  /// list shows until another study opens, from here or the File menu.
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

  /// The opening of each game searched so far, kept with the game: a search
  /// asks for all of them at every letter.
  static final _openings = Expando<String>('chapter opening');

  String _openingOf(StudyChapter chapter) {
    final line = widget.session.chapter?.lines.elementAtOrNull(chapter.index);
    final book = widget.openings?.book;
    if (line == null || book == null || identical(book, Openings.none)) {
      return '';
    }
    return _openings[line] ??= switch (line.tree) {
      final tree? => book.ofMainLine(tree)?.label ?? '',
      null => '',
    };
  }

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

  StudyChapterEdits get _edits =>
      StudyChapterEdits(_commands, onAddToStudy: widget.onAddToStudy);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_studies, widget.session]),
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(),
          Expanded(child: _body(context)),
          // In the File menu, but for a restore that waits for the player.
          if (_studies.canRetryRestore)
            ColumnFoot(
              icon: AppIcons.restore,
              label: 'Deleted studies · restore pending',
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

  Widget _header() => switch (_shown) {
    final study? => PaneHeader(
      study.name,
      leading: ToolButton(
        icon: AppIcons.back,
        tooltip: 'Back to studies',
        onPressed: () => setState(() => _choosingFrom = study.path),
      ),
      trailing: widget.onTrain == null
          ? null
          : ColumnAction(
              label: 'Train',
              tooltip: 'Train every chapter of the study',
              onPressed: _studies.busy ? null : widget.onTrain,
            ),
    ),
    null => const PaneHeader('Your studies'),
  };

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
        menuFor: (chapter) => _edits.rows(context, chapter),
        onReorder: (from, to) {
          final refused = moveStudyChapter(
            widget.session,
            index: from,
            by: to - from,
          );
          if (refused != null) _say(refused);
        },
        onNew: () => unawaited(commands.addChapter(context)),
        openingOf: _openingOf,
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
          label: const Text('New study'),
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
              tooltip: 'New study',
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
          onRename: () => unawaited(commands.renameStudy(context, study)),
          onDelete: () => unawaited(commands.delete(context, study)),
        );
      },
    );
  }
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
    required this.onRename,
    required this.onDelete,
  });

  final ChapterRef study;

  /// This is the study the workspace has open.
  final bool open;

  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onCopyPgn;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => ListRow(
    selected: open,
    onTap: onOpen,
    menu: [
      rowAction('Rename study', onRename, busy: busy, icon: AppIcons.edit),
      // Only the open study's text is in hand; another one would have to be
      // read from disk first.
      if (open)
        rowAction('Copy study PGN', onCopyPgn, busy: busy, icon: AppIcons.copy),
      rowAction('Delete study', onDelete, busy: busy, icon: AppIcons.delete),
    ],
    child: Tooltip(
      message: study.name,
      child: Text(study.name, overflow: TextOverflow.ellipsis),
    ),
  );
}
