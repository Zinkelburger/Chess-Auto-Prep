import 'package:flutter/material.dart';

import 'list_fold.dart';
import 'list_sizes.dart';
import 'theme.dart';

/// The top row of a list column: what the list is, and at the end of the line
/// the one thing to do with all of it. The rest of what can be done to the
/// whole of it is in the top bar's menus.
///
/// One shape and one height for every column, so a name and its controls are
/// always in the same place whatever mode is open. What narrows the list and
/// what adds to it sit in the `SearchLine` under it.
class PaneHeader extends StatelessWidget {
  const PaneHeader(
    this.title, {
    super.key,
    this.leading,
    this.actions = const [],
    this.trailing,
  });

  final String title;

  /// Before the name: the way back to the list this one was opened from.
  final Widget? leading;

  /// Right after the name: the control that brings the list in or narrows it.
  final List<Widget> actions;

  /// At the end of the line, after [actions]; only the `«` that hides the
  /// column ([ListFold]) comes after it.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: columnLineHeight,
    child: Padding(
      padding: EdgeInsets.only(
        left: leading == null ? Space.m : 0,
        right: Space.xs,
      ),
      child: Row(
        children: [
          ?leading,
          // Room for the controls first: a narrow column cuts the name,
          // which otherwise has all the row leaves it.
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Tooltip(
                    message: title,
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (actions.isNotEmpty) const SizedBox(width: Space.xs),
                ...actions,
              ],
            ),
          ),
          if (trailing case final trailing?) ...[
            const SizedBox(width: Space.xs),
            trailing,
          ],
          const ListFoldButton(),
        ],
      ),
    ),
  );
}

/// A heading inside a list: `Recent files`, a repertoire's name over its
/// deleted chapters. The label style, lined up with the rows under it.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.xs),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelSmall,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

/// How many a list holds, or how many of how many pass its filters
/// (`12 of 340`), on one line over the rows, with the one control that
/// changes it (the way to the filters) at its end.
class CountLine extends StatelessWidget {
  const CountLine(this.words, {super.key, this.action});

  final String words;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      Space.m,
      Space.xs,
      action == null ? Space.m : Space.xs,
      Space.xs,
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            words,
            style: Theme.of(context).textTheme.labelSmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ?action,
      ],
    ),
  );
}
