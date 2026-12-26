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

  /// The one thing to do with all of it, at the end of the tabs' line; on a
  /// line of its own where the column has no room beside them.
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

  @override
  Widget build(BuildContext context) => Column(
    children: [
      // The pane tabs' height and inset, so the column's tabs line up with
      // the document tabs beside them.
      Padding(
        padding: const EdgeInsets.only(
          left: Space.xs + columnTabInset,
          right: Space.xs,
        ),
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                height: paneTabExtent(context),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _tab(context, 0, widget.listLabel),
                    _tab(context, 1, 'Chapters'),
                  ],
                ),
              ),
              ?widget.action,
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
    ],
  );
}
