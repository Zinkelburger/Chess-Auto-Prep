import 'package:flutter/material.dart';

import 'dialog_content.dart';
import 'list_row.dart';
import 'theme.dart';

/// Asks the user to take one of a few [options], each a row that answers
/// it at once, with Cancel under them; the [current] one, when there is one,
/// is marked. Answers null when they back out.
///
/// For a short fixed set (a side, a promotion piece, where held moves go);
/// a long or growing list is `showChoiceDialog`, which can be searched.
Future<T?> showOptionsDialog<T extends Object>(
  BuildContext context, {
  required String title,
  required List<(T, String)> options,
  T? current,
  String? message,
}) => showDialog<T>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(title),
    content: DialogContent(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (message != null) ...[
            Text(message),
            const SizedBox(height: Space.m),
          ],
          for (final (value, label) in options)
            ListRow(
              selected: value == current,
              onTap: () => Navigator.of(context).pop(value),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
    ],
  ),
);

/// Does the one of [ways] the user picks from a dialog called [title], each
/// under the name of what it is done to (`Chapter: Main`); with one way there
/// is nothing to ask. One row of a menu is then enough for renaming, moving or
/// deleting whichever of the open things is meant.
Future<void> chooseWhich(
  BuildContext context, {
  required String title,
  required List<(VoidCallback, String)> ways,
}) async {
  if (ways.length == 1) return ways.single.$1();
  final run = await showOptionsDialog<VoidCallback>(
    context,
    title: title,
    options: ways,
  );
  run?.call();
}
