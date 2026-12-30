import 'game_text.dart';
import 'game_tree.dart';
import 'pgn_issue.dart';
import 'pgn_reader.dart';

/// One game of a chapter file: the line a reader trains and a writer edits.
///
/// The game is the persistent unit, so a line keeps everything a write-back
/// needs — its tags in file order with the endings they had, its own tree
/// (variations included), the marker the file ended it with, the whitespace
/// before its moves and its verbatim source. An untouched line is written
/// back byte for byte; only an edited one is generated again.
final class ChapterLine {
  ChapterLine({
    required this.tags,
    required GameTree? tree,
    required this.text,
    required this.trailer,
    required String? terminator,
    required String separator,
    List<PgnIssue> issues = const [],
  }) : result = tagValue(tags, 'Result') ?? terminator,
       _read = (
         tree: tree,
         terminator: terminator,
         separator: separator,
         issues: issues,
       );

  /// The game [text], which [read] was read from.
  ChapterLine.of(GameRead read, {required this.text, required this.trailer})
    : tags = read.tags,
      result = tagValue(read.tags, 'Result') ?? read.terminator,
      _read = _movesOf(read);

  /// The game [text] with its moves not read yet: [tags] is its header
  /// block ([readHeaders]), and everything below the header — [tree],
  /// [terminator], [separator], [issues] — is read from [text] the first
  /// time one of them is asked for, or handed over by [take]. Only
  /// [result] is worked out at once, so a list can group and search the
  /// games before their moves arrive.
  ///
  /// A file of thousands of games is listed from its headers and shows one
  /// game at a time, so it opens without replaying every move of every game
  /// first. What a line answers is the same either way; only when the work
  /// is done differs.
  ChapterLine.unread({
    required this.tags,
    required this.text,
    required this.trailer,
  }) : result = readListingResult(text, tags);

  ChapterLine._(this.tags, this.text, this.trailer, this.result, this._read);

  /// How the game ended, as a list shows it: its `Result` header, else the
  /// marker after its moves, else null.
  final String? result;

  /// Every line of the game's header block, in file order.
  final List<PgnHeader> tags;

  /// The game's source, with no trailing whitespace.
  final String text;

  /// The whitespace between this game and the next, kept so a file that is
  /// read and written again is unchanged.
  final String trailer;

  /// What is below the header, once read. Set once and never changed.
  _Moves? _read;

  _Moves get _moves => _read ??= _movesOf(readGame(text));

  /// Whether the moves are in hand, so that asking for them costs nothing.
  bool get isRead => _read != null;

  /// Takes [read], which is [readGame] of [text] done somewhere else, so the
  /// moves need not be read here. A line that has its moves keeps them: both
  /// are the same reading of the same text, and whoever holds the first
  /// tree goes on holding the line's tree.
  void take(GameRead read) => _read ??= _movesOf(read);

  /// The game's moves, or null when nothing could read it — a `[FEN]` header
  /// that is not a position. An unread game keeps [text] and is never merged,
  /// edited or generated again, so no edit elsewhere can write over it.
  GameTree? get tree => _moves.tree;

  /// The game-termination marker the file wrote, or null when it wrote none.
  String? get terminator => _moves.terminator;

  /// The whitespace between the header block and the first move.
  String get separator => _moves.separator;

  /// What reading the game could not carry into [tree].
  List<PgnIssue> get issues => _moves.issues;

  /// The same game, separated from whatever follows it by [trailer].
  ///
  /// The whitespace between two games belongs to the place in the file, not
  /// to the game that happens to be there: a game moved to another place
  /// takes neither the blank line that followed it nor the missing newline
  /// at the end of the file.
  ChapterLine spacedBy(String trailer) =>
      ChapterLine._(tags, text, trailer, result, _read);

  /// The same game with a blank line after it, so that one written next
  /// starts its own `[Event ` line.
  ChapterLine get spacedForNext =>
      trailer.endsWith('\n\n') ? this : spacedBy('\n\n');

  /// Whether [tree] holds everything [text] holds.
  ///
  /// Anything reading could not carry — a move that is not legal, a comment
  /// nobody closed, a `%` directive among the moves, a word that is not
  /// anything a game can hold — is one of [issues], and the text it stands
  /// for is still in the file. Generating the game again from [tree] would
  /// delete that text. A game that was not read whole is therefore written
  /// back as its own bytes and nothing else, and an edit that would have to
  /// rewrite it is refused instead.
  bool get isWhole => tree != null && issues.isEmpty;

  /// Whether the game's text ends inside a `{` comment nobody closed. Only a
  /// file's last game can: every game written after it would be read as more
  /// of the comment.
  bool get endsInComment => issues.any((issue) => issue is UnterminatedComment);

  /// The identity every later lookup uses — training progress, rename,
  /// delete: the game's `[LineID]` ([idHeaderAt]).
  String? get lineId {
    final at = idHeaderAt(tags);
    return at < 0 ? null : (tags[at] as PgnTag).value.trim();
  }

  /// What a list calls the line at [index] of its file: its `Event`, where
  /// a line's name is written, else its place in the file.
  String nameAt(int index) {
    final event = tagValue(tags, 'Event')?.trim();
    return event == null || event.isEmpty ? 'Line ${index + 1}' : event;
  }
}

/// What a game holds below its header block.
typedef _Moves = ({
  GameTree? tree,
  String? terminator,
  String separator,
  List<PgnIssue> issues,
});

/// [read] without its tags, which the line holds itself.
_Moves _movesOf(GameRead read) => (
  tree: read.tree,
  terminator: read.terminator,
  separator: read.separator,
  issues: read.issues,
);

/// Where in [tags] the `[LineID]` a game's id comes from is, or -1 for none
/// or a blank one. Of two, the last wins, as it does when a game's headers
/// are read into a map.
int idHeaderAt(List<PgnHeader> tags) {
  final at = tags.lastIndexWhere((tag) => tag is PgnTag && tag.key == 'LineID');
  return at >= 0 && (tags[at] as PgnTag).value.trim().isNotEmpty ? at : -1;
}

/// Whether [a] and [b] are the same games, one for one: what a chapter
/// built again around the same lines — another game of a file put on the
/// board — still is, though the list holding them is new.
bool sameLines(List<ChapterLine> a, List<ChapterLine> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i])) return false;
  }
  return true;
}
