import 'package:collection/collection.dart';
import 'package:flutter/material.dart';

import 'dialog_content.dart';
import 'list_message.dart';
import 'list_row.dart';
import 'search_field.dart';
import 'theme.dart';

/// Asks the user to pick one of [options], answering null when they back out.
///
/// A menu of every repertoire is unusable once there are forty of them and
/// impossible to type into, so the list is searchable: the field filters the
/// labels as they are typed, and the enter key takes the one thing left when
/// only one is left. Nothing is preselected — a list that opens with a
/// highlight invites the enter key to pick whatever happens to be first —
/// but [current], what is chosen now, is marked.
///
/// With [rank] the options are a guess at the thing meant, not places to put
/// something: matches are listed lowest rank first for the letters typed (in
/// lower case), and the enter key takes the first of them.
///
/// Where the list may also take a new thing, [typed] makes an option of
/// the name typed: it is listed after the matches whenever no option is
/// called exactly that, so a name the list does not hold is a choice and
/// never a dead end.
Future<T?> showChoiceDialog<T extends Object>(
  BuildContext context, {
  required String title,
  required List<T> options,
  required String Function(T option) label,
  required String hint,
  required String empty,
  T Function(String name)? typed,
  T? current,
  int Function(T option, String typed)? rank,
}) => showDialog<T>(
  context: context,
  builder: (context) => _ChoiceDialog<T>(
    title: title,
    options: options,
    label: label,
    hint: hint,
    empty: empty,
    typed: typed,
    current: current,
    rank: rank,
  ),
);

class _ChoiceDialog<T extends Object> extends StatefulWidget {
  const _ChoiceDialog({
    required this.title,
    required this.options,
    required this.label,
    required this.hint,
    required this.empty,
    this.typed,
    this.current,
    this.rank,
  });

  final String title;
  final List<T> options;
  final String Function(T option) label;
  final String hint;

  /// What to say when there is nothing to pick from at all.
  final String empty;

  /// An option made of the name typed, offered where no option has it.
  final T Function(String name)? typed;

  /// What is chosen now.
  final T? current;
  final int Function(T option, String typed)? rank;

  @override
  State<_ChoiceDialog<T>> createState() => _ChoiceDialogState<T>();
}

class _ChoiceDialogState<T extends Object> extends State<_ChoiceDialog<T>> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<T> get _matches {
    final name = _query.trim();
    final needle = name.toLowerCase();
    if (needle.isEmpty) return widget.options;
    final labels = [
      for (final option in widget.options) widget.label(option).toLowerCase(),
    ];
    var found = [
      for (final (index, option) in widget.options.indexed)
        if (labels[index].contains(needle)) option,
    ];
    if (widget.rank case final rank?) {
      found = found.sortedBy<num>((option) => rank(option, needle));
    }
    return [
      ...found,
      if (widget.typed case final typed? when !labels.contains(needle))
        typed(name),
    ];
  }

  void _searched(String query) {
    if (!mounted) return;
    setState(() => _query = query);
  }

  /// Enter picks the one thing left, and does nothing while there is more
  /// than one unless they are ranked: guessing between two repertoires is how
  /// a chapter ends up in the wrong one.
  void _submitted(String _) {
    final matches = _matches;
    final guess = widget.rank != null && _query.trim().isNotEmpty;
    if (matches.length == 1 || guess) _pick(matches.first);
  }

  void _pick(T option) => Navigator.of(context).pop(option);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: DialogContent(
        height: choiceDialogHeight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SearchField(
              controller: _search,
              hint: widget.hint,
              autofocus: true,
              onChanged: _searched,
              onSubmitted: _submitted,
            ),
            const SizedBox(height: Space.s),
            Expanded(child: _list(context)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _list(BuildContext context) {
    final matches = _matches;
    if (matches.isEmpty) {
      return ListMessage(
        widget.options.isEmpty ? widget.empty : 'Nothing matches "$_query".',
        inset: 0,
      );
    }
    return ListView.builder(
      itemCount: matches.length,
      itemBuilder: (context, index) => ListRow(
        selected: matches[index] == widget.current,
        onTap: () => _pick(matches[index]),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            widget.label(matches[index]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}
