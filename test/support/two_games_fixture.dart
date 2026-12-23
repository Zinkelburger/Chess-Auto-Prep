import 'dart:io';

import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/storage/my_accounts.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:path/path.dart' as p;

import 'scripted_store.dart';
import 'tactics_fixture.dart';
import 'window_fixture.dart';

String _read(String folder, String name) => File(
  p.join('test', 'fixtures', 'two_game_modes_2.0.8', 'Documents', folder, name),
).readAsStringSync();

/// "Me"'s two saved games: a win as White, and the one before it, a loss as
/// Black with `2... g6?` and `4... Nbc6??`.
final twoSavedGames = _read('games_library', 'lichess_me.pgn');

/// The two puzzles made of the loss, in the order they were played.
final twoPuzzles = _read('tactics_sets', 'Default.pgn');

/// The id of the game both puzzles come from.
const lossId = 'lichess_AbCd1234';

/// A puzzle of no game, after [twoPuzzles].
const customPuzzle = '''

[Event "Default #3"]
[Result "*"]
[FEN "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1"]
[SetUp "1"]

1... d5 2. c4 e6 *
''';

/// Those games saved for "Me" in [w], and [set] the puzzles.
void saveTwoGames(WindowFixture w, {String? set}) {
  w.accounts.accounts[GameSite.lichess] = const Account('Me');
  final puzzles = set ?? '$twoPuzzles$customPuzzle';
  w.store.documents[tacticsRef] = Opened(puzzles, scriptedRevision(puzzles));
  w.store.documents[w.gamesCache.refFor(GameSite.lichess, 'Me')] = Opened(
    twoSavedGames,
    scriptedRevision(twoSavedGames),
  );
}
