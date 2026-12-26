import '../chess/pgn/game_tree.dart';
import '../features/my_games/my_games_part.dart';
import '../storage/chapter_files.dart';
import '../workspace/document/document_history.dart';
import 'mode.dart';

/// Where the user was, for Back and Forward: the mode, what it had open
/// from its page, and the document on the board and where in it. A place on
/// a page has no document: going back to it leaves the board alone.
final class Place {
  const Place({
    required this.mode,
    this.training = false,
    this.gamesPart,
    this.opened,
    this.openedName,
    this.source,
    this.game,
    this.cursor = const NodePath.root(),
    this.scratch = false,
    this.board,
  });

  final Mode mode;

  /// Whether Repertoires was on Train.
  final bool training;

  /// Which part of My games was up; null in another mode.
  final MyGamesPart? gamesPart;

  /// What the mode had open from its page, by id, and what that is called:
  /// the person in Players. Null for a mode with no page, or on it. A
  /// document with a name of its own here, as the puzzles have, goes by it.
  final String? opened;
  final String? openedName;

  /// The document on the board, or null for none or the analysis board.
  final ChapterRef? source;
  final int? game;
  final NodePath cursor;

  /// Whether the analysis board was up.
  final bool scratch;

  /// Which analysis board was up, when [scratch]: each mode has its own.
  final KeptBoard? board;

  /// The same place in its document, which is now [source].
  Place at(ChapterRef source) => Place(
    mode: mode,
    training: training,
    gamesPart: gamesPart,
    opened: opened,
    openedName: openedName,
    source: source,
    game: game,
    cursor: cursor,
    scratch: scratch,
    board: board,
  );

  /// `My games`, `Repertoires · Najdorf`, `Players · Jane Doe`: what
  /// Back's tooltip names.
  String get label => switch (openedName ?? source?.name) {
    final name? => '${mode.label} · $name',
    null => mode.label,
  };

  bool sameAs(Place other) =>
      other.mode == mode &&
      other.training == training &&
      other.gamesPart == gamesPart &&
      other.opened == opened &&
      other.source == source &&
      other.game == game &&
      other.scratch == scratch &&
      identical(other.board, board);
}

/// The places Back and Forward go to, the next of each last.
final class PlaceHistory {
  /// How many places Back and Forward keep.
  static const limit = 30;

  final back = <Place>[];
  final forward = <Place>[];

  PlaceHistory copy() => PlaceHistory()
    ..back.addAll(back)
    ..forward.addAll(forward);

  /// Keeps where the user is before a jump takes them elsewhere. Going
  /// somewhere new forgets the places Forward had.
  void remember(Place here) {
    if (back.lastOrNull?.sameAs(here) ?? false) back.removeLast();
    back.add(here);
    if (back.length > limit) back.removeAt(0);
    forward.clear();
  }

  /// The documents go by other names now, those [nowAt] has one for.
  void moved(ChapterRef? Function(ChapterRef) nowAt) {
    for (final places in [back, forward]) {
      for (final (i, place) in places.indexed) {
        final to = place.source == null ? null : nowAt(place.source!);
        if (to != null) places[i] = place.at(to);
      }
    }
  }
}
