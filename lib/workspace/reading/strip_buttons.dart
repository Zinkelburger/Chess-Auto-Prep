import 'package:flutter/material.dart';

import '../../ui/app_icons.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';

/// Buttons that belong together, joined in one thin outline with a hairline
/// between them: undo and redo, the marks on a move. All of one height, and in
/// less room than they need each gives up as much.
class StripGroup extends StatelessWidget {
  const StripGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _grown(context, glyphButtonExtent),
    child: Material(
      type: MaterialType.transparency,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: Theme.of(context).colorScheme.outline),
        borderRadius: BorderRadius.circular(glyphButtonRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index > 0) const VerticalDivider(width: 1, thickness: 1),
            Flexible(child: child),
          ],
        ],
      ),
    ),
  );
}

/// One button of a [StripGroup]: a mark or a symbol in ink, filled as every
/// chosen thing is while it is [selected], and faint while it can do nothing.
class StripButton extends StatelessWidget {
  const StripButton({
    super.key,
    this.glyph,
    this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected,
    this.opens = false,
  }) : assert((glyph == null) != (icon == null), 'one face');

  final String? glyph;
  final IconData? icon;
  final String tooltip;

  /// Null shows the button off.
  final VoidCallback? onPressed;

  /// Whether the move has this mark; null for a plain button.
  final bool? selected;

  /// Whether it opens a menu of more.
  final bool opens;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = onPressed == null
        ? theme.disabledColor
        : theme.colorScheme.onSurface;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        selected: selected,
        child: Material(
          color: selected ?? false
              ? theme.colorScheme.secondaryContainer
              : Colors.transparent,
          child: InkWell(
            onTap: onPressed,
            hoverColor: hoverTint,
            focusColor: hoverTint,
            child: SizedBox(
              width:
                  _grown(context, glyphButtonExtent) +
                  (opens ? IconSize.menu : 0),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (glyph case final glyph?)
                      Text(
                        glyph,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (icon case final icon?)
                      Icon(icon, size: IconSize.menu, color: ink),
                    if (opens)
                      Icon(AppIcons.expanded, size: IconSize.menu, color: ink),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [extent] at the reader's text size: the outline grows with the words.
double _grown(BuildContext context, double extent) =>
    extent + smallLineHeight * (textScaleOf(context) - 1);
