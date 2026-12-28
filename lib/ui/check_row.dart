import 'package:flutter/material.dart';

import 'list_row.dart';
import 'theme.dart';

/// A tick box and what it turns on, on one line, the whole line clickable.
/// The box itself starts at the row's edge, in line with the words and
/// fields over and under it.
class CheckRow extends StatelessWidget {
  const CheckRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.tooltip,
    this.detail,
  });

  final String label;
  final bool value;

  /// Null while the choice cannot change.
  final ValueChanged<bool>? onChanged;

  /// What the setting does, when its name does not say.
  final String? tooltip;

  /// What is known of the thing ticked, quieter at the end of the line.
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    final row = InkWell(
      onTap: change == null ? null : () => change(!value),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: rowExtent(context, checkRowHeight),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: Checkbox.width,
              child: Checkbox(
                value: value,
                semanticLabel: label,
                onChanged: change == null ? null : (on) => change(on ?? false),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const SizedBox(width: Space.s),
            Flexible(
              fit: detail == null ? FlexFit.loose : FlexFit.tight,
              child: Text(
                label,
                style: detail == null
                    ? Theme.of(context).textTheme.bodySmall
                    : bodySmallInk(Theme.of(context)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (detail case final detail?) ...[
              const SizedBox(width: Space.m),
              Text(detail, style: Theme.of(context).textTheme.labelSmall),
            ],
          ],
        ),
      ),
    );
    return tooltip == null ? row : Tooltip(message: tooltip, child: row);
  }
}
