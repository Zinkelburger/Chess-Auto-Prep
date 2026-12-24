import 'package:flutter/material.dart';

import '../../chess/pgn/game_order.dart';
import '../../ui/choice_dialog.dart';
import '../../ui/options_dialog.dart';
import 'pgn_viewer.dart';

/// Asks for the order the games are listed and walked in.
Future<void> orderGamesOf(BuildContext context, PgnViewer viewer) async {
  final order = await showOptionsDialog<GameOrder>(
    context,
    title: 'Order games',
    options: [for (final order in GameOrder.values) (order, order.label)],
    current: viewer.sort,
  );
  if (order != null) viewer.sortBy(order);
}

/// Asks whose side each game is shown from: one of the file's players, a
/// name typed, or nobody while somebody is.
Future<void> followPlayerOf(BuildContext context, PgnViewer viewer) async {
  final followed = viewer.followed;
  final name = await showChoiceDialog<String>(
    context,
    title: 'Follow a player',
    options: [if (followed != null) nobody, ...viewer.players],
    label: (name) => name,
    hint: 'Search players',
    empty: 'This file names no players.',
    typed: (name) => name,
  );
  if (name != null) viewer.follow(name == nobody ? '' : name);
}

/// The choice that follows no player.
const nobody = 'Nobody';
