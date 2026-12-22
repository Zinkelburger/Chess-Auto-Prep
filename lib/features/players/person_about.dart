import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../chess/players/player.dart';
import '../../chess/tactics/game_ids.dart';
import '../../ui/app_icons.dart';
import '../../ui/theme.dart';
import 'person_actions.dart';
import 'player_lookup.dart';

/// `Lichess alexk, alex2 · Chess.com akim · US Chess 12345678`: where a
/// person plays, a site once with every username there.
String accountsLine(Player player) {
  String names(GameSite site) => player.accounts
      .where((a) => a.site == site)
      .map((a) => a.username)
      .join(', ');
  return [
    if (player.accounts.isEmpty) 'No online accounts',
    for (final site in GameSite.values)
      if (names(site) case final names when names.isNotEmpty)
        '${site.label} $names',
    if (player.text('uscf_id').isNotEmpty) 'US Chess ${player.text('uscf_id')}',
  ].join(' · ');
}

/// What is known of the person open, folded into one line that starts with
/// the notes on them: their accounts, the accounts suggested for them, the
/// groups they are in and the studies linked to them.
class PersonAbout extends StatelessWidget {
  const PersonAbout({
    super.key,
    required this.player,
    required this.person,
    required this.open,
    required this.onToggle,
  });

  final Player player;
  final PersonActions person;

  /// Whether the fold is open; the column keeps it from person to person.
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _line(context),
      if (open)
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s),
          child: _details(context),
        ),
    ],
  );

  Widget _line(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final suggested = suggestedAccounts(player);
    final notes = player.text('notes').trim().split('\n').first;
    return Tooltip(
      message: open
          ? 'Hide what is known of them'
          : 'Accounts, notes, '
                'groups and studies',
      child: Semantics(
        expanded: open,
        child: InkWell(
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.m,
              vertical: Space.xs,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    open
                        ? 'About'
                        : [
                            if (notes.isNotEmpty) notes,
                            ?suggested,
                            accountsLine(player),
                          ].join(' · '),
                    style: text.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: Space.xs),
                Icon(
                  open ? AppIcons.showLess : AppIcons.showMore,
                  size: IconSize.action,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _details(BuildContext context) {
    final theme = Theme.of(context);
    final ink = bodySmallInk(theme);
    final notes = player.text('notes').trim();
    final fide = player.text('fide_id');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(accountsLine(player), style: ink),
        if (fide.isNotEmpty) SelectableText('FIDE $fide', style: ink),
        PlayerLookup(player: player, owner: person.players),
        if (notes.isNotEmpty) ...[
          const SizedBox(height: Space.s),
          SelectableText(notes, style: ink),
        ],
        ..._named(theme, 'Groups', [
          for (final group in person.players.groups)
            if (group.contains(player.id)) _group(context, group),
          if (person.otherGroups(player).isNotEmpty)
            TextButton(
              onPressed: person.players.busy
                  ? null
                  : () => person.addToGroup(context, player),
              child: const Text('Add to group…'),
            ),
        ]),
        ..._named(theme, 'Studies', [
          for (final link in player.studies) _study(theme, link),
          TextButton(
            onPressed: () => person.onLink(player),
            child: const Text('Link study…'),
          ),
        ]),
      ],
    );
  }

  /// [things] under their [name]; nothing when there are none.
  List<Widget> _named(ThemeData theme, String name, List<Widget> things) => [
    if (things.isNotEmpty) ...[
      const SizedBox(height: Space.s),
      Text(name, style: theme.textTheme.labelSmall),
      const SizedBox(height: Space.xs),
      Wrap(
        spacing: Space.xs,
        runSpacing: Space.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: things,
      ),
    ],
  ];

  /// A group they are in: a click steps through it from here.
  Widget _group(BuildContext context, PlayerGroup group) => _chip(
    Theme.of(context),
    group.name,
    tooltip: 'Step through ${group.name}',
    onPressed: () => person.players.showGroup(group.id),
    remove: 'Remove from ${group.name}…',
    onRemove: () => person.removeFromGroup(context, player, group),
  );

  Widget _study(ThemeData theme, StudyLink link) => _chip(
    theme,
    link.chapter ?? p.basenameWithoutExtension(link.path),
    onPressed: () => person.onLinkedStudy(link.path, link.chapter),
    remove: 'Unlink study',
    onRemove: () =>
        person.players.save(player.withoutStudy(link), expected: player),
  );

  Widget _chip(
    ThemeData theme,
    String label, {
    String? tooltip,
    required VoidCallback onPressed,
    required String remove,
    required VoidCallback onRemove,
  }) => InputChip(
    label: Text(label),
    labelStyle: bodySmallInk(theme),
    tooltip: tooltip,
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: EdgeInsets.zero,
    labelPadding: const EdgeInsets.only(left: Space.s),
    deleteButtonTooltipMessage: remove,
    onPressed: onPressed,
    onDeleted: person.players.busy ? null : onRemove,
  );
}
