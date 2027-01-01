import 'dart:async';

import 'package:flutter/material.dart';

import '../../storage/book_list.dart';
import '../../storage/chapter_files.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/list_sizes.dart';
import '../../ui/menu_entry.dart';
import '../../ui/name_dialog.dart';
import '../../ui/pane_header.dart';
import '../../ui/problem_line.dart';
import '../../ui/search_field.dart';
import '../../ui/status_bar.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/book/books.dart';
import '../../workspace/book/repertoire_catalog.dart';

/// The opening books, in the list column of Repertoires in place of the
/// repertoires: every book, and under them the one picked with every
/// repertoire and its chapters to tick in or out. A book is the set of lines
/// being prepared — for one tournament, say — and the one in use is what the
/// explorer's Book, My games and training read.
class BooksPanel extends StatelessWidget {
  const BooksPanel({
    super.key,
    required this.books,
    required this.catalog,
    required this.onOpenChapter,
    required this.onBack,
  });

  final Books books;
  final RepertoireCatalog catalog;

  /// Puts a chapter on the board.
  final ValueChanged<ChapterRef> onOpenChapter;

  /// Shows the repertoires again.
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([books, catalog]),
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PaneHeader(
          'Opening books',
          leading: ToolButton(
            icon: AppIcons.back,
            tooltip: 'Back to repertoires',
            onPressed: onBack,
          ),
          actions: [
            // With none yet the sentence has its own button; one is enough.
            if (books.books.isNotEmpty)
              ToolButton(
                icon: AppIcons.add,
                tooltip: 'New opening book',
                onPressed: books.changingReferences
                    ? null
                    : () => unawaited(newBook(context, books)),
              ),
          ],
        ),
        if (books.changingReferences)
          Padding(
            padding: const EdgeInsets.all(Space.m),
            child: Text(
              'Updating book chapters…',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (books.problem case final problem?)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: ProblemLine(
              problem,
              action: books.canRetry
                  ? OutlinedButton(
                      onPressed: books.changingReferences
                          ? null
                          : () => unawaited(books.retry()),
                      child: const Text('Retry save'),
                    )
                  : null,
            ),
          ),
        Expanded(child: _books(context)),
      ],
    ),
  );

  Widget _books(BuildContext context) {
    if (!books.loaded) {
      return const ListMessage.loading(
        'Reading opening books…',
        inset: Space.m,
      );
    }
    final editing = books.editing;
    if (editing == null) {
      return ListMessage(
        'An opening book is the repertoires and chapters you mean to play.',
        inset: Space.m,
        action: FilledButton.icon(
          onPressed: books.changingReferences
              ? null
              : () => unawaited(newBook(context, books)),
          icon: const Icon(AppIcons.add, size: IconSize.action),
          label: const Text('New opening book'),
        ),
      );
    }
    return _BookEditor(
      key: ValueKey(editing.id),
      books: books,
      book: editing,
      catalog: catalog,
      onOpenChapter: onOpenChapter,
    );
  }
}

/// Asks a name for a new book and makes it. What went wrong goes to [say],
/// the window's status bar when not given.
Future<void> newBook(
  BuildContext context,
  Books books, {
  void Function(String sentence)? say,
}) async {
  await books.referencesSettled;
  if (!context.mounted) return;
  final status = say ?? StatusScope.of(context);
  final name = await showNameDialog(
    context,
    title: 'New opening book',
    label: 'Opening book name',
    confirm: 'Create',
  );
  if (name == null) return;
  await books.referencesSettled;
  if (!context.mounted) return;
  if (books.nameTaken(name)) {
    status('A book named "${name.trim()}" already exists.');
    return;
  }
  if (books.create(name) == null) {
    status(books.problem ?? 'Could not make the book.');
  }
}

Future<void> _rename(BuildContext context, Books books, Book book) async {
  await books.referencesSettled;
  if (!context.mounted) return;
  final say = StatusScope.of(context);
  final name = await showNameDialog(
    context,
    title: 'Rename opening book',
    label: 'Opening book name',
    initial: book.name,
    confirm: 'Rename',
  );
  if (name == null) return;
  await books.referencesSettled;
  if (!context.mounted) return;
  final current = books.books.where((entry) => entry.id == book.id).firstOrNull;
  if (current == null) {
    say(books.problem ?? 'That book is no longer available.');
    return;
  }
  if (name.trim() == current.name) return;
  if (books.nameTaken(name, except: current)) {
    say('A book named "${name.trim()}" already exists.');
    return;
  }
  books.rename(current, name);
  if (books.books.where((entry) => entry.id == book.id).firstOrNull?.name !=
      name.trim()) {
    say(books.problem ?? 'Could not rename the book.');
  }
}

