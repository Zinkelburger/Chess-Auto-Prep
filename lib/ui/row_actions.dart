import 'package:flutter/material.dart';

import 'app_icons.dart';
import 'app_menu.dart';
import 'menu_entry.dart';
import 'tool_button.dart';

/// The `⋯` menu on a row of a list: everything that can be done to that one
/// thing, out of the way until it is wanted.
///
/// One shape for every list in the app — the repertoire list, the chapter
/// outline, the study list — so a row's actions are always in the same place
/// and look the same.
class RowActions extends StatelessWidget {
  const RowActions({
    super.key,
    required this.children,
    this.tooltip = 'Actions',
    this.controller,
    this.extent,
    this.onOpen,
    this.onClose,
  });

  /// The menu's items, usually [rowAction]s; their symbols line up.
  final List<Widget> children;

  /// What the button says it opens, for a list whose rows are not the only
  /// things on the panel.
  final String tooltip;

  /// Opens the menu from elsewhere: a right click on the row it ends.
  final MenuController? controller;

  /// See [ToolButton.extent].
  final Size? extent;

  /// Told as the menu opens and as it closes.
  final VoidCallback? onOpen;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return AppMenu(
      controller: controller,
      onOpen: onOpen,
      onClose: onClose,
      children: alignMenu(children),
      builder: (context, controller, _) => ToolButton(
        icon: AppIcons.more,
        tooltip: tooltip,
        extent: extent,
        onPressed: controller.isOpen ? controller.close : controller.open,
      ),
    );
  }
}

/// A menu entry, off while a change to the catalog is in flight: two catalog
/// writes at once is how a half-applied change happens.
MenuEntry rowAction(
  String label,
  VoidCallback? run, {
  bool busy = false,
  IconData? icon,
  bool? on,
}) => MenuEntry(label, busy ? null : run, icon: icon, on: on);
