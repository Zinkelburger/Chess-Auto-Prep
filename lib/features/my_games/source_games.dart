import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../chess/tactics/game_ids.dart';
import '../../chess/tactics/mistake_counts.dart';
import '../../chess/tactics/puzzle.dart';
import '../../chess/tactics/source_game.dart';
import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/document_ref.dart';
import '../../storage/my_accounts.dart';
import '../../storage/my_games_files.dart';
import '../../workspace/latest.dart';
import 'puzzle_trainer.dart';
import 'tactics_set.dart';

/// A game in a file of saved games, and how far into it to open it.
typedef SavedPlaceOfGame = ({ChapterRef file, int game, int ply});

/// What the Game tab shows for the puzzle on the board.
sealed class SourceView {
  const SourceView();
}

/// No puzzle is on the board.
final class NoPuzzleUp extends SourceView {
  const NoPuzzleUp();
}

final class SourceReading extends SourceView {
  const SourceReading();
}

/// The puzzle came from no game the app knows: one made by hand, or one
/// whose set keeps no moves for it.
final class NoSourceGame extends SourceView {
  const NoSourceGame();
}

/// [game], the one [puzzle] was mined from, and the review's [counts] for
/// it when it has them.
final class SourceShown extends SourceView {
  const SourceShown(this.puzzle, this.game, this.counts);

  final Puzzle puzzle;
  final PuzzleGame game;
  final MistakeCounts? counts;
}

/// The games the puzzles were mined from: the saved download each puzzle's
/// `GameId` names, found in the games cache, or — when the cache no longer
/// has it — the game the puzzle's own headers describe.
///
/// It follows the puzzle on the board ([view]) and answers for any puzzle
/// ([gameOf]) for the list's menu. A game found once is kept for the owner's
/// life: a saved game's text does not change under its id. A game the file
/// does not hold is looked for again only once the file has changed.
final class SourceGames extends ChangeNotifier {
  SourceGames({
    required this._trainer,
    required this._set,
    required this._cache,
    required this._accounts,
  }) {
    _trainer.addListener(_trainerChanged);
    _set.addListener(_setChanged);
  }

  final PuzzleTrainer _trainer;
  final TacticsSet _set;
  final GamesCache _cache;
  final AccountStore _accounts;

  /// The games looked up and found, by id: only those, not the whole file.
  final _found = <String, String>{};

  /// What each saved file held when last parsed, by path, so a game it did
  /// not hold is not looked for again until the file changes.
  final _ids = <String, SavedIds>{};

  SourceView _view = const NoPuzzleUp();
  Puzzle? _following;
  final _reads = Latest();

  SourceView get view => _view;

  /// [puzzle]'s game, the saved download when the cache has it.
  Future<PuzzleGame?> gameOf(Puzzle puzzle) async {
    final id = puzzle.gameId;
    return puzzleGame(
      puzzle,
      saved: _found[id] ?? (await _lookUp(id))?.found.text,
    );
  }

  /// Where the saved game [puzzle] was mined from is now, and how many of
  /// its moves come before the puzzle; null when the games of the accounts
  /// in use do not hold it.
  Future<SavedPlaceOfGame?> placeOf(Puzzle puzzle) async {
    final saved = await _lookUp(puzzle.gameId);
    if (saved == null) return null;
    return (
      file: ChapterRef.at(saved.file.path),
      game: saved.found.index,
      ply: puzzleGame(puzzle, saved: saved.found.text)?.mistake ?? 0,
    );
  }

  void _trainerChanged() {
    final puzzle = _trainer.up?.puzzle;
    if (puzzle?.fen == _following?.fen && puzzle?.index == _following?.index) {
      return;
    }
    _following = puzzle;
    unawaited(_follow(puzzle));
  }

  /// The review wrote new counts: the game on view takes them.
  void _setChanged() {
    final view = _view;
    if (view is! SourceShown) return;
    final counts = _set.mistakes.value[view.puzzle.gameId];
    if (counts == view.counts) return;
    _become(SourceShown(view.puzzle, view.game, counts));
  }

  Future<void> _follow(Puzzle? puzzle) async {
    final ticket = _reads.begin();
    if (puzzle == null) return _become(const NoPuzzleUp());
    _become(const SourceReading());
    final game = await gameOf(puzzle);
    if (ticket.overtaken) return;
    _become(
      game == null
          ? const NoSourceGame()
          : SourceShown(puzzle, game, _set.mistakes.value[puzzle.gameId]),
    );
  }

  /// The saved game [gameId] names, from the account of its site or else
  /// from the user's PGN files, which a site's games can come in too; null
  /// when it has no id or neither holds it.
  /// The cache only adds to what the puzzle knows, so a read that fails is
  /// logged and answered with nothing.
  Future<({DocumentRef file, SavedGameFound found})?> _lookUp(
    String gameId,
  ) async {
    if (gameId.isEmpty) return null;
    final site = siteOfId(gameId);
    if (site == null) return null;
    try {
      final accounts = await _accounts.snapshot();
      if (accounts is! AccountsSnapshot) return null;
      for (final from in {site, GameSite.pgn}) {
        final username = accounts.accounts[from]?.username;
        if (username == null) continue;
        final found = await _lookIn(from, username, gameId);
        if (found != null) return found;
      }
    } on Object catch (error) {
      log.w('read the saved game $gameId', error);
    }
    return null;
  }

  Future<({DocumentRef file, SavedGameFound found})?> _lookIn(
    GameSite site,
    String username,
    String gameId,
  ) async {
    final ref = _cache.refFor(site, username);
    final file = ref.path;
    switch (await _cache.lookUp(site, username, gameId, known: _ids[file])) {
      case final SavedGameFound found:
        _ids[file] = found.ids;
        _found[gameId] = found.text;
        return (file: ref, found: found);
      case SavedGameMissing(:final ids?):
        _ids[file] = ids;
      case SavedGameMissing():
        _ids.remove(file);
      case SavedGameUnreadable(:final detail):
        log.w('read the saved game $gameId', detail);
    }
    return null;
  }

  void _become(SourceView view) {
    _view = view;
    notifyListeners();
  }

  @override
  void dispose() {
    _reads.close();
    _trainer.removeListener(_trainerChanged);
    _set.removeListener(_setChanged);
    super.dispose();
  }
}