Future<void> _delete(BuildContext context, Books books, Book book) async {
  await books.referencesSettled;
  if (!context.mounted) return;
  final say = StatusScope.of(context);
  final yes = await confirmAction(
    context,
    title: 'Delete opening book “${book.name}”?',
    message: 'Its repertoires and chapters stay where they are.',
    confirm: 'Delete',
  );
  if (!yes) return;
  await books.referencesSettled;
  if (!context.mounted) return;
  books.delete(book);
  if (books.books.any((entry) => entry.id == book.id)) {
    say(books.problem ?? 'Could not delete the book.');
  }
}

/// The books to pick from, then the one picked: whether it is in use, and
/// every repertoire with a box to tick it in whole or chapter by chapter.
/// It all scrolls as one, so a short window reaches every row.
class _BookEditor extends StatefulWidget {
  const _BookEditor({
    super.key,
    required this.books,
    required this.book,
    required this.catalog,
    required this.onOpenChapter,
  });

  final Books books;
  final Book book;
  final RepertoireCatalog catalog;
  final ValueChanged<ChapterRef> onOpenChapter;

  @override
  State<_BookEditor> createState() => _BookEditorState();
}

class _BookEditorState extends State<_BookEditor> {
  final _search = TextEditingController();
  String _query = '';

  /// The repertoires opened to their chapters, by folder path. Those the
  /// book has in part start open.
  late final _open = <String>{
    for (final folder in widget.catalog.repertoires)
      if (widget.books.shareOf(widget.book, folder) == BookShare.some)
        folder.path,
  };

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle(RepertoireFolder folder) {
    if (!mounted) return;
    setState(() {
      if (!_open.remove(folder.path)) _open.add(folder.path);
    });
  }

  void _typed(String words) {
    if (!mounted) return;
    setState(() => _query = words.trim().toLowerCase());
  }

  List<ChapterRef> _chapters(RepertoireFolder folder) => [
    for (final chapter in folder.chapters)
      if (!chapter.heading.draft) chapter,
  ];

  List<Widget> _rows() {
    final books = widget.books;
    final book = widget.book;
    final rows = <Widget>[];
    for (final folder in widget.catalog.repertoires) {
      final chapters = _chapters(folder);
      final folderMatches =
          _query.isEmpty || folder.name.toLowerCase().contains(_query);
      final matching = folderMatches
          ? chapters
          : [
              for (final chapter in chapters)
                if (chapter.fullName.toLowerCase().contains(_query)) chapter,
            ];
      if (!folderMatches && matching.isEmpty) continue;
      final open = _open.contains(folder.path) || !folderMatches;
      rows.add(
        _FolderRow(
          key: ValueKey(folder.path),
          folder: folder,
          share: books.shareOf(book, folder),
          chapters: chapters.where((c) => books.contains(book, c)).length,
          of: chapters.length,
          open: open,
          onToggle: () => _toggle(folder),
          onTick: books.changingReferences
              ? null
              : (inBook) => books.setRepertoire(book, folder, inBook),
        ),
      );
      if (!open) continue;
      for (final chapter in matching) {
        rows.add(
          _ChapterRow(
            key: ValueKey('${chapter.path}#${chapter.section}'),
            chapter: chapter,
            inBook: books.contains(book, chapter),
            onTick: books.changingReferences
                ? null
                : (inBook) => books.setChapter(book, folder, chapter, inBook),
            onOpen: () => widget.onOpenChapter(chapter),
          ),
        );
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows();
    return ListView(
      children: [
        for (final book in widget.books.books) _bookRow(context, book),
        const Divider(height: Space.l),
        _heading(context),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.m,
            Space.s,
            Space.m,
            Space.s,
          ),
          child: SearchField(
            controller: _search,
            hint: 'Search repertoires and chapters',
            onChanged: _typed,
          ),
        ),
        if (rows.isEmpty)
          ListMessage(
            widget.catalog.repertoires.isEmpty
                ? 'Make or import a repertoire, then choose its chapters '
                      'for this book.'
                : 'Nothing matches "${_search.text.trim()}".',
            inset: Space.m,
          ),
        ...rows,
      ],
    );
  }

  Widget _bookRow(BuildContext context, Book book) => ListRow(
    key: ValueKey(book.id),
    selected: book.id == widget.book.id,
    onTap: () => widget.books.edit(book),
    menu: [
      rowAction(
        _useLabel(book),
        () => _use(book),
        busy: widget.books.changingReferences,
      ),
      rowAction(
        'Rename',
        () => unawaited(_rename(context, widget.books, book)),
        busy: widget.books.changingReferences,
        icon: AppIcons.edit,
      ),
      rowAction(
        'Delete',
        () => unawaited(_delete(context, widget.books, book)),
        busy: widget.books.changingReferences,
        icon: AppIcons.delete,
      ),
    ],
    child: Row(
      children: [
        Expanded(child: Text(book.name, overflow: TextOverflow.ellipsis)),
        if (book.id == widget.books.chosen?.id)
          Text('In use', style: Theme.of(context).textTheme.labelSmall),
      ],
    ),
  );

