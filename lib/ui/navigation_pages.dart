import 'package:flutter/material.dart';

import 'column_top.dart';
import 'list_fold.dart';
import 'list_sizes.dart';
import 'pane_tabs.dart';
import 'theme.dart';

/// The repertoires and the chapters of the open one, two pages of one column.
/// Both pages stay mounted, retaining searches, selections and scroll positions.
class NavigationPages extends StatefulWidget {
  const NavigationPages({
    super.key,
    required this.list,
    required this.outline,
    this.over,
    this.listLabel = 'Repertoires',
    this.selected,
    this.onSelected,
  }) : assert(selected == null || selected == 0 || selected == 1);

  final Widget list;
  final Widget outline;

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
      child: Semantics(
        selected: selected,
        button: true,
        child: TabFace(
          selected: selected,
          onTap: () => _select(index),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: columnActionInset),
            child: Center(
              child: Tooltip(
                message: label,
                excludeFromSemantics: true,
                child: Text(
                  label,
                  style: (selected ? chosen : words)?.copyWith(
                    color: selected ? scheme.onSurface : null,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
        TabBand(
          child: Padding(
            padding: const EdgeInsets.only(right: Space.xs),
            child: Row(
              children: [
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: tabs),
                ),
                const ListFoldButton(),
              ],
            ),
          ),
        ),
        ?widget.over,
        Expanded(
          // The tabs' line has the way to hide them both.
          child: ListFold(
            hide: null,
            child: IndexedStack(
              index: _selected,
              sizing: StackFit.expand,
              children: [
                ExcludeFocus(excluding: _selected != 0, child: widget.list),
                ExcludeFocus(excluding: _selected != 1, child: widget.outline),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
