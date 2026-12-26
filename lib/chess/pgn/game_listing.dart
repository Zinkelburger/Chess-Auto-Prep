import 'chapter_grouping.dart';
import 'chapter_line.dart';
import 'collection_player.dart';
import 'game_summary.dart';
import 'game_text.dart';
import 'shown_names.dart';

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
    required this.names,
    required this.details,
    required this.withEco,
    required this.chapterStarts,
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
    final names = PlayerNames([
      for (final header in tags)
        for (final key in const ['White', 'Black']) ?tagValue(header, key),
    ]);
    final rows = List<GameSummary>.unmodifiable([
      for (final (index, line) in lines.indexed)
        _summary(line, index, grouping, names),
    ]);
    final details = grouping.hasChapters
        ? const <GameDetail>[]
        : _details(rows);
    final chapters = sizes.keys.toList();
    return GameListing._(
      player: collectionPlayer(tags),
      players: List.unmodifiable(playerCounts(tags).keys.take(maxPlayers)),
      chapterOf: chapterOf,
      chapterSizes: sizes,
      rows: rows,
      searchTexts: List.unmodifiable(rows.map((game) => game.searchText)),
      names: names,
      details: details,
      withEco:
          details.isNotEmpty && rows.map((game) => game.eco).toSet().length > 1,
      chapterStarts: Map.fromIterables(chapters, sharedStarts(chapters)),
    );
  }

  /// What the second line of each of [rows] says: only what differs from game
  /// to game, and the round where the same two met there more than once. In a
  /// file of one event it is the round alone, and only of a match: elsewhere
  /// the players tell the games apart. Empty when no row has a second line.
  static List<GameDetail> _details(List<GameSummary> rows) {
    bool differ(String Function(GameSummary) said) =>
        rows.map(said).toSet().length > 1;
    final years = differ((game) => game.year);
    final shown = <String, String>{};
    String event(GameSummary game) =>
        shown[game.event] ??= shownEvent(game.event);
    final events = differ(event);
    final met = <(String, String, String), int>{};
    final meetings = [
      for (final game in rows)
        ((game.title.split(' – ')..sort()).join(' – '), game.event, game.year),
    ];
    for (final meeting in meetings) {
      met.update(meeting, (times) => times + 1, ifAbsent: () => 1);
    }
    if (!years && !events) {
      final again = met.values.where((times) => times > 1);
      final match =
          again.fold(0, (sum, times) => sum + times) * 2 > rows.length;
      return match && differ((game) => game.round)
          ? List.unmodifiable([
              for (final game in rows) (place: '', round: game.round),
            ])
          : const [];
    }
    return List.unmodifiable([
      for (final (index, game) in rows.indexed)
        (
          place: [
            if (years && game.year.isNotEmpty) game.year,
            if (events && game.event.isNotEmpty) event(game),
          ].join(' · '),
          round: met[meetings[index]]! > 1 ? game.round : '',
        ),
    ]);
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

  /// What the file's players are called in it.
  final PlayerNames names;

  /// The second line of each of [rows], or empty when the rows have none: in
  /// a course, whose lines are called by their chapters, and where every game
  /// would say the same.
  final List<GameDetail> details;

  /// Whether a row says its opening's code too.
  final bool withEco;

  /// How much of each chapter's title another of them starts with
  /// ([sharedStarts]).
  final Map<String, int> chapterStarts;

  /// A game's row. Under a chapter a course's line is called by its own
  /// title — the header [ChapterGrouping.titleKey] names — rather than
  /// `Chapter – Line` as its player tags would read.
  static GameSummary _summary(
    ChapterLine line,
    int index,
    ChapterGrouping grouping,
    PlayerNames names,
  ) {
    final game = summarizeGame(
      line,
      index: index,
      names: names,
      titled: grouping.hasChapters && !isFinishedResult(line.result),
    );
    if (!grouping.hasChapters) return game;
    final chapter = grouping.titles[index];
    final title = tagValue(line.tags, grouping.titleKey)?.trim() ?? '';
    if (isPlaceholderTitle(title) ||
        title == chapter ||
        !game.title.contains(chapter)) {
      return game.called(game.title, short: _under(chapter, game.shortTitle));
    }
    return game.called(title, short: _under(chapter, title));
  }

  /// [title] without the name of the [chapter] it is listed under, when it
  /// starts with it: the heading over it has said that.
  static String _under(String chapter, String title) {
    if (!title.toLowerCase().startsWith(chapter.toLowerCase())) return title;
    final after = title.substring(chapter.length);
    final rest = after.replaceFirst(_joint, '');
    // `Mainline` does not start with the chapter `Main`.
    return rest.isEmpty || rest.length == after.length ? title : rest;
  }

  static final _joint = RegExp(r'^[\s:,;.|–-]+');
}

/// The second line of a game's row: when and where it was played, and the
/// round where it is needed. Each empty when there is nothing to say.
typedef GameDetail = ({String place, String round});
