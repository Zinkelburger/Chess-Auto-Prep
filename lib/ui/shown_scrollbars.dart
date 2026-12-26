import 'package:flutter/material.dart';

import 'workspace_sizes.dart';

/// Lists and pages under here keep their scrollbar in sight whenever they
/// hold more than they show, so that a low pane says there is more in it.
class ShownScrollbars extends StatelessWidget {
  const ShownScrollbars({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ScrollbarTheme(
    data: ScrollbarTheme.of(context).copyWith(
      thumbVisibility: const WidgetStatePropertyAll(true),
      thickness: const WidgetStatePropertyAll(scrollThumbWidth),
      crossAxisMargin: scrollThumbInset,
      thumbColor: const WidgetStatePropertyAll(scrollThumbColor),
    ),
    child: child,
  );
}
