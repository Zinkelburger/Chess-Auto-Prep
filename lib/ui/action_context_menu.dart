import 'package:flutter/material.dart';

import 'app_action.dart';
import 'theme.dart';

/// The same destinations are available on tab labels and tool menu entries.
///
/// The menu appears at once, as the menus opened from the top bar do: no
/// fade or grow. Rows look like those menus' rows, each action's symbol in
/// a fixed slot before its label so the labels line up.
Future<void> showActionContextMenu(
  BuildContext context,
  Offset position,
  List<AppAction> actions,
) async {
  // What is picked runs while the window's overlay is there: the row that
  // asked may be in a menu that has closed by then.
  final window = Overlay.of(context).context;
  final overlay = window.findRenderObject()! as RenderBox;
  final local = overlay.globalToLocal(position);
  final theme = Theme.of(context);
  final iconed = actions.any((action) => action.icon != null);
  final action = await showMenu<VoidCallback>(
    context: context,
    // As far from the left as from the right, so it opens rightwards from
    // the pointer wherever that is, and is only pushed back at the edge.
    position: RelativeRect.fromLTRB(
      local.dx,
      local.dy,
      local.dx,
      overlay.size.height - local.dy,
    ),
    popUpAnimationStyle: AnimationStyle.noAnimation,
    items: [
      for (final action in actions)
        PopupMenuItem(
          value: action.run,
          enabled: action.run != null,
          height: menuRowHeight,
          padding: const EdgeInsets.symmetric(horizontal: Space.l),
          child: Row(
            children: [
              if (iconed) ...[
                SizedBox.square(
                  dimension: IconSize.menu,
                  child: action.icon == null
                      ? null
                      : Icon(
                          action.icon,
                          size: IconSize.menu,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                ),
                const SizedBox(width: Space.m),
              ],
              Flexible(child: Text(action.label)),
            ],
          ),
        ),
    ],
  );
  if (window.mounted) action?.call();
}
