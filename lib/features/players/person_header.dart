import 'package:flutter/material.dart';

import '../../chess/players/player.dart';
import '../../ui/app_icons.dart';
import '../../ui/pane_header.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'person_actions.dart';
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
    required this.trailing,
  });

  final Players players;

  /// The id of the person open.
  final String? openId;
  final VoidCallback onBack;
  final ValueChanged<Player> onStep;

  /// The host's control in the corner: the `«` that hides the column.
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final members = players.members;
    final at = members.indexWhere((player) => player.id == openId);
    Widget step(IconData icon, String name, int to) {
      final player = to < 0 || to >= members.length ? null : members[to];
      return ToolButton(
        icon: icon,
        tooltip: player == null ? name : '$name: ${player.name}',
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
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Someone opened and then taken out of the group is no place in it.
          if (at >= 0) ...[
            step(AppIcons.previous, 'Previous player', at - 1),
            Text(
              '${at + 1} of ${members.length}',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            step(AppIcons.next, 'Next player', at + 1),
          ],
          trailing,
        ],
      ),
    );
  }
}

/// The person's name and rating, with everything seldom done to them
/// behind [menu].
class PersonTitle extends StatelessWidget {
  const PersonTitle({super.key, required this.player, required this.menu});

  final Player player;
  final Widget menu;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: Space.m, right: Space.s),
    child: Row(
      children: [
        Expanded(
          child: PersonName(
            player,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        menu,
      ],
    ),
  );
}

/// The prep for the person: their study, and in a group the tick that says
/// it is done.
class PersonPrep extends StatelessWidget {
  const PersonPrep({super.key, required this.player, required this.person});

  final Player player;
  final PersonActions person;

  @override
  Widget build(BuildContext context) {
    final group = person.players.group;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xs),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton(
            onPressed: () => person.onStudy(player),
            child: Text(PersonActions.studyLabel(player)),
          ),
          if (group != null && group.contains(player.id))
            PreparedTick(player: player, group: group, person: person),
        ],
      ),
    );
  }
}
