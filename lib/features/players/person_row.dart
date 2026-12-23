import 'package:flutter/material.dart';

import '../../chess/players/player.dart';
import '../../ui/check_row.dart';
import '../../ui/list_row.dart';
import '../../ui/relative_time.dart';
import '../../ui/theme.dart';
import 'person_about.dart';
import 'person_actions.dart';
import 'player_lookup.dart';
import 'saved_games.dart';

/// One person in the directory or in a group: who they are, where they
/// play and what is noted of them, then how many games are saved and, in a
/// group, whether their prep is done. A click opens them; the rest is
/// behind the row's `⋯`.
///
/// In a wide window the saved games sit in a column of their own, so the
/// counts of a whole field read down the page; in a narrow one they go
/// under the name.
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
  Widget build(BuildContext context) => ListRow(
    onTap: onOpen,
    selected: selected,
    // As tall as its words: notes and a narrow window add lines.
    height: null,
    padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.s, Space.s),
    menu: person.rowMenu(context, player, group),
    menuTooltip: 'Player actions',
    child: LayoutBuilder(
      // Larger text needs the room of a wider window.
      builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        final prepared = group == null
            ? null
            : SizedBox(
                width: scaler.scale(personPreparedWidth),
                child: PreparedTick(
                  player: player,
                  group: group!,
                  person: person,
                ),
              );
        return box.maxWidth >= scaler.scale(personRowBreak)
            ? Row(
                children: [
                  Expanded(child: _who(context)),
                  const SizedBox(width: Space.l),
                  SizedBox(width: personGamesWidth, child: _games(context)),
                  ?prepared,
                ],
              )
            : Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [_who(context), _games(context)],
                    ),
                  ),
                  ?prepared,
                ],
              );
      },
    ),
  );

  /// The name with the rating beside it, the accounts and the federation
  /// number, and the first line of the notes.
  Widget _who(BuildContext context) {
    final theme = Theme.of(context);
    final notes = player.text('notes').trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PersonName(player, style: theme.textTheme.bodyMedium),
        Text(
          [accountsLine(player), ?suggestedAccounts(player)].join(' · '),
          style: theme.textTheme.bodySmall,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (notes.isNotEmpty)
          Text(
            notes,
            style: bodySmallInk(theme),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
  }

  /// How many games are saved and how fresh, and whether there is a prep
  /// study.
  Widget _games(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    final linked = player.studies.length;
    final studies = [
      if (PersonActions.hasPrep(player)) 'Prep study',
      if (linked > 0) '$linked linked ${linked == 1 ? 'study' : 'studies'}',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          savedLine(person.saved.of(player), player.files.length),
          style: style,
        ),
        if (studies.isNotEmpty) Text(studies, style: style),
      ],
    );
  }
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

/// `412 saved games · 2 PGN files · downloaded 3d ago`; blank until counted,
/// so the row keeps its height when the count arrives.
String savedLine(GamesSummary? saved, int files) {
  if (saved == null) return '';
  final games = saved.downloaded + saved.linked;
  return [
    games == 0
        ? 'No saved games'
        : '$games saved ${games == 1 ? 'game' : 'games'}',
    if (files > 0) '$files PGN ${files == 1 ? 'file' : 'files'}',
    if (saved.fetched case final at?) 'downloaded ${relativeTime(at)}',
  ].join(' · ');
}
