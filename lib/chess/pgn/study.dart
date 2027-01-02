import 'package:dartchess/dartchess.dart' show Side;

import '../fen.dart';
import 'chapter_line.dart';
import 'collection_player.dart';
import 'game_summary.dart';
import 'game_text.dart';
import 'game_tree.dart';
import 'move_text.dart';
import 'shown_names.dart';

/// The Lichess study export format, which is what a study file in
/// `Documents/studies/` is: one `.pgn` holding one game per chapter.
///
/// Six tags belong to the study and are written again whenever the chapter
/// they describe is saved — `Event`, `StudyName`, `ChapterName`,
/// `Orientation`, and `FEN` with `SetUp` for a chapter that does not start
/// from the initial position. `Event` is the study's only while it is the
/// `Study: Chapter` Lichess writes for a chapter with none of its own: a
/// game's real event (`Tata Steel`, the club championship) is the
/// chapter's, as it is on Lichess. Every other tag a file carries is the
/// file's, and is written back exactly as it was read.

/// The tags this app writes for itself. A chapter's other tags — `Result`,
/// `ECO`, `Annotator`, whatever else a file brought — are never touched.
const studyOwnedTags = {
  'Event',
  'StudyName',
  'ChapterName',
  'Orientation',
  'FEN',
  'SetUp',
};

/// The token that marks where training starts asking. Training plays the
/// moves before it and asks for this one.
const quizStartMarker = 'tstart';

/// The token that marks where training stops asking.
const quizEndMarker = 'tend';

/// One chapter of a study: which game of the file it is, what it is called
/// and which way its board faces.
final class StudyChapter {
  const StudyChapter({
    required this.index,
    required this.name,
    required this.orientation,
    this.game,
    this.date = '',
    this.followed,
  });

  /// The game's place in the file, counting from zero.
  final int index;

  final String name;

  /// The side the board faces when this chapter is open.
  final Side orientation;

  /// The game it holds, when its tags name both players; null for a chapter
  /// of lines or positions.
  final GameSummary? game;

  /// The day the game was played as the file has it, `2026.07.03`, with `??`
  /// for what is not known; empty when nothing is.
  final String date;

  /// In a study of one player's games, the side they had and whom they
  /// played; null elsewhere and for a chapter with a name of its own.
  final ({Side side, String opponent})? followed;

  /// What the list shows before the name.
  int get ordinal => index + 1;

  /// What the list calls it: the players' names as they are spoken where the
  /// chapter is called by them, however the file writes them.
  String get shownName => shownChapterName(name, game);

  /// What a search looks through, lowercased.
  String get searchText =>
      [name, shownName, ?game?.searchText, date].join(' ').toLowerCase();
}

/// [name], or the players as they are spoken where a chapter with [game] is
/// called by them, however the file writes them.
String shownChapterName(String name, GameSummary? game) =>
    game != null && _byPlayers(name, game) ? game.fullTitle : name;

bool _byPlayers(String name, GameSummary game) =>
    name == game.title || name == _hyphened(game.title);

/// `White - Black`, as Lichess names a game, for this app's `White – Black`.
String _hyphened(String title) => title.replaceFirst(' – ', ' - ');

/// Both players of the game with these [tags], or null.
GameSummary? _gameIn(ChapterLine line, int index) {
  bool named(String key) =>
      (tagValue(line.tags, key) ?? '').replaceAll('?', '').trim().isNotEmpty;
  if (!named('White') || !named('Black')) return null;
  return summarizeGame(
    line,
    index: index,
    // A course's line has its chapter and title where a game has players.
    titled:
        !isFinishedResult(line.result) && tagValue(line.tags, 'Date') == null,
  );
}

/// The name of the study itself: the `StudyName` tag of the first game that
/// has one, else the part of `Event` before the `: ` that Lichess puts the
/// chapter name after, else null.
///
/// A file's own name is what the user sees in the list; this is the name the
/// tags claim, which is what a chapter written again has to repeat.
String? studyNameIn(List<ChapterLine> lines) {
  for (final line in lines) {
    final named = tagValue(line.tags, 'StudyName')?.trim();
    if (named != null && named.isNotEmpty) return named;
  }
  for (final line in lines) {
    final event = tagValue(line.tags, 'Event')?.trim() ?? '';
    final split = event.indexOf(': ');
    if (split > 0) return event.substring(0, split);
  }
  return null;
}

/// Whether every game of [lines] says which side it is seen from, as a
/// study's chapters do. Such a file needs no `// Color:` line: read whole,
/// each chapter is trained from its own side.
bool sidesPerChapter(List<ChapterLine> lines) =>
    lines.isNotEmpty &&
    studyNameIn(lines) != null &&
    lines.every((line) => studyTrainingSide(line) != null);

