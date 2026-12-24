import 'package:flutter/material.dart';

import 'list_row.dart';
import 'theme.dart';

/// A control with its name: the name on the left, the control at the end of
/// the line. A stepper or a typeable choice says nothing about what it sets,
/// so every one in a column or a dialog sits in one of these.
class FieldRow extends StatelessWidget {
  const FieldRow({
    super.key,
    required this.label,
    required this.child,
    this.tooltip,
  });

  final String label;
  final Widget child;

  /// What the setting does, when its name does not say.
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final name = Text(
      label,
      style: Theme.of(context).textTheme.bodySmall,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: rowExtent(context, fieldRowHeight),
      ),
      child: Row(
        children: [
          Expanded(
            child: tooltip == null
                ? name
                : Tooltip(message: tooltip, child: name),
          ),
          const SizedBox(width: Space.s),
          NamedByRow(child: child),
        ],
      ),
    );
  }
}

/// Says that the row a field stands in already names it, so the field does
/// not write its name a second time on its own border. Its name for a
/// screen reader stays.
class NamedByRow extends InheritedWidget {
  const NamedByRow({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NamedByRow>() != null;

  @override
  bool updateShouldNotify(NamedByRow oldWidget) => false;
}
