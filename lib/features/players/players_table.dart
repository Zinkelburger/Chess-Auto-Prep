import 'package:flutter/material.dart';

import '../../ui/list_row.dart';
import '../../ui/list_sizes.dart';
import '../../ui/theme.dart';

/// The one shape of the lists on the Players page: a table in an outline,
/// its columns named over it, a hairline between rows. It is as tall as its
/// rows and scrolls under its header where they are more than fit.
class PlayersTable extends StatelessWidget {
  const PlayersTable({
    super.key,
    required this.name,
    required this.header,
    required this.count,
    required this.row,
  });

  /// What is listed, which keeps how far it is scrolled.
  final String name;

  /// The columns' names, as wide as the cells of a [PlayersCells].
  final Widget header;
  final int count;
  final IndexedWidgetBuilder row;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(readingCardRadius),
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(readingCardRadius),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: rowExtent(context, playersHeaderHeight),
            child: Padding(
              // As a row's words, short of the room for its menu.
              padding: const EdgeInsets.only(
                left: Space.m,
                right: Space.xs + rowMenuWidth,
              ),
              child: header,
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: ListView.separated(
              key: PageStorageKey(name),
              shrinkWrap: true,
              itemCount: count,
              separatorBuilder: (context, _) => const Divider(height: 1),
              itemBuilder: row,
            ),
          ),
        ],
      ),
    ),
  );
}

/// A column's name.
class PlayersHeading extends StatelessWidget {
  const PlayersHeading(this.words, {super.key});
  final String words;
  @override
  Widget build(BuildContext context) => Text(
    words,
    style: Theme.of(context).textTheme.labelSmall,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );
}

/// A number in its column, or nothing: an empty cell says it by itself.
class PlayersNumber extends StatelessWidget {
  const PlayersNumber(this.words, {super.key});
  final String words;
  @override
  Widget build(BuildContext context) => Text(
    words,
    style: monoText.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
    maxLines: 1,
  );
}

/// [child] in a column [width] wide at the normal text size, against its
/// right edge or in its middle.
class PlayersCell extends StatelessWidget {
  const PlayersCell({
    super.key,
    this.width = playersNumberWidth,
    this.alignment = Alignment.centerRight,
    required this.child,
  });
  final double width;
  final AlignmentGeometry alignment;
  final Widget child;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: MediaQuery.textScalerOf(context).scale(width),
    child: Align(alignment: alignment, child: child),
  );
}

/// [child] with the whole facts on hover, where there are any.
class HoverFacts extends StatelessWidget {
  const HoverFacts(this.facts, {super.key, required this.child});
  final String facts;
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      facts.isEmpty ? child : Tooltip(message: facts, child: child);
}
