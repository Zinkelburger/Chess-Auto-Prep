import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/players/player.dart';
import '../../chess/tactics/game_ids.dart';
import '../../ui/theme.dart';
import 'players.dart';

/// How many accounts research found that nobody has linked yet.
int suggestedCount(Player player) {
  final lookup = player.fields['lookup'];
  final candidates = lookup is Map ? lookup['candidates'] : null;
  return candidates is List ? candidates.whereType<Map>().length : 0;
}

/// `2 suggested accounts` where there are some, or null.
String? suggestedAccounts(Player player) {
  final count = suggestedCount(player);
  return count == 0
      ? null
      : '$count suggested ${count == 1 ? 'account' : 'accounts'}';
}

/// What the account research found for a person: each suggested account with
/// the evidence for it and the button that links it. Nothing is linked until
/// the user presses that button; with nothing found there is nothing here.
/// The research's `next_steps` are for the tools that do it.
class PlayerLookup extends StatelessWidget {
  const PlayerLookup({super.key, required this.player, required this.owner});
  final Player player;
  final Players owner;

  @override
  Widget build(BuildContext context) {
    final lookup = player.fields['lookup'];
    if (lookup is! Map) return const SizedBox.shrink();
    final candidates = lookup['candidates'] is List
        ? (lookup['candidates'] as List).whereType<Map>()
        : const <Map>[];
    final small = Theme.of(context).textTheme.labelSmall;
    Widget line(Widget child) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.s),
          child: child,
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (candidates.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Space.m, bottom: Space.xs),
            child: Text('Suggested', style: small),
          ),
        for (final candidate in candidates)
          line(_candidate(context, candidate, lookup)),
      ],
    );
  }

  Widget _candidate(BuildContext context, Map candidate, Map lookup) {
    final theme = Theme.of(context);
    final site = GameSite.online
        .where((s) => s.name == candidate['site'])
        .firstOrNull;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${site?.label ?? candidate['site']} '
                '${candidate['username']}',
                style: bodySmallInk(theme),
              ),
              if (candidate['evidence'] case final evidence?)
                Text('$evidence', style: theme.textTheme.labelSmall),
            ],
          ),
        ),
        const SizedBox(width: Space.s),
        OutlinedButton(
          onPressed:
              owner.busy ||
                  owner.needsRetry ||
                  site == null ||
                  candidate['username'] is! String
              ? null
              : () => _use(candidate, lookup),
          child: const Text('Use'),
        ),
      ],
    );
  }

  void _use(Map candidate, Map lookup) {
    final site = candidate['site'] as String;
    final names =
        player.accounts
            .where((a) => a.site.name == site)
            .map((a) => a.username)
            .toSet()
          ..add(candidate['username'] as String);
    // The owner shows its own busy state and any save error.
    unawaited(
      owner.save(
        player.edited({
          site: names.join(', '),
          'lookup': {
            ...lookup,
            'status': 'account',
            'confirmed': [
              ...switch (lookup['confirmed']) {
                final List confirmed => confirmed,
                null => const [],
                // Kept, not dropped, beside the new one.
                final other => [other],
              },
              {...candidate, 'confirmed_by': 'user'},
            ],
            'candidates': [
              for (final c in lookup['candidates'] as List)
                if (!identical(c, candidate)) c,
            ],
          },
        }),
        expected: player,
      ),
    );
  }
}
