/// Keeping a line's training id when an edit would otherwise change it.
///
/// A game with no id header is trained under an id worked out from its main
/// line and its place in the file (see [trainingLineIds]). Edit its moves, or
/// take out or move a game above it, and that id changes, so its schedule,
/// streaks and history are left naming a line that is no longer there. The
/// cure is to write the id down: an edit that rewrites, moves or re-places a
/// game with no id header first gives it `[LineID]` with the id it is trained
/// under now. A game's own id header is read before one is worked out, so
/// the progress goes on pointing at it. Of two games
/// carrying one id header only the first with moves is trained under it,
/// so an edit that moves the other one rewrites its header the same way.
///
/// A game the edit leaves where it was keeps its bytes, unless the edit
/// would hand it another game's id: then it is pinned to its own as well.
library;

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';

import 'chapter.dart';
import 'chapter_line.dart';
import 'game_text.dart';
import 'game_tree.dart';
import 'games_written.dart';
import 'pgn_reader.dart';
import 'study.dart';
import 'tree_edit.dart';

/// The id each game of [lines] is trained under, in file order; null for a
/// game with no moves or one nothing could read, which is no line but keeps
/// its place, so the ids of the games after it do not move.
///
/// A game's place is its index in [lines].
List<String?> trainedIds(List<ChapterLine> lines) {
  final claims = [
    for (final (index, line) in lines.indexed)
      if (line.tree case final tree? when tree.children.isNotEmpty)
        (index: index, header: line.lineId, sans: mainLineSpellings(tree))
      else
        null,
  ];
  final ids = trainingLineIds(claims.nonNulls.toList());
  var i = 0;
  return [for (final claim in claims) claim == null ? null : ids[i++]];
}

/// The id each game of [chapter] is trained under, each game placed by its
/// index among the chapter's games.
///
/// Worked out once for a list of games: a course asks for each of its
/// chapters in turn, and an edit for the version before it.
List<String?> trainedIdsOf(Chapter chapter) =>
    _trainedIds[chapter.lines] ??= List.unmodifiable(trainedIds(chapter.lines));

final _trainedIds = Expando<List<String?>>('trained ids');

/// Every id a game of [chapter] is known by: the id header it carries, and
/// the id it is trained under, which for a game with no header is worked
/// out from its moves and its place (see [trainingLineIds]).
///
/// A line added to the chapter must be given none of them. Two games under
/// one id share one review history, and when the game that claimed the id
/// first goes, the other one takes its schedule over.
Set<String> idsInUse(Chapter chapter) => {
  for (final line in chapter.lines) ?line.lineId,
  ...(chapter.lineIds ?? trainedIdsOf(chapter)).nonNulls,
};

/// [line], arriving at [place] among a file's games, carrying an id none of
/// [taken] is: its own when that one is free, else a new one from
/// [newLineId]. The id it keeps or gets joins [taken], so no later line can
/// be given it too. A line with no id header is left as it is: arriving
/// after every game already there, it takes no id from any of them.
ChapterLine withFreeId(ChapterLine line, int place, Set<String> taken) {
  final id = line.lineId;
  final tree = line.tree;
  if (id == null || tree == null || taken.add(id)) return line;
  final fresh = newLineId(mainlineSans(tree), place, taken);
  final written = withIdHeader(line, fresh);
  if (written == null) return line;
  taken.add(fresh);
  return written;
}

/// The main line's moves as the file spells them, which is what an id is
/// worked out from, castling and null moves in one spelling each
/// ([_idSpelling]).
List<String> mainLineSpellings(GameTree tree) {
  final sans = <String>[];
  var children = tree.children;
  while (children.isNotEmpty) {
    final move = children.first;
    sans.add(_idSpelling(move.spelling ?? move.san));
    children = move.children;
  }
  return sans;
}

/// [spelling] as ids are worked out from it: `Z0`,
/// `0000` and `@@@@` are `--`, and castling written with zeros is written
/// with letter O. Chessable exports spell null moves `Z0`, and the ids of
/// their games on disk were worked out in this spelling.
String _idSpelling(String spelling) {
  if (spelling == 'Z0' || spelling == '0000' || spelling == '@@@@') {
    return '--';
  }
  return spelling.startsWith('0') ? spelling.replaceAll('0', 'O') : spelling;
}

/// Whether [after], an edit of [before] placed by [games], can change the
/// id a kept game is trained under: it moved a game or rewrote one. Opened
/// game by game, only a trained file counts ([_trainable]), and a game
/// rewritten in place with its main line and id header as they were keeps
/// its id, so the file's other games are not read to find that out.
bool _mayChangeIds(Chapter before, Chapter after, GamesArranged games) {
  final focused = before.game != null || after.game != null;
  final moved = games.order.indexed.any((game) {
    final (place, from) = game;
    if (from == null || place >= after.lines.length) return false;
    return from != place ||
        games.rewritten.contains(from) &&
            (!focused || !_sameLine(before.lines[from], after.lines[place]));
  });
  // Asked last: it reads the headers of every game of the file, and most
  // edits are a note.
  return moved && (!focused || _trainable(before));
}

