import 'package:flutter/material.dart';

import 'column_top.dart';
import 'list_sizes.dart';
import 'text_scale.dart';
import 'theme.dart';

/// Repertoire navigation shares one column when the workspace needs its room.
/// Both pages stay mounted, retaining searches, selections and scroll positions.
class NavigationPages extends StatefulWidget {
  const NavigationPages({
    super.key,
    required this.list,
    required this.outline,
    this.action,
    this.over,
    this.listLabel = 'Repertoires',
    this.selected,
    this.onSelected,
  }) : assert(selected == null || selected == 0 || selected == 1);

  final Widget list;
  final Widget outline;

  /// The one thing to do with all of it, a `ColumnAction`: at the end of the
  /// tabs' line, or at the foot of a column with no room beside them, for it
  /// comes and goes and must move no row.
  final Widget? action;

  /// What stands over both pages, under the tabs.
  final Widget? over;
  final String listLabel;

  /// Zero selects the repertoire list; one selects its chapters. When omitted,
  /// this widget remembers the selection, starting with the open chapter.
  final int? selected;
  final ValueChanged<int>? onSelected;

  @override
  State<NavigationPages> createState() => _NavigationPagesState();
}

class _NavigationPagesState extends State<NavigationPages> {
  int _selected = 1;

  @override
  void initState() {
    super.initState();
    _selected = widget.selected ?? 1;
  }

  @override
  void didUpdateWidget(NavigationPages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected case final selected?) _selected = selected;
  }

  void _select(int index) {
    if (widget.selected == null) setState(() => _selected = index);
    widget.onSelected?.call(index);
  }

  Widget _tab(BuildContext context, int index, String label) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _selected == index;
    final words = Theme.of(context).textTheme.bodySmall;
    final chosen = words?.copyWith(fontWeight: FontWeight.w600);
    return Flexible(
      // By the width of its word, so that large text cuts neither, and as the
      // chosen one, so that choosing moves neither.
      flex: wordsWidth(context, label, chosen).round(),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          vertical: paneTabInset,
          horizontal: columnTabInset,
        ),
        child: Semantics(
          selected: selected,
          child: Tooltip(
            message: label,
            excludeFromSemantics: true,
            child: TextButton(
              onPressed: () => _select(index),
              style: TextButton.styleFrom(
                foregroundColor: selected
                    ? scheme.onSurface
                    : scheme.onSurfaceVariant,
                backgroundColor: selected ? scheme.surfaceContainerHigh : null,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(paneTabRadius),
                ),
                padding: const EdgeInsets.symmetric(horizontal: Space.xs),
                minimumSize: Size(0, paneTabExtent(context) - 2 * paneTabInset),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: selected ? chosen : words,
              ),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ),
      ),
    );
  }

  /// Whether the action stands beside the tabs in a column [width] wide: by
  /// the room its longest usual words need and not by what it says now, so
  /// that it does not change places as it counts.
  bool _beside(BuildContext context, double width) {
    final words = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600);
    double wide(String label, double around) =>
        wordsWidth(context, label, words) + 2 * around;
    return _start +
            wide(widget.listLabel, Space.xs + columnTabInset) +
            wide('Chapters', Space.xs + columnTabInset) +
            wide('Review 10', columnActionInset) +
            Space.xs <=
        width;
  }

  static const _start = Space.xs + columnTabInset;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) =>
        _pages(context, _beside(context, room.maxWidth)),
  );

  Widget _pages(BuildContext context, bool beside) {
    final tabs = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _tab(context, 0, widget.listLabel),
        _tab(context, 1, 'Chapters'),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The pane tabs' height and inset, so the column's tabs line up with
        // the document tabs beside them.
        Padding(
          padding: const EdgeInsets.only(left: _start, right: Space.xs),
          child: SizedBox(
            height: paneTabExtent(context),
            child: Row(
              children: [
                if (beside) tabs else Flexible(child: tabs),
                if (beside)
                  if (widget.action case final action?)
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: action,
                      ),
                    ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        ?widget.over,
        Expanded(
          child: IndexedStack(
            index: _selected,
            sizing: StackFit.expand,
            children: [
              ExcludeFocus(excluding: _selected != 0, child: widget.list),
              ExcludeFocus(excluding: _selected != 1, child: widget.outline),
            ],
          ),
        ),
        if (!beside)
          if (widget.action case final action?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.m),
              child: Align(
                alignment: Alignment.centerLeft,
                heightFactor: 1,
                child: action,
              ),
            ),
      ],
    );
  }
}
