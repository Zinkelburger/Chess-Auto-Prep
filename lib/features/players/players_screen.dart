import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/players/player.dart';
import '../../ui/app_icons.dart';
import '../../ui/choice_dialog.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/problem_line.dart';
import '../../ui/progress_line.dart';
import '../../ui/row_actions.dart';
import '../../ui/search_field.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'group_dialog.dart';
import 'person_actions.dart';
import 'person_row.dart';
import 'player_dialogs.dart';
import 'players.dart';
import 'players_problem.dart';
import 'saved_games.dart';

/// The page of Players: everyone the user prepares for, or the groups they
/// are collected in for an event, as one dense list. A click opens a person
/// or a group; the page has one filled button, which adds to whatever is
/// listed. The list, its search and how far it is scrolled are as they were
/// when the user comes back from a person.
class PlayersScreen extends StatefulWidget {
  const PlayersScreen({
    super.key,
    required this.players,
    required this.person,
    this.lastOpen,
    required this.onOpen,
    required this.onGroupStudy,
    required this.onTrainGroup,
    required this.onExport,
    required this.onCopy,
  });
  final Players players;
  final PersonActions person;

  /// The id of the person last open, whose row says so.
  final String? lastOpen;
  final ValueChanged<Player> onOpen;
  final ValueChanged<PlayerGroup> onGroupStudy, onTrainGroup, onExport, onCopy;
  @override
  State<PlayersScreen> createState() => _PlayersScreenState();
}