/// An explicit practice side, falling back to imported Lichess orientation.
/// Missing or invalid metadata needs a choice, not an assumed White side.
Side? studyTrainingSide(ChapterLine line) =>
    switch ((tagValue(line.tags, 'TrainingSide') ??
            tagValue(line.tags, 'Orientation'))
        ?.trim()
        .toLowerCase()) {
      'white' => Side.white,
      'black' => Side.black,
      _ => null,
    };

/// What the chapter at [index] is called: `ChapterName`, else the name after
/// the study's own in `Event`, else the players, else the `Event`, else
/// `Chapter N`. The players come before an event of the game's own, which
/// every round of a tournament has alike.
String studyChapterName(ChapterLine line, {required int index, String? study}) {
  final named = tagValue(line.tags, 'ChapterName')?.trim();
  if (named != null && named.isNotEmpty) return named;
  final event = tagValue(line.tags, 'Event')?.trim() ?? '';
  final peeled = _withoutStudyPrefix(event, study);
  if (peeled != event) return peeled;
  final white = tagValue(line.tags, 'White')?.trim() ?? '';
  final black = tagValue(line.tags, 'Black')?.trim() ?? '';
  // `?` is what a PGN writes where it knows no name; it is not one.
  bool known(String name) => name.replaceAll('?', '').isNotEmpty;
  if (known(white) && known(black)) return '$white - $black';
  if (known(event)) return event;
  return 'Chapter ${index + 1}';
}

String _withoutStudyPrefix(String event, String? study) {
  final split = event.indexOf(': ');
  if (split <= 0 || split + 2 >= event.length) return event;
  final head = event.substring(0, split);
  if (study != null && head != study) return event;
  return event.substring(split + 2).trim();
}

/// Which way the board faces in this chapter: the `Orientation` tag, else
/// the side to move in a set-up position, else White. A study written
/// somewhere else may have no tag at all, and a Black problem set up from a
/// FEN should not open upside down.
Side studyOrientation(ChapterLine line) {
  final tag = tagValue(line.tags, 'Orientation')?.trim().toLowerCase();
  if (tag == 'black') return Side.black;
  if (tag == 'white') return Side.white;
  final fen = tagValue(line.tags, 'FEN');
  if (fen == null) return Side.white;
  return Fen(fen).whiteToMove ? Side.white : Side.black;
}

/// Every chapter of [lines], in file order.
///
/// Kept with [lines]: the list of an open study is asked for at every letter
/// of a search.
List<StudyChapter> studyChapters(List<ChapterLine> lines) =>
    _chapters[lines] ??= List.unmodifiable(_read(lines));

final _chapters = Expando<List<StudyChapter>>('study chapters');

Iterable<StudyChapter> _read(List<ChapterLine> lines) sync* {
  final study = studyNameIn(lines);
  final tags = [for (final line in lines) line.tags];
  final player = collectionPlayer(tags);
  final sides = player == null ? null : PlayerSides(player, tags);
  for (final (index, line) in lines.indexed) {
    final name = studyChapterName(line, index: index, study: study);
    final game = _gameIn(line, index);
    final side = game != null && _byPlayers(name, game)
        ? sides?.of(line.tags)
        : null;
    yield StudyChapter(
      index: index,
      name: name,
      orientation: studyOrientation(line),
      game: game,
      date: (tagValue(line.tags, 'Date') ?? '').trim(),
      followed: side == null
          ? null
          : (side: side, opponent: _spoken(line, side.opposite)),
    );
  }
}

/// The name of the player of [side] in [line]'s game, as it is spoken.
String _spoken(ChapterLine line, Side side) => spokenName(
  (tagValue(line.tags, side == Side.white ? 'White' : 'Black') ?? '').trim(),
);

/// [tags] with the study's own six replaced by what this study says now, and
/// every other tag of the file kept where it was.
///
/// A tag the file already has is replaced in place, so a chapter written
/// again does not have its headers reshuffled; one it does not have is added
/// at the end of the block, before whatever unparsed lines were in it.
List<PgnHeader> withStudyTags(
  List<PgnHeader> tags, {
  required String study,
  required String chapter,
  required Side orientation,
  required Fen root,
  String ending = '\n',
}) {
  final wanted = _studyTags(
    study: study,
    chapter: chapter,
    orientation: orientation,
    root: root,
  );
  final out = <PgnHeader>[];
  final placed = <String>{};
  for (final line in tags) {
    if (line is! PgnTag ||
        !studyOwnedTags.contains(line.key) ||
        (line.key == 'Event' && ownEvent(line.value, study: study))) {
      if (line is PgnTag && line.key == 'Event') placed.add('Event');
      out.add(line);
      continue;
    }
    final replacement = wanted[line.key];
    // A tag this study has nothing to say about — `[FEN]` on a chapter that
    // starts from the initial position — is the file's, and stays.
    if (replacement == null) {
      out.add(line);
      continue;
    }
    placed.add(line.key);
    out.add(PgnTag(line.key, replacement, trailer: line.trailer));
  }
  final trailer = tags.isEmpty ? ending : tags.first.trailer;
  for (final MapEntry(:key, :value) in wanted.entries) {
    if (!placed.contains(key)) out.add(PgnTag(key, value, trailer: trailer));
  }
  return List.unmodifiable(out);
}