/// Whether [a] and [b] are trained under the same id wherever they stand.
bool _sameLine(ChapterLine a, ChapterLine b) {
  final (was, now) = (a.tree, b.tree);
  return was != null &&
      now != null &&
      a.lineId == b.lineId &&
      const ListEquality<String>().equals(
        mainLineSpellings(was),
        mainLineSpellings(now),
      );
}

/// Whether [chapter]'s games are trained: a repertoire, which states its
/// side, or a study whose chapters name theirs.
bool _trainable(Chapter chapter) =>
    statedSide(chapter.preamble) != null ||
    chapter.lines.any((line) => studyTrainingSide(line) != null);

/// [after], an edit of [before] placed by [games], with every game it kept
/// whose id would change carrying the id it was trained under in [before],
/// and the arrangement naming those games as rewritten.
///
/// A game whose id header another game above it also carries is trained
/// under an id worked out from its place, so its header is rewritten to that
/// id too. That holds for a game the edit left alone as well: when the game
/// above it that claimed the id first loses its moves or goes, the one left
/// would take the id, and with it the other line's training history. A
/// game that had no id, having no moves, and would now take one a kept line
/// was trained under is given a new one ([newLineId]) instead.
/// Each pin can change which game claims an id first, so the ids are asked
/// again until the edited games all keep theirs.
///
/// Repertoires (a file with a `// Color:` line) and studies with
/// per-chapter sides are trainable, opened whole or game by game. Other
/// files opened game by game keep the tags they came with.
({Chapter chapter, GamesArranged games}) withIdsPinned(
  Chapter before,
  Chapter after,
  GamesArranged games,
) {
  if (!_mayChangeIds(before, after, games)) {
    return (chapter: after, games: games);
  }
  // Ids are claimed in file order, so an edit can change the id of any game
  // it kept, not only those it wrote. A game it did not write is pinned only
  // while its text is what it was: an undeclared change is the store's to
  // refuse, not this to cover.
  final kept = [
    for (final (place, from) in games.order.indexed)
      if (from != null &&
          place < after.lines.length &&
          (from != place ||
              games.rewritten.contains(from) ||
              (from < before.lines.length &&
                  after.lines[place].text == before.lines[from].text)))
        (place: place, from: from),
  ];
  final was = trainedIdsOf(before);
  final keptIds = {
    for (final from in games.order.nonNulls)
      if (from < was.length) ?was[from],
  };
  final lines = [...after.lines];
  final pinned = <int>{};
  Set<String>? taken;
  for (var changed = true; changed;) {
    changed = false;
    // The ids are read off the games alone; building the chapter around them
    // would merge every game of the file again on each pass.
    final now = trainedIds(lines);
    for (final (:place, :from) in kept) {
      if (pinned.contains(from)) continue;
      final id = from < was.length ? was[from] : null;
      final line = lines[place];
      final ChapterLine? written;
      if (id != null) {
        // A comment or a glyph leaves the main line, and the id, as they
        // were; a game already naming its id gets it once the one above
        // that took it is pinned.
        if (now[place] == id || line.lineId == id) continue;
        written = withIdHeader(line, id);
      } else {
        final claimed = now[place];
        if (claimed == null || !keptIds.contains(claimed)) continue;
        taken ??= {...idsInUse(before), ...idsInUse(after)};
        final fresh = newLineId(mainLineSpellings(line.tree!), place, taken);
        written = withIdHeader(line, fresh);
        if (written != null) taken.add(fresh);
      }
      if (written == null) continue;
      lines[place] = written;
      pinned.add(from);
      changed = true;
    }
  }
  if (pinned.isEmpty) return (chapter: after, games: games);
  return (
    chapter: withLines(after, lines),
    games: GamesArranged(
      order: games.order,
      rewritten: {...games.rewritten, ...pinned},
      before: games.before,
      heading: games.heading,
    ),
  );
}

/// [line] with its id header holding [id], or with `[LineID]` added after
/// its last tag when it has none, its moves' text untouched. Null when the
/// id does not read back as [id], which is refused rather than written.
///
/// The movetext is taken from the line's own bytes rather than written
/// again from its tree, so a line that reading could not take whole still
/// arrives carrying everything it had.
ChapterLine? withIdHeader(ChapterLine line, String id) {
  final at = idHeaderAt(line.tags);
  final List<PgnHeader> tags;
  if (at < 0) {
    final above = line.tags.lastOrNull;
    tags = [
      ...line.tags,
      PgnTag('LineID', id, trailer: above?.trailer ?? '\n'),
    ];
  } else {
    final was = line.tags[at] as PgnTag;
    tags = [...line.tags]..[at] = PgnTag(was.key, id, trailer: was.trailer);
  }
  final written = withHeaders(line, tags);
  return written.lineId == id ? written : null;
}