class _PlayersScreenState extends State<PlayersScreen> {
  late final _search = TextEditingController(text: widget.players.query);
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Players get owner => widget.players;
  Future<void> _group({PlayerGroup? old}) =>
      saveGroupFrom(context, owner, old: old);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([owner, widget.person.saved]),
    builder: (context, _) {
      final group = owner.group;
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: playersPageWidth),
          child: Padding(
            padding: const EdgeInsets.all(Space.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                group == null ? _viewSwitch() : _groupHeading(group),
                const SizedBox(height: Space.m),
                _toolbar(group),
                _Notices(players: owner, saved: widget.person.saved),
                Expanded(child: owner.showsGroups ? _groups() : _people()),
              ],
            ),
          ),
        ),
      );
    },
  );

  /// Everyone, or the groups people are collected in for an event.
  Widget _viewSwitch() => Align(
    alignment: Alignment.centerLeft,
    child: Segments<bool>(
      segments: const [
        ButtonSegment(value: false, label: Text('All players')),
        ButtonSegment(value: true, label: Text('Groups')),
      ],
      selected: owner.showingGroups,
      onChanged: (v) {
        if (!mounted) return;
        _search.clear();
        owner.showGroups(v);
      },
    ),
  );

  /// The way back to the groups, then the group's name and what is known of
  /// the event: `2026-10-10 · 5 rounds · 18 players · 5 prepared`.
  Widget _groupHeading(PlayerGroup group) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        ToolButton(
          icon: AppIcons.back,
          tooltip: 'Back to groups',
          onPressed: () {
            _search.clear();
            owner.showGroup(null);
          },
        ),
        const SizedBox(width: Space.s),
        Flexible(
          child: Text(
            group.name,
            style: text.titleMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        // The group's `⋯` sits right after its name, as on a column's
        // header, which leaves the toolbar one line at a desktop width.
        _more(group),
        const SizedBox(width: Space.s),
        Flexible(
          child: Text(
            groupLine(group),
            style: text.bodySmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  /// The search, the one filled button — adding to whatever is listed — and
  /// the few things done to the list as a whole. The rest is behind `⋯`,
  /// which a group keeps beside its name.
  Widget _toolbar(PlayerGroup? group) {
    final blocked = owner.busy || owner.needsRetry;
    final groups = owner.showsGroups;
    final adds = addToList(context, owner, onAdded: widget.onOpen);
    return Wrap(
      spacing: Space.s,
      runSpacing: Space.s,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: playersSearchWidth,
          child: SearchField(
            controller: _search,
            hint: groups ? 'Search groups' : 'Search name, ID or account',
            onChanged: owner.search,
          ),
        ),
        FilledButton.icon(
          onPressed: blocked ? null : adds.run,
          icon: const Icon(AppIcons.add, size: IconSize.action),
          label: Text(adds.label),
        ),
        if (!groups)
          OutlinedButton.icon(
            onPressed: blocked ? null : () => importPlayers(context, owner),
            icon: const Icon(AppIcons.paste, size: IconSize.action),
            label: const Text('Paste players…'),
          ),
        if (group != null) ...[
          TextButton(
            onPressed: () => widget.onGroupStudy(group),
            child: const Text('Open group study'),
          ),
          TextButton(
            onPressed: () => widget.onTrainGroup(group),
            child: const Text('Train group study'),
          ),
        ] else
          _more(group),
      ],
    );
  }

  /// What is done seldom: the group's own entries first, then the
  /// directory's.
  Widget _more(PlayerGroup? group) => RowActions(
    tooltip: 'More actions',
    children: [
      if (group != null) ...[
        rowAction(
          'Edit group…',
          () => _group(old: group),
          busy: owner.busy,
          icon: AppIcons.edit,
        ),
        rowAction(
          'Copy prep sheet',
          () => widget.onCopy(group),
          icon: AppIcons.copy,
        ),
        rowAction(
          'Export prep sheet…',
          () => widget.onExport(group),
          icon: AppIcons.saveCopy,
        ),
        if (group.study.isNotEmpty)
          rowAction(
            'Unlink group study',
            () => owner.unlinkGroupStudy(group),
            busy: owner.busy,
          ),
      ],
      // Only where there is a rating service to ask.
      if (owner.lookupRating != null)
        rowAction(
          'Update US Chess ratings',
          owner.updateRatings,
          busy: owner.lookingUp,
        ),
      rowAction(
        'Refresh',
        owner.load,
        busy: owner.busy,
        icon: AppIcons.refresh,
      ),
    ],
  );

  Widget _groups() {
    final groups = owner.groups
        .where((g) => g.name.toLowerCase().contains(owner.query.toLowerCase()))
        .toList();
    if (groups.isEmpty) {
      return ListMessage(
        owner.query.isNotEmpty
            ? 'Nothing matches "${owner.query}".'
            : 'No groups yet; a group holds an event’s players, its prep '
                  'sheet and a study.',
      );
    }
    return ListView.separated(
      key: const PageStorageKey('groups'),
      itemCount: groups.length,
      separatorBuilder: (context, _) => const Divider(height: 1),
      itemBuilder: (context, i) => _GroupRow(
        group: groups[i],
        busy: owner.busy,
        onOpen: () {
          _search.clear();
          owner.showGroup(groups[i].id);
        },
        onEdit: () => _group(old: groups[i]),
        onRemove: () => _removeGroup(groups[i]),
      ),
    );
  }

  Future<void> _removeGroup(PlayerGroup group) async {
    if (await confirmAction(
          context,
          title: 'Remove group “${group.name}”?',
          message: 'Players, saved games and studies stay in your library.',
          confirm: 'Remove',
        ) &&
        mounted) {
      await owner.removeGroup(group);
    }
  }

  Widget _people() {
    final players = owner.visible;
    if (players.isEmpty) {
      return ListMessage(
        owner.query.isNotEmpty
            ? 'Nothing matches "${owner.query}".'
            : owner.group == null
            ? 'No players yet. Add the player you are preparing for: their '
                  'games come from Lichess, Chess.com, the master games '
                  'database or a PGN.'
            : 'Nobody in this group yet.',
      );
    }
    return ListView.separated(
      key: PageStorageKey('players in ${owner.groupId}'),
      itemCount: players.length,
      separatorBuilder: (context, _) => const Divider(height: 1),
      itemBuilder: (context, i) => PersonRow(
        player: players[i],
        group: owner.group,
        person: widget.person,
        selected: players[i].id == widget.lastOpen,
        onOpen: () => widget.onOpen(players[i]),
      ),
    );
  }
}

/// `2026-10-10 · 5 rounds · 18 players · 5 prepared`: what is known of the
/// event, then how far the prep is.
String groupLine(PlayerGroup group) {
  final players = group.entries.length;
  final prepared = group.entries.where((e) => e['prepared'] == true).length;
  final rounds = group.rounds;
  return [
    if (group.date case final date? when date.isNotEmpty) date,
    if (rounds != null) '$rounds ${rounds == 1 ? 'round' : 'rounds'}',
    '$players ${players == 1 ? 'player' : 'players'}',
    '$prepared prepared',
  ].join(' · ');
}

/// One group: its name over what is known of the event. Opens on a click.
class _GroupRow extends StatelessWidget {
  const _GroupRow({
    required this.group,
    required this.busy,
    required this.onOpen,
    required this.onEdit,
    required this.onRemove,
  });

  final PlayerGroup group;
  final bool busy;
  final VoidCallback onOpen, onEdit, onRemove;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListRow(
      onTap: onOpen,
      height: twoLineRowHeight,
      padding: const EdgeInsets.only(left: Space.m, right: Space.s),
      menuTooltip: 'Group actions',
      menu: [
        rowAction('Edit group…', onEdit, busy: busy, icon: AppIcons.edit),
        rowAction('Remove group…', onRemove, busy: busy, icon: AppIcons.remove),
      ],
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            group.name,
            style: text.bodyMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            groupLine(group),
            style: text.labelSmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// Under the toolbar: the line that says the directory is being read or
/// written, a rating lookup with the way to stop it, files that could not
/// be read, saved games that could not be counted, and a failed save with
/// what can be done about it. The line for
/// the bar is always there, so the list does not move when it shows.
class _Notices extends StatelessWidget {
  const _Notices({required this.players, required this.saved});

  final Players players;
  final SavedGames saved;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.s),
          child: ProgressLine(active: players.busy),
        ),
        if (players.lookupStatus case final status?)
          Row(
            children: [
              Flexible(child: Text(status, style: theme.textTheme.bodySmall)),
              if (players.lookingUp)
                TextButton(
                  onPressed: players.stopLookup,
                  child: const Text('Stop'),
                ),
            ],
          ),
        for (final warning in players.warnings) ProblemLine(warning),
        if (saved.problem case final problem?)
          ProblemLine(
            problem,
            action: OutlinedButton(
              onPressed: () => unawaited(saved.refresh()),
              child: const Text('Try again'),
            ),
          ),
        PlayersProblem(players),
      ],
    );
  }
}

