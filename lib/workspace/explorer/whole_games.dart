import '../../chess/explorer_answer.dart';
import '../../chess/fen.dart';
import '../../chess/game_filter.dart';
import '../../storage/master_book.dart' show twicGamesListed;
import '../../storage/master_corpus.dart';

/// The master games read whole, for the explorer where TWIC's table of
/// first moves has nothing to say: the games that reach a position at any
/// move, as the Databases page finds them.
final class WholeGames {
  const WholeGames({required this._corpus, required this._path});

  final MasterCorpus _corpus;

  /// `<support>/master_games.db`; null where there is none to keep.
  final String? _path;

  /// What the games played from [fen], with the strongest of them, or null
  /// when they cannot say: none are here, some are not indexed yet, or the
  /// read failed, which its log entry tells. A lookup that [cancel]
  /// overtakes is abandoned.
  Future<ExplorerAnswer?> lookup(
    Fen fen, {
    required bool classicalOnly,
    Future<void>? cancel,
  }) async {
    final path = _path;
    if (path == null) return null;
    final size = _read(await _corpus.size(path));
    if (size == null || size.games == 0 || size.unplaced > 0) return null;
    final found = _read(await _corpus.reaching(path, fen, cancel: cancel));
    if (found == null) return null;
    final filter = CorpusFilter(
      rules: classicalOnly ? classicalGames : GameFilter.none,
      strongestFirst: true,
    );
    final among = found.games;
    final answer = classicalOnly
        ? _read(
            await _corpus.count(path, filter, among: among, cancel: cancel),
          )?.answer
        : found.answer;
    final page = _read(
      await _corpus.search(path, filter, among: among, cancel: cancel),
    );
    if (answer == null || page == null) return null;
    return ExplorerAnswer(
      moves: answer.moves,
      white: answer.white,
      draws: answer.draws,
      black: answer.black,
      whole: true,
      games: [for (final game in page.games.take(twicGamesListed)) _game(game)],
    );
  }

  static T? _read<T>(CorpusResult<T> result) => switch (result) {
    CorpusRead(:final value) => value,
    CorpusFailure() => null,
  };

  static ExplorerGame _game(CorpusGame game) => ExplorerGame(
    id: '${game.id}',
    white: game.white,
    black: game.black,
    whiteElo: game.whiteElo == 0 ? null : game.whiteElo,
    blackElo: game.blackElo == 0 ? null : game.blackElo,
    result: game.result,
    year: game.date.length < 4 ? null : int.tryParse(game.date.substring(0, 4)),
    event: game.event,
  );
}

/// The rule that keeps classical over-the-board games, as TWIC's own
/// `Classical OTB only` does.
final classicalGames = GameFilter(
  rules: [
    HeaderRule(
      field: gameTypeField,
      rule: FilterRule.equals,
      value: gameTypes.first,
    ),
  ],
);