  bool _inUse(Book book) => widget.books.chosen?.id == book.id;
  String _useLabel(Book book) => _inUse(book) ? 'Stop using' : 'Use';
  void _use(Book book) => widget.books.activate(_inUse(book) ? null : book);

  /// The book picked and what is done to it, all in sight: there is room.
  Widget _heading(BuildContext context) {
    final books = widget.books;
    final book = widget.book;
    final busy = books.changingReferences;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.xs, 0),
      child: Row(
        children: [
          Expanded(child: _nameAndUse(context, book, busy: busy)),
          ColumnButton(
            icon: AppIcons.edit,
            tooltip: 'Rename opening book',
            onPressed: busy
                ? null
                : () => unawaited(_rename(context, books, book)),
          ),
          ColumnButton(
            icon: AppIcons.delete,
            tooltip: 'Delete opening book',
            onPressed: busy
                ? null
                : () => unawaited(_delete(context, books, book)),
          ),
        ],
      ),
    );
  }

  /// The whole of the button first, then as much of the name as fits; in the
  /// narrowest column the button gives way too.
  Widget _nameAndUse(BuildContext context, Book book, {required bool busy}) =>
      LayoutBuilder(
        builder: (context, room) => Row(
          children: [
            Expanded(
              child: Tooltip(
                message: book.name,
                child: Text(
                  book.name,
                  style: Theme.of(context).textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: Space.xs),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: room.maxWidth - columnButtonSize,
              ),
              child: ColumnAction(
                label: _useLabel(book),
                short: _inUse(book) ? 'Stop' : null,
                tooltip: _inUse(book)
                    ? 'Stop using this book: read every repertoire again'
                    : 'The explorer’s Book, My games and training read this '
                          'book',
                onPressed: busy ? null : () => _use(book),
              ),
            ),
          ],
        ),
      );
}

class _FolderRow extends StatelessWidget {
  const _FolderRow({
    super.key,
    required this.folder,
    required this.share,
    required this.chapters,
    required this.of,
    required this.open,
    required this.onToggle,
    required this.onTick,
  });

  final RepertoireFolder folder;
  final BookShare share;

  /// How many of its [of] chapters the book has.
  final int chapters;
  final int of;
  final bool open;
  final VoidCallback onToggle;
  final ValueChanged<bool>? onTick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListRow(
      onTap: onToggle,
      height: bookRowHeight,
      padding: const EdgeInsets.only(left: Space.s, right: Space.m),
      child: Row(
        children: [
          Checkbox(
            tristate: true,
            semanticLabel: folder.name,
            value: switch (share) {
              BookShare.all => true,
              BookShare.some => null,
              BookShare.none => false,
            },
            // A part-ticked box ticks the rest.
            onChanged: onTick == null
                ? null
                : (_) => onTick!(share != BookShare.all),
          ),
          Icon(
            open ? AppIcons.expanded : AppIcons.collapsed,
            size: IconSize.menu,
          ),
          const SizedBox(width: Space.xs),
          // The count ends the row; large text leaves the name its half.
          Expanded(
            child: LayoutBuilder(
              builder: (context, room) => Row(
                children: [
                  Expanded(
                    child: Text(folder.name, overflow: TextOverflow.ellipsis),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: room.maxWidth / 2),
                    child: Padding(
                      padding: const EdgeInsets.only(left: Space.xs),
                      child: Text(
                        '$chapters of $of',
                        style: theme.textTheme.bodySmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChapterRow extends StatelessWidget {
  const _ChapterRow({
    super.key,
    required this.chapter,
    required this.inBook,
    required this.onTick,
    required this.onOpen,
  });

  final ChapterRef chapter;
  final bool inBook;
  final ValueChanged<bool>? onTick;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListRow(
    onTap: onTick == null ? null : () => onTick!(!inBook),
    height: bookRowHeight,
    padding: const EdgeInsets.only(
      left: Space.s + bookChapterIndent,
      right: Space.s,
    ),
    child: Row(
      children: [
        Checkbox(
          value: inBook,
          semanticLabel: chapter.fullName,
          onChanged: onTick == null ? null : (value) => onTick!(value ?? false),
        ),
        const SizedBox(width: Space.xs),
        Expanded(
          child: Text(chapter.fullName, overflow: TextOverflow.ellipsis),
        ),
        ToolButton(
          icon: AppIcons.openElsewhere,
          tooltip: 'Open this chapter',
          size: IconSize.menu,
          onPressed: onOpen,
        ),
      ],
    ),
  );
}