/// The one thing that adds to whatever [players] lists, for its filled
/// button and the Actions menu: a group among the groups, someone saved
/// already in a group, and otherwise a new player, who is then opened
/// ([onAdded]) since getting their games comes next.
({String label, VoidCallback run}) addToList(
  BuildContext context,
  Players players, {
  required ValueChanged<Player> onAdded,
}) {
  if (players.showsGroups) {
    return (
      label: 'New group…',
      run: () => unawaited(saveGroupFrom(context, players)),
    );
  }
  if (players.group case final group?) {
    return (
      label: 'Add players…',
      run: () => unawaited(addToGroup(context, players, group)),
    );
  }
  return (
    label: 'Add player…',
    run: () async {
      final added = await editPlayer(context, players);
      if (added != null) onAdded(added);
    },
  );
}

/// A group made, or [old] changed, from its dialog; the group then shown.
Future<void> saveGroupFrom(
  BuildContext context,
  Players players, {
  PlayerGroup? old,
}) async {
  final group = await editGroup(context, group: old);
  if (!context.mounted || group == null) return;
  if (await players.saveGroup(group, expected: old) && context.mounted) {
    players.showGroup(group.id);
  }
}

/// One of everyone into [group], picked by name.
Future<void> addToGroup(
  BuildContext context,
  Players players,
  PlayerGroup group,
) async {
  final player = await showChoiceDialog<Player>(
    context,
    title: 'Add to ${group.name}',
    options: players.players.where((p) => !group.contains(p.id)).toList(),
    label: (p) => p.name,
    hint: 'Search players',
    empty:
        'Everyone is already in this group. Add a new player from All players.',
  );
  if (player != null && context.mounted) {
    await players.saveGroup(group.member(player.id), expected: group);
  }
}
