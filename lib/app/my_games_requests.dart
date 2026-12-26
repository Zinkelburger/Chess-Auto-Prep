part of 'workspace_requests.dart';

/// What My games has up: the part its column lists, and whether the board is
/// the puzzles' or a game's.
///
/// The part follows what the user does and the board follows the part. On
/// Puzzles a sitting's puzzle is on the board; the games and openings never
/// have the puzzle set beside them, whose games hold the answers. Like
/// `Read | Edit` a part is a side of the mode, so Back does not stop at it,
/// but it brings a place back with the part it was in.
///
/// A complete part of [WorkspaceRequests], whose tickets, history and tabs
/// it goes through.
final class MyGamesRequests {
  MyGamesRequests._(this._requests, this.puzzleSet);

  final WorkspaceRequests _requests;

  /// The file whose games are the puzzles.
  final ChapterRef? puzzleSet;

  /// Goes on with the sitting that waits, if one does; set by the owner of
  /// the puzzles.
  VoidCallback? resumeSitting;

  MyGamesPart _part = MyGamesPart.games;
  MyGamesPart get part => _part;

  /// Whether the puzzles are what is in front of the user.
  bool get puzzling =>
      _requests._mode == Mode.myGames && _part == MyGamesPart.puzzles;

  bool isSet(ChapterRef? source) => source != null && source == puzzleSet;

  /// The user turns the column to [part]. Leaving the puzzles takes the set
  /// off the board, for the game last open; coming to them goes on with the
  /// sitting that waits, and with none leaves the board as it is.
  void turnTo(MyGamesPart part) {
    if (_requests._disposed || !_take(part)) return;
    if (_requests._mode != Mode.myGames) return;
    // What was still on its way to the other part has nowhere to come to.
    if (part == MyGamesPart.puzzles) {
      if (isSet(_requests._session.source)) _requests.cancelPending();
      return resumeSitting?.call();
    }
    _requests.cancelPending();
    _requests.documents.putSetAway();
  }

  /// The document of a tab the user picked decides the part, where the two
  /// would not go together.
  void follow(ChapterRef? source) {
    if (isSet(source)) {
      _take(MyGamesPart.puzzles);
    } else if (source != null && _part == MyGamesPart.puzzles) {
      _take(MyGamesPart.games);
    }
  }

  /// Whether [part] was not up already.
  bool _take(MyGamesPart part) {
    if (part == _part) return false;
    _part = part;
    _requests._partChanged();
    return true;
  }

  /// One of the user's own games on the board, [ply] moves in and seen from
  /// [side]. From the puzzles it comes up among the games, the sitting
  /// waiting as it is, and Back returns to it.
  Future<RequestResult> openGame(
    ChapterRef file, {
    required int game,
    required int ply,
    required Side side,
  }) async {
    final from = _requests._here;
    final solving = puzzling;
    if (solving) _take(MyGamesPart.games);
    final opening = _requests.openGame(file, game: game, ply: ply, side: side);
    final asked = _requests.navigation;
    final result = await opening;
    if (_requests._disposed || !solving) return result;
    if (result is RequestDone) {
      _requests._places.remember(from);
      _requests._partChanged();
    } else if (asked.current) {
      _take(MyGamesPart.puzzles);
    }
    return result;
  }
}
