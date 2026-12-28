import 'package:flutter/material.dart';

import '../../chess/players/player.dart';
import '../../chess/tactics/game_ids.dart';
import '../../ui/check_row.dart';
import '../../ui/list_row.dart';
import '../../ui/relative_time.dart';
import '../../ui/theme.dart';
import 'person_actions.dart';
import 'player_lookup.dart';
import 'players_table.dart';
import 'saved_games.dart';

/// One person in the table of everyone or of a group: their name, rating,
/// accounts, how many games are saved and, in a group, whether their prep is
/// done. What is not known is an empty cell. A click opens them; what is
/// done with them is behind a right click.
///
/// In a narrow window the accounts go under the name.
class PersonRow extends StatelessWidget {
  const PersonRow({
    super.key,
    required this.player,
    required this.group,
    required this.person,
    required this.onOpen,
    this.selected = false,
  });

  final Player player;

  /// The group being shown, whose prepared ticks the row carries; null in
  /// the directory.
  final PlayerGroup? group;
  final PersonActions person;
  final VoidCallback onOpen;

  /// Whether they are the person last open.
  final bool selected;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = PersonCells.fits(context, box);
      final name = HoverFacts(idsLine(player), child: _name(context));
      final games = person.saved.of(player);
      final accounts = _accounts(context);
      return ListRow(
        onTap: onOpen,
        selected: selected,
        height: wide ? listRowHeight : twoLineRowHeight,
        menu: person.rowMenu(context, player, group),
        menuTooltip: 'Player actions',
        child: PersonCells(
          wide: wide,
          name: wide || accounts == null
              ? name
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [name, accounts],
                ),
          rating: PlayersNumber(player.text('rating')),
          accounts: accounts,
          games: HoverFacts(
            savedFacts(games, player.files.length),
            child: PlayersNumber(savedCount(games)),
          ),
          prepared: switch (group) {
            final group? => _tick(group),
            null => null,
          },
        ),
      );
    },
  );

  Widget _name(BuildContext context) => Text(
    player.name,
    style: Theme.of(context).textTheme.bodyMedium,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );

  /// The usernames, one that is the same on both sites once, and how many
  /// more are suggested; which site each is on is on hover. Null for none.
  Widget? _accounts(BuildContext context) {
    final names = {
      for (final account in player.accounts)
        account.username.toLowerCase(): account.username,
    }.values;
    final suggested = suggestedCount(player);
    if (names.isEmpty && suggested == 0) return null;
    return HoverFacts(
      [accountLines(player), ?suggestedAccounts(player)].join('\n').trim(),
      child: Text(
        [
          if (names.isNotEmpty) names.join(', '),
          if (suggested > 0) '$suggested suggested',
        ].join(' · '),
        style: Theme.of(context).textTheme.bodySmall,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _tick(PlayerGroup group) => Tooltip(
    message: 'Prepared',
    child: SizedBox.square(
      dimension: Checkbox.width,
      child: Checkbox(
        value: group.prepared(player.id),
        semanticLabel: 'Prepared',
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onChanged: person.players.busy
            ? null
            : (on) => person.players.saveGroup(
                group.member(player.id, prepared: on ?? false),
                expected: group,
              ),
      ),
    ),
  );
}

/// The cells of one row over people, and of the header over them, so that
/// both stand in the same columns.
class PersonCells extends StatelessWidget {
  const PersonCells({
    super.key,
    required this.wide,
    required this.name,
    required this.rating,
    required this.accounts,
    required this.games,
    required this.prepared,
  });

  /// The columns' names; with Prepared in a [group].
  static Widget header({required bool group}) => LayoutBuilder(
    builder: (context, box) => PersonCells(
      wide: fits(context, box),
      name: const PlayersHeading('Player'),
      rating: const PlayersHeading('Rating'),
      accounts: const PlayersHeading('Accounts'),
      games: const PlayersHeading('Games'),
      prepared: group ? const PlayersHeading('Prepared') : null,
    ),
  );

  /// Whether the accounts have a column. Larger text needs the room of a
  /// wider window.
  static bool fits(BuildContext context, BoxConstraints box) =>
      box.maxWidth >= MediaQuery.textScalerOf(context).scale(personRowBreak);

  final bool wide;
  final Widget name, rating, games;

  /// Left out where there are none, and where it is not [wide].
  final Widget? accounts;

  /// Null outside a group, which has no such column.
  final Widget? prepared;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        flex: 2,
        child: Align(
          alignment: Alignment.centerLeft,
          heightFactor: 1,
          child: name,
        ),
      ),
      PlayersCell(child: rating),
      if (wide) ...[
        const SizedBox(width: Space.xl),
        Expanded(
          flex: 3,
          child: Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: accounts,
          ),
        ),
      ],
      PlayersCell(child: games),
      if (prepared case final prepared?) ...[
        const SizedBox(width: Space.m),
        PlayersCell(
          width: playersTickWidth,
          alignment: Alignment.center,
          child: prepared,
        ),
      ],
    ],
  );
}

/// A person's name with the rating beside it, on one line.
class PersonName extends StatelessWidget {
  const PersonName(this.player, {super.key, required this.style});

  final Player player;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final rating = player.text('rating');
    return Row(
      children: [
        Flexible(
          child: Text(
            player.name,
            style: style?.copyWith(fontWeight: FontWeight.w600),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (rating.isNotEmpty) ...[
          const SizedBox(width: Space.s),
          Text(
            rating,
            style: monoText.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

/// Whether [group]'s prep for [player] is done, kept on the group.
class PreparedTick extends StatelessWidget {
  const PreparedTick({
    super.key,
    required this.player,
    required this.group,
    required this.person,
  });

  final Player player;
  final PlayerGroup group;
  final PersonActions person;

  @override
  Widget build(BuildContext context) => CheckRow(
    label: 'Prepared',
    value: group.prepared(player.id),
    onChanged: person.players.busy
        ? null
        : (on) => person.players.saveGroup(
            group.member(player.id, prepared: on),
            expected: group,
          ),
  );
}

/// `US Chess 12641216 · FIDE 2016192`: the numbers a person goes by.
String idsLine(Player player) => [
  if (player.text('uscf_id') case final id when id.isNotEmpty) 'US Chess $id',
  if (player.text('fide_id') case final id when id.isNotEmpty) 'FIDE $id',
].join(' · ');

/// Where a person plays, a site to a line with every username there.
String accountLines(Player player) => [
  for (final site in GameSite.online)
    if ([
          for (final account in player.accounts)
            if (account.site == site) account.username,
        ]
        case final names when names.isNotEmpty)
      '${site.label} ${names.join(', ')}',
].join('\n');

/// How many games of theirs are saved; nothing for none, and until they are
/// counted.
String savedCount(GamesSummary? saved) {
  final games = saved == null ? 0 : saved.downloaded + saved.linked;
  return games == 0 ? '' : '$games';
}

/// `Downloaded 3d ago · 2 PGN files`: where the games counted come from.
String savedFacts(GamesSummary? saved, int files) => [
  if (saved?.fetched case final at?) 'Downloaded ${relativeTime(at)}',
  if (files > 0) '$files PGN ${files == 1 ? 'file' : 'files'}',
].join(' · ');
