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
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'edit_player.dart';
import 'group_dialog.dart';
import 'person_actions.dart';
import 'person_row.dart';
import 'players.dart';
import 'players_problem.dart';
import 'players_table.dart';
import 'saved_games.dart';

/// The page of Players: everyone the user prepares for, or the groups they
/// are collected in for an event, as one table. A click opens a person or a
/// group; the page has one filled button, which adds to whatever is listed.
/// What is done with the list as a whole is in the top bar's menus. The
/// list, its search and how far it is scrolled are as they were when the
/// user comes back from a person.
class PlayersScreen extends StatefulWidget {
  const PlayersScreen({
    super.key,
    required this.players,
    required this.person,
    this.lastOpen,
    required this.onOpen,
    required this.onAdded,
    required this.onGroupStudy,
    required this.onTrainGroup,
  });
  final Players players;
  final PersonActions person;

  /// The id of the person last open, whose row says so.
  final String? lastOpen;
  final ValueChanged<Player> onOpen;

  /// Opens somebody added just now.
  final ValueChanged<Player> onAdded;
  final ValueChanged<PlayerGroup> onGroupStudy, onTrainGroup;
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([owner, widget.person.saved]),
    builder: (context, _) {
      final group = owner.group;
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: playersPageWidth * textScaleOf(context),
          ),
          child: Padding(
            padding: const EdgeInsets.all(Space.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (group != null) ...[
                  _groupHeading(group),
                  const SizedBox(height: Space.m),
                ],
                _toolbar(group),
                _Notices(players: owner, saved: widget.person.saved),
                Expanded(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: owner.showsGroups ? _groups() : _people(),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  /// Everyone, or the groups people are collected in for an event.
  Widget _viewSwitch() => Segments<bool>(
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
        const SizedBox(width: Space.m),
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

  /// What is listed and the search in it on the left; on the right a group's
  /// study and the one filled button, which adds to whatever is listed.
  Widget _toolbar(PlayerGroup? group) {
    final blocked = owner.busy || owner.needsRetry;
    final adds = addToList(context, owner, onAdded: widget.onAdded);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: Space.s,
      runSpacing: Space.s,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(
          spacing: Space.l,
          runSpacing: Space.s,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (group == null) _viewSwitch(),
            SizedBox(
              width: playersSearchWidth * textScaleOf(context),
              child: SearchField(
                controller: _search,
                label: 'Search',
                hint: owner.showsGroups
                    ? 'Search groups'
                    : 'Search name, ID or account',
                onChanged: owner.search,
              ),
            ),
          ],
        ),
        Wrap(
          spacing: Space.s,
          runSpacing: Space.s,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (group != null) ...[
              OutlinedButton(
                onPressed: () => widget.onGroupStudy(group),
                child: const Text('Prep study'),
              ),
              OutlinedButton(
                onPressed: () => widget.onTrainGroup(group),
                child: const Text('Train'),
              ),
            ],
            FilledButton.icon(
              onPressed: blocked ? null : adds.run,
              icon: const Icon(AppIcons.add, size: IconSize.action),
              label: Text(adds.label),
            ),
          ],
        ),
      ],
    );
  }

  Widget _groups() {
    final groups = owner.groups
        .where((g) => g.name.toLowerCase().contains(owner.query.toLowerCase()))
        .toList();
    if (groups.isEmpty) return _none('No groups yet.');
    return PlayersTable(
      name: 'groups',
      header: _GroupCells.header(),
      count: groups.length,
      row: (context, i) => _GroupRow(
        group: groups[i],
        busy: owner.busy,
        onOpen: () {
          _search.clear();
          owner.showGroup(groups[i].id);
        },
        onEdit: () => saveGroupFrom(context, owner, old: groups[i]),
        onRemove: () => removeGroupFrom(context, owner, groups[i]),
      ),
    );
  }

  /// Why the list is empty: the search, or [nobody] is in it.
  Widget _none(String nobody) => ListMessage(
    owner.query.isEmpty ? nobody : 'Nothing matches "${owner.query}".',
    inset: 0,
  );