/// [line] carrying [tags] in place of its own, its moves' text untouched.
///
/// The header block is written as [tags] say, so whitespace the file had
/// between two of its tags, which no header keeps, is not written again —
/// as a game written again through the rewrite gate does not write it.
ChapterLine withHeaders(ChapterLine line, List<PgnHeader> tags) {
  // A game with no headers at all has nothing between them and its moves;
  // the first header needs a line of its own.
  final separator = line.tags.isEmpty ? '\n' : line.separator;
  return ChapterLine(
    tags: List.unmodifiable(tags),
    tree: line.tree,
    text: '${headerText(tags)}$separator${movesOf(line)}',
    trailer: line.trailer,
    terminator: line.terminator,
    separator: separator,
    issues: line.issues,
  );
}

/// The line's movetext exactly as the file has it: its own bytes past the
/// headers and the whitespace after them, found where reading the game
/// found them ([movetextStart]).
String movesOf(ChapterLine line) =>
    line.text.substring(movetextStart(line.text));

/// [tags] as the file writes them, each followed by its own whitespace.
String headerText(List<PgnHeader> tags) {
  final buffer = StringBuffer();
  for (final header in tags) {
    buffer
      ..write(header.text)
      ..write(header.trailer);
  }
  return buffer.toString();
}

/// The `[LineID]` of a game the app makes: its own, owing nothing to its
/// moves or its place, so a line made where a deleted one stood does not
/// take over that one's training history. [seed] names the command that
/// makes it, and the same command run again writes the same id. The dash
/// after `line_` is in no id derived from moves or a hash.
String newVariationId(String seed, int index, Set<String> taken) {
  var attempt = 0;
  while (true) {
    final hash = sha256.convert(utf8.encode('$seed|$index|${attempt++}'));
    final id = 'line_-${base64Url.encode(hash.bytes).substring(0, 21)}';
    if (!taken.contains(id)) return id;
  }
}

/// The `[LineID]` a game written for [sans] at file position [index] gets.
///
/// It is the id a game that carries no id header is trained under —
/// base64url of `"<moves>|<index>"`, truncated to 22 characters after
/// `line_` — so the line keeps its name and the training progress keyed by
/// that name keeps pointing at it.
///
/// Truncation is not collision-free, and two lines sharing one id mix their
/// review histories and let a delete land on the wrong game. An id already
/// in [taken] is therefore replaced by the SHA-256 of the same key, which
/// no shared opening prefix can collide.
String newLineId(List<String> sans, int index, Set<String> taken) {
  final key = '${sans.join(' ')}|$index';
  final short = _shortId(sans, index);
  if (!taken.contains(short)) return short;
  var id = _hashed(key);
  while (taken.contains(id)) {
    id = _hashed('$key|$id');
  }
  return id;
}

String _hashed(String key) =>
    'line_${sha256.convert(utf8.encode(key)).toString().substring(0, 22)}';

/// The id each game of a chapter is trained under, in file order, exactly as
/// the ids existing progress files are keyed by were assigned.
///
/// A game's own id header wins; a game without one gets the short id of its
/// moves and its place in the file (see [newLineId]). The first game to claim
/// an id keeps it, so ids already in the progress files stay valid, and every
/// later claimant is given the SHA-256 id of its moves instead — straight to
/// the hash, never the short id, because the id that clashed may have been a
/// header and the short id may already be saved against another game.
///
/// [games] are the games that have moves, each with its place among all the
/// games of the file: a game nothing could read keeps its place, so the
/// games after it keep their ids.
///
/// For example two header-less games of one move each, `e4` at 0 and `e4` at
/// 1, get two different short ids; two games both tagged `[LineID "x"]` get
/// `x` and a hash.
List<String> trainingLineIds(
  List<({int index, String? header, List<String> sans})> games,
) {
  final taken = <String>{};
  return [
    for (final game in games)
      _claimed(
        game.header ?? _shortId(game.sans, game.index),
        game.sans,
        game.index,
        taken,
      ),
  ];
}

String _claimed(String id, List<String> sans, int index, Set<String> taken) {
  if (taken.add(id)) return id;
  var hashed = _fullId(sans, index);
  while (!taken.add(hashed)) {
    hashed = _fullId([...sans, hashed], index);
  }
  return hashed;
}

String _shortId(List<String> sans, int index) {
  final encoded = base64Url
      .encode(utf8.encode('${sans.join(' ')}|$index'))
      .replaceAll('=', '');
  return 'line_${encoded.length > 22 ? encoded.substring(0, 22) : encoded}';
}

String _fullId(List<String> sans, int index) =>
    _hashed('${sans.join(' ')}|$index');
