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
/// name typed, or nobody while somebody is. The one followed now is marked,
/// and Enter takes the likeliest of the names that match.
Future<void> followPlayerOf(BuildContext context, PgnViewer viewer) async {
  final followed = viewer.followed;
  final name = await showChoiceDialog<String>(
    context,
    title: 'Follow a player',
    options: [
      if (followed != null) nobody,
      if (followed != null && !viewer.players.contains(followed)) followed,
      ...viewer.players,
    ],
    current: followed,
    rank: _likely,
    label: (name) => name,
    hint: 'Search players',
    empty: 'This file names no players.',
    typed: (name) => name,
  );
  if (name != null) viewer.follow(name == nobody ? '' : name);
}

/// How far down [name] is listed for the letters [typed]: one of its words
/// starting with them before one they are only in the middle of, and among
/// equals the player of more games, as the list already is.
int _likely(String name, String typed) {
  if (name == nobody) return 2;
  final words = name.toLowerCase();
  return words.startsWith(typed) ||
          words.contains(RegExp('[ ,.-]${RegExp.escape(typed)}'))
      ? 0
      : 1;
}

/// The choice that follows no player.
const nobody = 'Nobody';