  Widget _people() {
    final players = owner.visible, group = owner.group;
    if (players.isEmpty) {
      return _none(
        group == null ? 'No players yet.' : 'Nobody in this group yet.',
      );
    }
    return PlayersTable(
      name: 'players in ${owner.groupId}',
      header: PersonCells.header(group: group != null),
      count: players.length,
      row: (context, i) => PersonRow(
        player: players[i],
        group: group,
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
  final prepared = _prepared(group);
  final rounds = group.rounds;
  return [
    if (group.date case final date? when date.isNotEmpty) date,
    if (rounds != null) '$rounds ${rounds == 1 ? 'round' : 'rounds'}',
    '$players ${players == 1 ? 'player' : 'players'}',
    if (prepared > 0) '$prepared prepared',
  ].join(' · ');
}

int _prepared(PlayerGroup group) =>
    group.entries.where((e) => e['prepared'] == true).length;

/// One group in the table of them. Opens on a click.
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

  static String _count(int count) => count == 0 ? '' : '$count';

  @override
  Widget build(BuildContext context) => ListRow(
    onTap: onOpen,
    menuTooltip: 'Group actions',
    menu: [
      rowAction('Edit group', onEdit, busy: busy, icon: AppIcons.edit),
      rowAction('Remove group', onRemove, busy: busy, icon: AppIcons.remove),
    ],
    child: _GroupCells(
      name: Text(
        group.name,
        style: Theme.of(context).textTheme.bodyMedium,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      date: PlayersNumber(group.date ?? ''),
      players: PlayersNumber(_count(group.entries.length)),
      prepared: PlayersNumber(_count(_prepared(group))),
    ),
  );
}

/// The cells of one row over groups, and of the header over them.
class _GroupCells extends StatelessWidget {
  const _GroupCells({
    required this.name,
    required this.date,
    required this.players,
    required this.prepared,
  });

  static Widget header() => const _GroupCells(
    name: PlayersHeading('Group'),
    date: PlayersHeading('Date'),
    players: PlayersHeading('Players'),
    prepared: PlayersHeading('Prepared'),
  );

  final Widget name, date, players, prepared;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Align(
          alignment: Alignment.centerLeft,
          heightFactor: 1,
          child: name,
        ),
      ),
      PlayersCell(
        width: playersDateWidth,
        alignment: Alignment.centerLeft,
        child: date,
      ),
      PlayersCell(child: players),
      PlayersCell(width: playersTickWidth, child: prepared),
    ],
  );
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
/// button and the File menu: a group among the groups, and otherwise a
/// player. Somebody new outside a group is then opened ([onAdded]), since
/// their games come next.
({String label, VoidCallback run}) addToList(
  BuildContext context,
  Players players, {
  required ValueChanged<Player> onAdded,
}) {
  if (players.showsGroups) {
    return (
      label: 'New group',
      run: () => unawaited(saveGroupFrom(context, players)),
    );
  }
  final group = players.group;
  return (
    label: 'Add player',
    run: () async {
      if (group != null) return addToGroup(context, players, group);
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

/// [group] gone once the user has said so; its people stay.
Future<void> removeGroupFrom(
  BuildContext context,
  Players players,
  PlayerGroup group,
) async {
  if (await confirmAction(
        context,
        title: 'Remove group “${group.name}”?',
        message: 'Players, saved games and studies stay in your library.',
        confirm: 'Remove',
      ) &&
      context.mounted) {
    await players.removeGroup(group);
  }
}

/// Somebody into [group]: one of everyone, picked by name, or a new player
/// of the name typed, who is asked about first.
Future<void> addToGroup(
  BuildContext context,
  Players players,
  PlayerGroup group,
) async {
  final others = [
    for (final player in players.players)
      if (!group.contains(player.id)) player,
  ];
  var player = await showChoiceDialog<Player>(
    context,
    title: 'Add to ${group.name}',
    options: others,
    label: (p) => others.contains(p) ? p.name : 'New player “${p.name}”',
    hint: 'Search players',
    empty: 'Type a name to add somebody new.',
    typed: Player.create,
  );
  if (player == null || !context.mounted) return;
  if (!others.contains(player)) {
    player = await editPlayer(context, players, name: player.name);
    if (player == null || !context.mounted) return;
  }
  // The group as it is now: a new player was saved meanwhile.
  final now = players.groups.where((g) => g.id == group.id).firstOrNull;
  if (now != null) {
    await players.saveGroup(now.member(player.id), expected: now);
  }
}
