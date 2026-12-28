import 'package:flutter/material.dart';

import '../../chess/players/player.dart';
import '../../ui/app_icons.dart';
import '../../ui/choice_dialog.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/row_actions.dart';
import 'edit_player.dart';
import 'player_dialogs.dart';
import 'players.dart';
import 'saved_games.dart';

/// What can be done with one person, the same from their row in the list
/// and from the column they are open in. Each command asks what it has to,
/// then tells the owner; the owners outlive the widgets that ask.
final class PersonActions {
  const PersonActions({
    required this.players,
    required this.saved,
    required this.onStudy,
    required this.onLink,
    required this.onLinkedStudy,
    required this.onDeleteGames,
  });

  final Players players;
  final SavedGames saved;

  /// Opens the person's prep study, made first when they have none.
  final ValueChanged<Player> onStudy;

  /// Asks for a PGN and links it as a study.
  final ValueChanged<Player> onLink;
  final void Function(String path, String? chapter) onLinkedStudy;

  /// Deletes a person's downloads as the summary the user confirmed says;
  /// true when they were deleted.
  final Future<bool> Function(Player person, GamesSummary confirmed)
  onDeleteGames;

  static bool hasPrep(Player player) => player.text('prep_file').isNotEmpty;

  /// What the button that opens the person's prep study is called.
  static String studyLabel(Player player) =>
      hasPrep(player) ? 'Open prep study' : 'New prep study';

  /// The `⋯` menu of [player]'s row, which takes them out of [group] where
  /// the list is a group's and out of the directory where it is everyone.
  List<Widget> rowMenu(
    BuildContext context,
    Player player,
    PlayerGroup? group,
  ) => [
    rowAction(studyLabel(player), () => onStudy(player)),
    _edit(context, player),
    rowAction('Link study', () => onLink(player)),
    ..._seldom(context, player),
    if (group == null)
      _remove(context, player)
    else
      rowAction(
        'Remove from group',
        () => removeFromGroup(context, player, group),
        busy: players.busy,
        icon: AppIcons.remove,
      ),
  ];

  /// The `⋯` menu of the column [player] is open in, with the ways to get
  /// their [games] in the middle. Their studies and groups are in the
  /// column itself.
  List<Widget> openMenu(
    BuildContext context,
    Player player, {
    required List<Widget> games,
  }) => [
    _edit(context, player),
    ...games,
    ..._seldom(context, player),
    _remove(context, player),
  ];

  Widget _edit(BuildContext context, Player player) => rowAction(
    'Edit player',
    () => editPlayer(context, players, player: player),
    busy: players.busy,
    icon: AppIcons.edit,
  );

  Widget _remove(BuildContext context, Player player) => rowAction(
    'Remove player',
    () => remove(context, player),
    busy: players.busy,
    icon: AppIcons.remove,
  );

  /// Offered only where there is something to unlink or delete.
  List<Widget> _seldom(BuildContext context, Player player) => [
    if (hasPrep(player))
      rowAction(
        'Unlink prep study',
        () => players.unlinkPrep(player),
        busy: players.busy,
      ),
    if ((saved.of(player)?.deletable ?? 0) > 0)
      rowAction(
        'Delete saved games',
        () => deleteGames(context, player),
        busy: players.busy || saved.deleting.contains(player.id),
        icon: AppIcons.delete,
      ),
  ];

  /// Takes [player] out of the directory, with their downloads when the
  /// user says so. A person whose downloads could not go stays, so they are
  /// not left behind with nobody to delete them.
  Future<void> remove(BuildContext context, Player player) async {
    final summary = await saved.current(player);
    if (!context.mounted) return;
    final answer = await removePlayer(context, player, saved: summary);
    if (answer == null) return;
    if (answer == Removal.withGames && !await onDeleteGames(player, summary!)) {
      return;
    }
    await players.remove(player);
  }

  Future<void> removeFromGroup(
    BuildContext context,
    Player player,
    PlayerGroup group,
  ) async {
    if (!await confirmAction(
      context,
      title: 'Remove “${player.name}” from “${group.name}”?',
      message: 'Saved games and studies stay on disk.',
      confirm: 'Remove',
    )) {
      return;
    }
    await players.saveGroup(
      group.member(player.id, remove: true),
      expected: group,
    );
  }

  Future<void> deleteGames(BuildContext context, Player player) async {
    final summary = await saved.current(player);
    if (summary == null || summary.deletable == 0 || !context.mounted) return;
    final deleted = summary.deletable;
    if (await confirmAction(
      context,
      title: 'Delete the saved games of “${player.name}”?',
      message: [
        'Moves $deleted downloaded ${deleted == 1 ? 'game' : 'games'} to '
            'the recovery folder and deletes their analysis. Linked PGN '
            'files stay.',
        if (summary.kept.isNotEmpty) keptLine(summary.kept),
      ].join(' '),
      confirm: 'Delete games',
    )) {
      await onDeleteGames(player, summary);
    }
  }

  /// The groups [player] is not in yet.
  List<PlayerGroup> otherGroups(Player player) => [
    for (final group in players.groups)
      if (!group.contains(player.id)) group,
  ];

  /// Puts [player] in a group picked by name.
  Future<void> addToGroup(BuildContext context, Player player) async {
    final group = await showChoiceDialog<PlayerGroup>(
      context,
      title: 'Add “${player.name}” to a group',
      options: otherGroups(player),
      label: (group) => group.name,
      hint: 'Search groups',
      empty: 'No other groups.',
    );
    if (group == null) return;
    await players.saveGroup(group.member(player.id), expected: group);
  }
}
