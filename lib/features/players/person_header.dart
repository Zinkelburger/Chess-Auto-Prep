import 'package:flutter/material.dart';

import '../../chess/players/player.dart';
import '../../ui/app_icons.dart';
import '../../ui/list_sizes.dart';
import '../../ui/pane_header.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'person_row.dart';
import 'players.dart';

/// What a way back to the list is called: `Back to Club Open`, `Back to all
/// players`.
String backToList(Players players) => players.group == null
    ? 'Back to ${players.listName.toLowerCase()}'
    : 'Back to ${players.listName}';

/// The top of an open person's column: the way back to the list they were
/// opened from, named, and in a group the steps to the player before and
/// after them in it.
class PersonNavigation extends StatelessWidget {
  const PersonNavigation({
    super.key,
    required this.players,
    required this.openId,
    required this.onBack,
    required this.onStep,
  });

  final Players players;

  /// The id of the person open.
  final String? openId;
  final VoidCallback onBack;
  final ValueChanged<Player> onStep;

  @override
  Widget build(BuildContext context) {
    final members = players.members;
    final at = members.indexWhere((player) => player.id == openId);
    Widget step(IconData icon, String name, int to) {
      final player = to < 0 || to >= members.length ? null : members[to];
      return ToolButton(
        icon: icon,
        tooltip: player == null ? name : '$name: ${player.name}',
        extent: const Size(rowMenuWidth, columnButtonSize),
        onPressed: player == null ? null : () => onStep(player),
      );
    }

    return PaneHeader(
      players.listName,
      leading: Padding(
        padding: const EdgeInsets.only(left: Space.xs),
        child: ToolButton(
          icon: AppIcons.back,
          tooltip: backToList(players),
          onPressed: onBack,
        ),
      ),
      // Someone opened and then taken out of the group is no place in it.
      trailing: at < 0
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                step(AppIcons.previous, 'Previous player', at - 1),
                Text(
                  '${at + 1} of ${members.length}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                step(AppIcons.next, 'Next player', at + 1),
              ],
            ),
    );
  }
}

/// The person's name and rating, and the pencil that edits them.
class PersonTitle extends StatelessWidget {
  const PersonTitle({super.key, required this.player, required this.onEdit});

  final Player player;

  /// Null while a save is on its way.
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: Space.m, right: Space.xs),
    child: Row(
      children: [
        Flexible(
          child: Tooltip(
            message: player.name,
            child: PersonName(
              player,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ),
        const SizedBox(width: Space.xs),
        ToolButton(
          icon: AppIcons.edit,
          tooltip: 'Edit player',
          size: IconSize.menu,
          extent: const Size.square(columnButtonSize),
          onPressed: onEdit,
        ),
      ],
    ),
  );
}
