import 'chapter_grouping.dart';
import 'chapter_line.dart';
import 'collection_player.dart';
import 'game_summary.dart';
import 'game_text.dart';

/// What a list says about a file's games: each game's row, the chapters
/// they fall under and the players they are by.
///
/// It stays with the list of games it was made from ([GameListing.of]), so
/// a file gone back to with its games unchanged is not summarised again. A
/// large file's is made on the isolate that reads its headers, and an edit
/// that leaves every header alone keeps all but the edited rows: for a
/// collection of thirty thousand games the whole takes most of a second.
final class GameListing {
  GameListing._({
    required this.player,
    required this.players,
    required this.chapterOf,
    required this.chapterSizes,
    required this.rows,
    required this.searchTexts,
    required this.detailed,
  });

  /// The most players [players] names.
  static const maxPlayers = 50;

  static final _made = Expando<GameListing>('game listing');

  /// The listing [lines] already have, or null.
  static GameListing? madeFor(List<ChapterLine> lines) => _made[lines];

  /// Gives [lines] the [listing] made of them on another isolate.
  static void keep(List<ChapterLine> lines, GameListing listing) =>
      _made[lines] = listing;

  /// What to say about [lines]: what was said of that very list, or of
  /// [before] when only moves and notes changed since, or worked out here.
  factory GameListing.of(
    List<ChapterLine> lines, {
    List<ChapterLine>? before,
  }) => _made[lines] ??=
      (before != null && _saysTheSame(before, lines) ? _made[before] : null) ??
      GameListing._from(lines);

  /// Whether every game of [now] has the headers and the result it had in
  /// [was], which is all a listing reads.
  static bool _saysTheSame(List<ChapterLine> was, List<ChapterLine> now) {
    if (was.length != now.length) return false;
    for (var index = 0; index < now.length; index++) {
      final (a, b) = (was[index], now[index]);
      if (identical(a, b)) continue;
      if (a.result != b.result || !_sameTags(a.tags, b.tags)) return false;
    }
    return true;
  }

  static bool _sameTags(List<PgnHeader> a, List<PgnHeader> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].text != b[i].text) return false;
    }
    return true;
  }

  factory GameListing._from(List<ChapterLine> lines) {
    final tags = [for (final line in lines) line.tags];
    final grouping = groupChapters(
      tags,
      isComplete: (index) => isFinishedResult(lines[index].result),
    );
    final chapterOf = grouping.hasChapters ? grouping.titles : null;
    final sizes = <String, int>{};
    for (final title in chapterOf ?? const <String>[]) {
      sizes[title] = (sizes[title] ?? 0) + 1;
    }
    final rows = List<GameSummary>.unmodifiable([
      for (final (index, line) in lines.indexed)
        _summary(line, index, grouping),
    ]);
    return GameListing._(
      player: collectionPlayer(tags),
      players: List.unmodifiable(playerCounts(tags).keys.take(maxPlayers)),
      chapterOf: chapterOf,
      chapterSizes: sizes,
      rows: rows,
      searchTexts: List.unmodifiable(rows.map((game) => game.searchText)),
      detailed:
          !grouping.hasChapters &&
          rows.map((game) => (game.detail, game.eco)).toSet().length > 1,
    );
  }

  /// The file's player, when one plays in most of its games.
  final String? player;

  /// The file's players, those in the most games first.
  final List<String> players;

  /// Each game's chapter, when the file has chapters; else null.
  final List<String>? chapterOf;
  final Map<String, int> chapterSizes;

  /// One summary per game, in file order.
  final List<GameSummary> rows;

  /// What a search looks through for each of [rows].
  final List<String> searchTexts;

  /// Whether where and when a game was played, and its opening, tell the
  /// games apart. Not in a course, whose lines are called by their chapters,
  /// nor where every game would say the same.
  final bool detailed;

  /// A game's row. Under a chapter a course's line is called by its own
  /// title — the header [ChapterGrouping.titleKey] names — rather than
  /// `Chapter – Line` as its player tags would read.
  static GameSummary _summary(
    ChapterLine line,
    int index,
    ChapterGrouping grouping,
  ) {
    final game = summarizeGame(line, index: index);
    if (!grouping.hasChapters) return game;
    final title = tagValue(line.tags, grouping.titleKey)?.trim() ?? '';
    if (isPlaceholderTitle(title) ||
        title == grouping.titles[index] ||
        !game.title.contains(grouping.titles[index])) {
      return game;
    }
    return game.called(title);
  }
}
