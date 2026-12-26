import 'dart:async';

import 'package:flutter/material.dart';

import '../../storage/book_list.dart';
import '../../ui/app_icons.dart';
import '../../ui/choice_dialog.dart';
import '../../ui/menu_entry.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'books.dart';

Future<void> _choose(BuildContext context, Books books) async {
  final chosen = await showChoiceDialog<Book>(
    context,
    title: 'Use opening book',
    options: [Book.everything, ...books.books],
    label: (book) => book.name,
    hint: 'Search opening books',
    empty: 'No opening books yet',
  );
  if (chosen == null) return;
  // A chapter being moved or renamed rewrites the books; the choice waits
  // for that to land rather than being written under it.
  await books.referencesSettled;
  if (chosen.all) return books.activate(null);
  final current = books.books.where((book) => book.id == chosen.id);
  if (current.isNotEmpty) books.activate(current.first);
}

/// What the [BookChip] does, as rows of a menu: which book is in use, which
/// switches to another, and the way to edit them.
List<Widget> bookActions(
  BuildContext context,
  Books books, {
  required VoidCallback onEdit,
}) => [
  if (books.books.isNotEmpty)
    MenuEntry(
      'Opening book: ${books.active.name}…',
      () => unawaited(_choose(context, books)),
      icon: AppIcons.book,
    ),
  MenuEntry('Edit opening books', onEdit, icon: AppIcons.edit),
];

/// The one control wherever the book is read: the active book's name
/// (`All repertoires` while none is chosen), which switches to another book,
/// and a pencil to edit them in the list of Repertoires. With no books yet
/// the name goes straight there.
class BookChip extends StatelessWidget {
  const BookChip({
    super.key,
    required this.books,
    required this.onEdit,
    this.small = false,
  });

  final Books books;

  /// Shows the opening books in the list of Repertoires, at the active one.
  final VoidCallback onEdit;

  /// The name in the small size and no symbol, for the second line of a row
  /// whose first says what is counted in the book.
  final bool small;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: books,
    builder: (context, _) {
      final active = books.active;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Tooltip(
              message: books.books.isEmpty
                  ? 'Make an opening book'
                  : 'Use another opening book',
              child: TextButton(
                onPressed: books.books.isEmpty
                    ? onEdit
                    : () => unawaited(_choose(context, books)),
                style: small ? _small(context) : null,
                child: small
                    ? _name(active.name)
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(AppIcons.book, size: IconSize.menu),
                          const SizedBox(width: Space.s),
                          Flexible(child: _name(active.name)),
                        ],
                      ),
              ),
            ),
          ),
          ToolButton(
            icon: AppIcons.edit,
            tooltip: 'Edit opening books',
            size: IconSize.menu,
            extent: small ? const Size.square(Space.xl) : null,
            onPressed: onEdit,
          ),
        ],
      );
    },
  );

  static Widget _name(String name) =>
      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis);

  static ButtonStyle _small(BuildContext context) => TextButton.styleFrom(
    textStyle: Theme.of(context).textTheme.labelSmall,
    padding: EdgeInsets.zero,
    minimumSize: Size.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: const RoundedRectangleBorder(),
  );
}
