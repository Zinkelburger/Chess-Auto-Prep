import 'package:flutter/material.dart';

import '../../storage/chapter_files.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart';
import '../../ui/list_message.dart';
import '../../ui/list_sizes.dart';
import '../../ui/menu_entry.dart';
import '../../ui/pane_header.dart';
import '../../ui/row_actions.dart';
import '../../ui/searched_scroll.dart';
import '../../ui/theme.dart';
import 'deleted_chapters_view.dart';
import 'library.dart';
import 'library_actions.dart';
import 'library_state.dart';
import 'repertoire_tile.dart';

/// The repertoires, searchable, each opening to its chapters. Tapping a
/// chapter asks the host to open it in the workspace.
class LibraryPanel extends StatefulWidget {
  const LibraryPanel({
    super.key,
    required this.library,
    required this.selected,
    required this.onOpen,
    ValueChanged<ChapterRef>? onMade,
    this.today,
    this.problem,
    this.tools = const [],
    this.dueIn,
    this.dueInChapter,
    this.onTrain,
    this.headed = true,
  }) : onMade = onMade ?? onOpen;

  final Library library;

  /// The chapter the workspace has open, highlighted in the list.
  final ChapterRef? selected;

  final ValueChanged<ChapterRef> onOpen;

  /// Opens a chapter just made, to be written in.
  final ValueChanged<ChapterRef> onMade;

  /// What there is to train today, at the end of the header's line once
  /// there is a list.
  final Widget? today;

  /// What went wrong counting it, under that line.
  final Widget? problem;

  /// Menu rows for what is seldom done from the list, before its own.
  final List<Widget> tools;

  /// How many lines of a repertoire are due; null while that is not known.
  final int? Function(RepertoireFolder repertoire)? dueIn;

  /// How many of one chapter are.
  final int? Function(ChapterRef chapter)? dueInChapter;

  /// Trains a repertoire whole.
  final ValueChanged<RepertoireFolder>? onTrain;

  /// Whether the list is named over its search; a column whose tab names it
  /// already does without.
  final bool headed;

  @override
  State<LibraryPanel> createState() => _LibraryPanelState();
}

class _LibraryPanelState extends State<LibraryPanel> {
  final _search = TextEditingController();
  final _scroll = SearchedScroll();

  /// Which repertoires are open, by folder path. View state: it belongs to
  /// nobody but this panel, and a rename closing a row is no loss.
  final _expanded = <String>{};

  /// The deleted chapters are showing in place of the list.
  bool _showingDeleted = false;

  void _showDeleted(bool showing) {
    if (!mounted) return;
    setState(() => _showingDeleted = showing);
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toggle(RepertoireFolder folder) {
    if (!mounted) return;
    setState(() {
      if (!_expanded.remove(folder.path)) _expanded.add(folder.path);
    });
  }

  static const _deleted = 'Deleted chapters';

  Future<void> _newRepertoire() =>
      newRepertoire(context, widget.library, widget.onMade);

  @override
  Widget build(BuildContext context) {
    if (_showingDeleted) {
      return DeletedChaptersView(
        library: widget.library,
        onBack: () => _showDeleted(false),
      );
    }
    return ListenableBuilder(
      listenable: widget.library,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.headed)
            PaneHeader(
              'Your repertoires',
              trailing: widget.library.repertoires.isEmpty
                  ? null
                  : widget.today,
            ),
          // An empty list has its own button, and nothing to search.
          if (widget.library.repertoires.isNotEmpty) ...[
            ?widget.problem,
            SearchLine(
              controller: _search,
              hint: 'Search repertoires',
              onChanged: (words) {
                widget.library.search(words);
                _scroll.searched(words);
              },
              actions: [
                ColumnButton(
                  icon: AppIcons.add,
                  tooltip: 'New repertoire…',
                  onPressed: widget.library.busy ? null : _newRepertoire,
                ),
                RowActions(
                  tooltip: 'More actions',
                  extent: const Size.square(columnButtonSize),
                  children: [
                    ...widget.tools,
                    MenuEntry(
                      _deleted,
                      () => _showDeleted(true),
                      icon: AppIcons.restore,
                    ),
                  ],
                ),
              ],
            ),
          ],
          Expanded(child: _body(context)),
          // With no list there is no menu over it, and it may be the
          // deleted ones that are wanted.
          if (widget.library.repertoires.isEmpty &&
              widget.library.state is! LibraryLoading)
            ColumnFoot(
              icon: AppIcons.restore,
              label: _deleted,
              onPressed: () => _showDeleted(true),
            ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    final library = widget.library;
    return switch (library.state) {
      LibraryLoading() => const ListMessage.loading(
        'Reading repertoires…',
        inset: Space.m,
      ),
      LibraryLoadFailed() => ListMessage(
        'Could not read your repertoires.',
        inset: Space.m,
        action: OutlinedButton(
          onPressed: library.refresh,
          child: const Text('Try again'),
        ),
      ),
      LibraryLoaded() => _loaded(library),
    };
  }

  /// A folder the app was not allowed to read is named above the list. It is
  /// not in the list, and a repertoire that disappeared without a word is
  /// worse than one with a line saying why.
  Widget _loaded(Library library) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final folder in library.unreadable) _Unreadable(folder: folder),
      Expanded(child: _listed(library)),
    ],
  );

  Widget _listed(Library library) {
    if (library.repertoires.isEmpty) {
      return ListMessage(
        'No repertoires yet.',
        inset: Space.m,
        action: FilledButton.icon(
          onPressed: library.busy ? null : _newRepertoire,
          icon: const Icon(AppIcons.add, size: IconSize.action),
          label: const Text('New repertoire…'),
        ),
      );
    }
    if (library.visible.isEmpty) {
      return ListMessage('Nothing matches "${library.query}".', inset: Space.m);
    }
    return _list(library);
  }

  Widget _list(Library library) => ListView.builder(
    controller: _scroll.controller,
    itemCount: library.visible.length,
    itemBuilder: (context, index) {
      final folder = library.visible[index];
      return RepertoireTile(
        library: library,
        folder: folder,
        expanded: _expanded.contains(folder.path),
        onToggle: () => _toggle(folder),
        selected: widget.selected,
        onOpen: widget.onOpen,
        onMade: widget.onMade,
        due: widget.dueIn?.call(folder) ?? 0,
        dueInChapter: widget.dueInChapter,
        onTrain: switch (widget.onTrain) {
          final train? => () => train(folder),
          null => null,
        },
      );
    },
  );
}

class _Unreadable extends StatelessWidget {
  const _Unreadable({required this.folder});

  final UnreadableFolder folder;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, Space.xs),
      child: Text(
        '${folder.name} could not be read: ${folder.detail}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}
