import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/features/players/person_actions.dart';
import 'package:chess_auto_prep/features/players/players.dart';
import 'package:chess_auto_prep/features/players/saved_games.dart';

import 'window_fixture.dart';

/// What can be done with a person, over the directory of [w] or [players]:
/// the ways out to other modes do nothing unless the test gives one.
PersonActions personActions(
  WindowFixture w, {
  Players? players,
  void Function(Player person)? onStudy,
  void Function(Player person)? onLink,
  void Function(String path, String? chapter)? onLinkedStudy,
  Future<bool> Function(Player person, GamesSummary confirmed)? onDeleteGames,
}) => PersonActions(
  players: players ?? w.parts.players.directory,
  saved: w.parts.players.saved,
  onStudy: onStudy ?? (_) {},
  onLink: onLink ?? (_) {},
  onLinkedStudy: onLinkedStudy ?? (_, _) {},
  onDeleteGames: onDeleteGames ?? (_, _) async => true,
);