/// Whether [event] is a game's own event rather than the `Study: Chapter`
/// the study writes for a chapter without one.
bool ownEvent(String event, {required String study}) {
  final value = event.trim();
  return value.isNotEmpty && value != '?' && !value.startsWith('$study: ');
}

Map<String, String> _studyTags({
  required String study,
  required String chapter,
  required Side orientation,
  required Fen root,
}) => {
  'Event': '$study: $chapter',
  'StudyName': study,
  'ChapterName': chapter,
  'Orientation': orientation == Side.black ? 'black' : 'white',
  if (root != Fen.initial) ...{'FEN': root.value, 'SetUp': '1'},
};

/// One chapter as a whole game, for a study being made or a chapter added to
/// one: [moves] when there are any, from [root]. `*` is the marker a game
/// nobody finished carries.
String newStudyChapterText({
  required String study,
  required String chapter,
  required Side orientation,
  Fen root = Fen.initial,
  String ending = '\n',
  GameTree? moves,
}) {
  final tags = withStudyTags(
    const [],
    study: study,
    chapter: chapter,
    orientation: orientation,
    root: root,
    ending: ending,
  );
  final buffer = StringBuffer();
  for (final tag in tags) {
    buffer
      ..write(tag.text)
      ..write(tag.trailer);
  }
  final movetext = moves == null ? '*' : writeMoveText(moves, terminator: '*');
  return (buffer..write('$ending$movetext')).toString();
}

/// A chapter on its way into a study from somewhere else: a game with the
/// tags it already has, a line from a move tree, a board. The study's own
/// six tags are written for it when it is added. Its other tags travel
/// with it, except the Lichess chapter it was sent to: a copy that kept
/// that would replace the chapter it was copied from when it is sent.
final class ChapterDraft {
  const ChapterDraft({
    required this.name,
    required this.orientation,
    required this.moves,
    this.tags = const [],
    this.result,
    this.keepChapterUrl = false,
  });

  /// What the chapter is called; empty for `Chapter N`.
  final String name;

  final Side orientation;

  /// Its moves, notes and variations, from the position it starts at.
  final GameTree moves;

  /// The game's own header lines, for a chapter made from a game.
  final List<PgnHeader> tags;

  /// The game's termination marker, `1-0` or the like; null for `*`.
  final String? result;

  /// Whether this is the chapter its `[ChapterURL]` names, as one imported
  /// from the file Lichess wrote is, rather than a copy of it.
  final bool keepChapterUrl;

  ChapterDraft named(String name) => ChapterDraft(
    name: name,
    orientation: orientation,
    moves: moves,
    tags: tags,
    result: result,
    keepChapterUrl: keepChapterUrl,
  );
}

/// [draft] as one game of the study [study], called [name].
String studyChapterText(
  ChapterDraft draft, {
  required String study,
  required String name,
  String ending = '\n',
  bool? keepChapterUrl,
  String? lineId,
}) {
  final linked = keepChapterUrl ?? draft.keepChapterUrl;
  final tags = withStudyTags(
    draft.tags,
    study: study,
    chapter: name,
    orientation: draft.orientation,
    root: draft.moves.rootFen,
    ending: ending,
  );
  final buffer = StringBuffer();
  for (final tag in tags) {
    if (!linked && tag is PgnTag && tag.key == 'ChapterURL') {
      continue;
    }
    buffer
      ..write(tag.text)
      ..write(tag.trailer);
  }
  if (lineId != null) buffer.write('${PgnTag('LineID', lineId).text}$ending');
  final result = draft.result ?? '*';
  return (buffer
        ..write(ending)
        ..write(writeMoveText(draft.moves, terminator: result)))
      .toString();
}

/// A study file with one empty chapter in it, which is what a new study is.
String newStudyText({required String study, required String chapter}) =>
    '${newStudyChapterText(study: study, chapter: chapter, orientation: Side.white)}\n';

/// What to call a chapter the user did not name: `Chapter N`, where N is one
/// past however many the study already has, skipping names it is using.
String nextChapterName(List<StudyChapter> chapters) {
  final taken = {for (final chapter in chapters) chapter.name};
  var n = chapters.length + 1;
  while (taken.contains('Chapter $n')) {
    n++;
  }
  return 'Chapter $n';
}
