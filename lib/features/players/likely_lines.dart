import 'dart:math' as math;

import 'package:dartchess/dartchess.dart' show Side;

import '../../chess/fen.dart';
import '../../chess/pgn/game_tree.dart' show MoveNode;
import '../../chess/pgn/tree_edit.dart' show nullMoveSan;
import '../../chess/repertoire_index.dart';
import '../../storage/chapter_files.dart';
import '../../workspace/book/walked_book.dart';
import 'their_games.dart';

/// How many games it takes to say that they play a move: one may be a stray.
/// Of a person with fewer than [scarceGames] every game counts, being all
/// there is to go by.
const _leastPlayed = 2;

/// With fewer games of one colour than this, every reply counts.
const scarceGames = 10;

/// How many ways the book answers are listed: what can be gone over in an
/// evening. As many gaps come on top.
const likelyLinesListed = 8;

/// Ways less likely than this are left out.
const _leastChance = 0.02;

/// How much of what they play from a position its common replies must be for
/// the line to be split into them.
const _mostOfTheirs = 0.6;

/// How much of a line must still be listed once it is split: ways too
/// unlikely for that drop out of it, each a little.
const _mostListed = 0.8;

/// How likely they must be to go on to where a chapter starts, from a position
/// before it, for the position to be on the way there: a stray game that got
/// there is not one.
const _leastOnward = 0.05;

/// A move with fewer lines than one in this many of its repertoire's main
/// move there is an aside, not what the user plays.
const _asideBelow = 5;

/// How deep the walk goes: the games are read to move 20.
const _plies = 40;

/// A chapter of the user's book for the side they will have, its model games
/// left out, and the repertoire it is in.
typedef BookChapter = ({
  ChapterRef ref,
  RepertoireIndex index,
  String repertoire,
});

/// The chapter with the most lines at a position, and its moves to there from
/// its own start. None at the first move, which is every chapter's.
typedef BookSpot = ({ChapterRef chapter, List<String> sans});

/// A reply the person plays that the book does not answer.
final class BookGap {
  const BookGap({
    required this.san,
    required this.before,
    required this.after,
    required this.games,
    required this.place,
  });

  final String san;

  /// The position it is played from, and the one it leaves.
  final Fen before, after;

  /// How many of their games played it.
  final int games;

  /// Where the book has [before]; null at the first move and on the way to a
  /// chapter that starts later.
  final BookSpot? place;
}

/// A way into the user's book that the person takes: the moves up to the one
/// of theirs that the user has to answer.
final class LikelyLine {
  const LikelyLine({
    required this.fen,
    required this.sans,
    required this.last,
    required this.game,
    required this.chance,
    required this.record,
    required this.answered,
    required this.takenUp,
    required this.place,
    required this.bookPly,
    required this.gaps,
  });

  /// The position after their move, the user to play.
  final Fen fen;

  /// The moves to [fen], in the order most of their games had; of a gap,
  /// those that ended with its move.
  final List<String> sans;

  /// The last of them, theirs.
  final PlayedMove last;

  /// The newest of the games with those moves.
  final int? game;

  /// How likely they are to come here when the user plays the moves of the
  /// line: the shares of their replies along it, the user's being certain. Of
  /// lines that part at a move of the user's each has its own.
  final double chance;

  final LikelyRecord record;

  /// Whether the book has a move here. Where it has none the line is a gap.
  final bool answered;

  /// The positions ([Fen.position]) where the book has its lines through
  /// here: this one, also when they all end on it, or those a move of the
  /// user's comes back to. None for a reply it does not have.
  final Set<String> takenUp;

  /// Where the book has this position, or for a gap the one before it.
  final BookSpot? place;

  /// How many plies in the book's longest line through here ends.
  final int bookPly;

  /// Their common replies from here on that the book has no answer to, the
  /// most likely first; of a line that is a gap, itself.
  final List<BookGap> gaps;
}

/// What one colour of their games says about the user's book.
final class LikelyLines {
  const LikelyLines({
    required this.games,
    this.lines = const [],
    this.gaps = 0,
    this._gapsAt = _none,
  });

  /// How many games it is from.
  final int games;

  /// The most likely first: at most [likelyLinesListed] the book answers, and
  /// as many it does not.
  final List<LikelyLine> lines;

  /// How many gaps there are on the lines, listed or not, one on several of
  /// them counted once.
  final int gaps;

  final Set<String> Function(Fen fen) _gapsAt;
  static Set<String> _none(Fen fen) => const {};

  /// Their common replies at [fen], by UCI, that the book has no answer to,
  /// whether or not a line comes there; none at the user's own turn, or
  /// where the book is about something else.
  Set<String> gapsAt(Fen fen) => _gapsAt(fen);
}

/// The likeliest ways the person of [games] goes into [book], the user
/// playing the book's moves: each gone down as far as most of their games
/// still agree, the likeliest split first, until the book would answer more
/// than [likelyLinesListed].
LikelyLines likelyLines(TheirGames games, List<BookChapter> book) {
  if (games.count == 0 || book.isEmpty) {
    return LikelyLines(games: games.count);
  }
  final walk = _Walk(games, book);
  final lines = walk.lines();
  final listed = {
    for (final answered in [true, false])
      ...lines
          .where((line) => line.answered == answered)
          .take(likelyLinesListed),
  };
  return LikelyLines(
    games: games.count,
    lines: [
      for (final line in lines)
        if (listed.contains(line)) line,
    ],
    gaps: {
      for (final line in lines)
        for (final gap in line.gaps) gap.after.position,
    }.length,
    gapsAt: walk.gapsAt,
  );
}

/// A position with the user to play.
final class _Ours {
  _Ours(this.fen, this.sans, this.from, this.uci, this.book);

  final Fen fen;

  /// The moves the walk came here by, and the last of them.
  final List<String> sans;
  final _Theirs? from;
  final String uci;
  final _BookHere book;

  /// The positions after the user's moves here, once worked out.
  List<_Theirs>? next;

  /// The replies the user meets next, once worked out.
  List<_Ours>? onward;
}

/// A move the person plays: in how many games, and where it leads.
typedef _Reply = ({int games, String uci, String san, _Ours to});

/// A position with the person to play, and what they play there.
final class _Theirs {
  _Theirs(this.fen, this.sans, this.book);

  final Fen fen;
  final List<String> sans;
  final _BookHere book;
  int total = 0;
  final replies = <_Reply>[];

  /// The replies the user meets, once worked out.
  List<_Reply>? met;
}

/// The walk through the games and the book together, by position.
///
/// The user's moves are the book's; where it has none written, the ones that
/// come back into it ([WalkedBook.comingBack]). Before a chapter that starts
/// from a position set up the book says nothing, and still the user means to
/// come there: on the way ([TheirGames.wayTo]) their moves are the ones that
/// go there most often. What the person plays that has none of these is a gap.
final class _Walk {
  _Walk(this.games, List<BookChapter> chapters)
    : _chapters = chapters,
      _side = chapters.first.index.side,
      _least = games.count < scarceGames ? 1 : _leastPlayed {
    _ways = [
      for (final start in {for (final chapter in chapters) chapter.index.start})
        if (!start.isAt(Fen.initial.position))
          ?games.wayTo(start, atLeast: _least),
    ];
    _follow(Fen.initial);
  }

  final TheirGames games;
  final List<BookChapter> _chapters;
  final Side _side;

  /// How often they must have played a move for it to say what they play.
  final int _least;
  late final _walked = WalkedBook(
    others: [for (final chapter in _chapters) (chapter.ref, chapter.index)],
  );
  late final List<WayTo> _ways;

  /// The positions on the way to a chapter where the book has nothing else to
  /// play: what they play there instead is a gap in it. Where it has moves of
  /// its own, those are its answer to a game that goes elsewhere. The first
  /// move is always one of them.
  final _onlyWay = <String>{};

  final _books = <String, _BookHere>{};
  final _theirs = <String, _Theirs>{};
  final _ours = <String, _Ours>{};

  _BookHere _bookAt(Fen fen) => _books[fen.position] ??= _BookHere(
    _chapters,
    _walked,
    fen,
    ours: _isOurs(fen),
  );

  bool _isOurs(Fen fen) => fen.whiteToMove == (_side == Side.white);

  /// Whether they come on from [position] to where a chapter starts.
  bool _leadsOn(String position) =>
      _ways.any((way) => (way.chances[position] ?? 0) >= _leastOnward);

  /// The user's moves on the way there from [position].
  Set<String> _ourWay(String position) => {
    for (final way in _ways)
      if ((way.chances[position] ?? 0) >= _leastOnward) ?way.ours[position],
  };

  void _follow(Fen fen) {
    final position = fen.position;
    final starts = fen.isAt(Fen.initial.position);
    if (!starts && !_leadsOn(position) || !_onlyWay.add(position)) return;
    final ours = _isOurs(fen);
    if (ours && _bookAt(fen).answers) {
      _onlyWay.remove(position);
      return;
    }
    for (final uci in ours ? _ourWay(position) : games.movesAt(fen).keys) {
      if (played(fen, uci) case final node?) _follow(node.fen);
    }
  }

  bool _isOnTheWay(_Ours at) => !at.book.answers && _leadsOn(at.fen.position);

  _Ours _oursAt(Fen fen, List<String> sans, {_Theirs? from, String uci = ''}) =>
      _ours[fen.position] ??= _Ours(fen, sans, from, uci, _bookAt(fen));

  _Theirs _theirsAt(Fen fen, List<String> sans) {
    if (_theirs[fen.position] case final seen?) return seen;
    final at = _theirs[fen.position] = _Theirs(fen, sans, _bookAt(fen));
    for (final MapEntry(key: uci, value: count) in games.movesAt(fen).entries) {
      final node = played(fen, uci);
      if (node == null) continue;
      final sans = [...at.sans, node.san];
      at.total += count;
      at.replies.add((
        games: count,
        uci: uci,
        san: node.san,
        to: _oursAt(node.fen, sans, from: at, uci: uci),
      ));
    }
    return at;
  }

  /// The positions after the moves the user plays at [at]. With several to
  /// choose from, not those met too rarely to say how they go on: in fewer
  /// than [scarceGames] games, and not half as often as another one.
  List<_Theirs> _after(_Ours at) => at.next ??= () {
    final all = [
      for (final uci in {...at.book.played, ..._ourWay(at.fen.position)})
        if (played(at.fen, uci) case final node?)
          _theirsAt(node.fen, [...at.sans, node.san]),
    ];
    final most = all.fold(0, (most, their) => math.max(most, their.total));
    return [
      for (final their in all)
        if (their.total >= scarceGames || their.total * 2 >= most) their,
    ];
  }();

  /// Whether a reply is common enough to prepare for: one game in twenty, and
  /// more than a stray. Where a line of the book has ended a single game is
  /// no reason to have gone on, however few there are.
  bool _isCommon(_Reply reply, _Theirs at) {
    final ended = at.book.holds && !at.book.writes;
    return reply.games >= (ended ? _leastPlayed : _least) &&
        reply.games * 20 >= at.total;
  }

  bool _isGap(_Reply reply, _Theirs at) =>
      _isCommon(reply, at) &&
      (at.book.holds || _onlyWay.contains(at.fen.position)) &&
      !_leadsOn(reply.to.fen.position) &&
      !reply.to.book.answers;

  /// The common replies at [at]: those the user has a move against, and the
  /// gaps. On the way to a chapter the ones that go there, however rare each
  /// is.
  List<_Reply> _met(_Theirs at) => at.met ??= () {
    bool follows(_Reply reply) =>
        reply.to.book.answers || _isOnTheWay(reply.to);
    final common = [
      for (final reply in at.replies)
        if (_isCommon(reply, at) && follows(reply) || _isGap(reply, at)) reply,
    ];
    return common.any(follows) || !_leadsOn(at.fen.position)
        ? common
        : [
            ...common,
            for (final reply in at.replies)
              if (reply.games >= _least && follows(reply)) reply,
          ];
  }();

  Set<String> gapsAt(Fen fen) => _isOurs(fen)
      ? const {}
      : {
          for (final at in [_theirsAt(fen, const [])])
            for (final reply in at.replies)
              if (_isGap(reply, at)) reply.uci,
        };

  /// The replies the user meets after [at], those on the way to a chapter
  /// followed to where it starts.
  List<_Ours> _onward(_Ours at) => at.onward ??= () {
    at.onward = const [];
    return {for (final their in _after(at)) ..._metAt(their)}.toList();
  }();

  /// What the user meets at [at], the ways to a chapter followed to where it
  /// starts.
  Set<_Ours> _metAt(_Theirs at) => {
    for (final reply in _met(at))
      if (_isOnTheWay(reply.to)) ..._onward(reply.to) else reply.to,
  };

  List<LikelyLine> lines() {
    final start = _isOurs(Fen.initial)
        ? _onward(_oursAt(Fen.initial, const []))
        : _metAt(_theirsAt(Fen.initial, const []));
    var rows = start.toList();
    final settled = <_Ours>{};
    // One come to by another order once it was split is listed already.
    final gone = <_Ours>{};
    while (true) {
      rows.sort((a, b) => _chance(b).compareTo(_chance(a)));
      final at = rows.where((row) => !settled.contains(row)).firstOrNull;
      if (at == null) break;
      final split = _split(at);
      final next = {
        for (final row in rows)
          if (row != at) row,
        for (final row in split ?? const <_Ours>[])
          if (!gone.contains(row)) row,
      };
      final answered = next
          .where((row) => row.book.answers && _chance(row) >= _leastChance)
          .length;
      if (split == null || answered > likelyLinesListed) {
        settled.add(at);
      } else {
        gone.add(at);
        rows = next.toList();
        // Two ways that came together leave room for one there was none for.
        settled.clear();
      }
    }
    // One that mostly comes out of another by a further order of moves is on
    // that one's line.
    rows = [
      for (final row in rows)
        if (_chance(row) >= _leastChance)
          if (_chanceBeside(row, rows.toSet()) >= _leastChance) row,
    ];
    return [for (final row in rows) _line(row, _chance(row))];
  }

  /// The common replies to the user's moves at [at], or null where it
  /// stands as it is: their games thin out, or the book ends, after every one
  /// of those moves.
  List<_Ours>? _split(_Ours at) {
    if (!at.book.answers || at.fen.ply >= _plies) return null;
    final after = _after(at);
    if (!after.any((their) => _agree(their, at) && !_ended(their))) return null;
    final replies = {for (final their in after) ..._metAt(their)};
    // Back in a position already gone through: it would go round.
    return replies.any((reply) => reply.fen.ply <= at.fen.ply)
        ? null
        : replies.toList();
  }

  /// Whether most of what they play at [their], after a move of the user's at
  /// [at], would be listed.
  bool _agree(_Theirs their, _Ours at) {
    final games = _met(their).fold(0, (sum, reply) => sum + reply.games);
    if (games == 0 || games < their.total * _mostOfTheirs) return false;
    final listed = _metAt(
      their,
    ).map(_chance).where((chance) => chance >= _leastChance);
    return listed.fold(0.0, (sum, chance) => sum + chance) >=
        _chance(at) * _mostListed;
  }

  /// Whether the book's lines stop at [their] and their games go on.
  bool _ended(_Theirs their) =>
      !their.book.writes && _met(their).any((reply) => _isGap(reply, their));

  final _chances = <_Ours, double>{};

  /// The likelihood of [target] when the user plays for it.
  double _chance(_Ours target) =>
      _chances[target] ??= _chanceBeside(target, const {});

  /// [_chance], but for the games that go through one of [others] first. What
  /// they go on with after a move of the user's that one game had, that game
  /// does not say.
  double _chanceBeside(_Ours target, Set<_Ours> others) {
    final seen = <_Theirs, double>{};
    late final double Function(_Ours) ours;
    double theirs(_Theirs at) {
      if (seen[at] case final known?) return known;
      seen[at] = 0;
      return seen[at] = at.replies.fold(
        0.0,
        (sum, reply) => reply.games < _least
            ? sum
            : sum + reply.games / at.total * ours(reply.to),
      );
    }

    double best(List<_Theirs> after) =>
        after.fold(0.0, (best, at) => math.max(best, theirs(at)));
    ours = (at) {
      if (at == target) return 1;
      if (at.fen.ply >= target.fen.ply || others.contains(at)) return 0;
      return best(_after(at));
    };
    return _isOurs(Fen.initial)
        ? ours(_oursAt(Fen.initial, const []))
        : theirs(_theirsAt(Fen.initial, const []));
  }

  LikelyLine _line(_Ours at, double chance) {
    final from = at.from!;
    final played = (from: from.fen, uci: at.uci);
    // A gap is the move that is missing its answer, so it is the last one.
    final order = games.orderTo(at.fen, last: at.book.answers ? null : played);
    return LikelyLine(
      fen: at.fen,
      sans: order?.sans ?? at.sans,
      last: order?.last ?? played,
      game: order?.game,
      chance: chance,
      record: games.at(at.fen),
      answered: at.book.answers,
      takenUp: at.book.takenUp,
      place: at.book.answers ? at.book.place : from.book.place,
      bookPly: at.fen.ply + at.book.depth,
      gaps: at.book.answers
          ? _gapsAfter(at, chance)
          : [
              for (final reply in from.replies)
                if (reply.to == at) _gap(from, reply),
            ],
    );
  }

  /// The common replies the book has no answer to after [at], [chance] being
  /// its own likelihood.
  List<BookGap> _gapsAfter(_Ours at, double chance) {
    final found = <_Ours, (double, BookGap)>{};
    final gone = <_Ours>{};
    void visit(_Ours at, double chance) {
      if (!gone.add(at) || at.fen.ply >= _plies) return;
      final onwards = [
        for (final their in _after(at))
          for (final reply in _met(their))
            (their, reply, chance * reply.games / their.total),
      ];
      for (final (their, reply, onward) in onwards) {
        if (onward < _leastChance) continue;
        if (_isGap(reply, their)) {
          found[reply.to] ??= (onward, _gap(their, reply));
        } else {
          visit(reply.to, onward);
        }
      }
    }

    visit(at, chance);
    final gaps = found.values.toList()..sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final (_, gap) in gaps) gap];
  }

  BookGap _gap(_Theirs from, _Reply reply) => BookGap(
    san: reply.san,
    before: from.fen,
    after: reply.to.fen,
    games: reply.games,
    place: from.book.place,
  );
}

/// What the book has at one position.
final class _BookHere {
  _BookHere(
    List<BookChapter> book,
    this._walked,
    this._fen, {
    required this.ours,
  }) : _chapters = [
         for (final chapter in book)
           if (chapter.index.playedAt(_fen.position) case final moves?)
             (chapter, moves),
       ];

  final WalkedBook _walked;
  final Fen _fen;

  /// Whether the user is to play.
  final bool ours;
  final List<(BookChapter, Map<String, IndexedMove>)> _chapters;

  /// Whether a line comes here, if only to stop.
  bool get holds => _chapters.isNotEmpty;

  /// Whether a line has a move here.
  late final writes = _chapters.any((chapter) => chapter.$2.isNotEmpty);

  /// Every move of the user's where none is written.
  late final _choices = ours && !writes ? everyMove(_fen) : const <MoveNode>[];

  /// The ones of those that come back to a line.
  late final _back = _walked.comingBack(_choices);

  /// Whether the user has a move here: one written, or one that comes back to
  /// a line. A game that is over asks for none.
  late final answers = writes || _back.isNotEmpty || ours && _choices.isEmpty;

  /// The moves the user plays here, by UCI. One a repertoire only mentions,
  /// a few lines beside the hundreds of its main move, is not among them.
  late final Set<String> played = () {
    if (!writes) return {for (final node in _back) node.uci};
    final lines = <String, Map<String, int>>{};
    for (final (chapter, moves) in _chapters) {
      final own = lines[chapter.repertoire] ??= {};
      for (final MapEntry(key: uci, value: move) in moves.entries) {
        own[uci] = (own[uci] ?? 0) + move.lines;
      }
    }
    return {
      for (final own in lines.values)
        for (final MapEntry(key: uci, value: count) in own.entries)
          if (count * _asideBelow >= own.values.fold(0, math.max)) uci,
    };
  }();

  late final Set<String> takenUp = holds && _back.isEmpty
      ? {_fen.position}
      : {for (final node in _back) node.fen.position};

  BookSpot? get place => holds
      ? _placeOf(_fen.position)
      : _back.map((node) => _placeOf(node.fen.position)).nonNulls.firstOrNull;

  BookSpot? _placeOf(String position) {
    if (Fen.initial.isAt(position)) return null;
    (BookSpot, int)? best;
    for (final (ref, index) in _walked.others) {
      final moves = index.playedAt(position);
      if (moves == null) continue;
      final lines = moves.values.fold(0, (sum, move) => sum + move.lines);
      if (best != null && lines <= best.$2) continue;
      final sans = index.into(position)?.sans ?? const <String>[];
      best = ((chapter: ref, sans: sans), lines);
    }
    return best?.$1;
  }

  /// How many plies its longest line goes on from here.
  int get depth => writes
      ? _depthAt(_fen.position)
      : [
          for (final node in _back) 1 + _depthAt(node.fen.position),
        ].fold(0, math.max);

  int _depthAt(String position) => [
    for (final (_, index) in _walked.others)
      for (final move
          in index.playedAt(position)?.values ?? const <IndexedMove>[])
        1 + _height(move.node),
  ].fold(0, math.max);

  /// A pass (`--`) shows a threat; the line does not go on through it.
  static int _height(MoveNode node) => [
    for (final child in node.children)
      if (child.san != nullMoveSan) 1 + _height(child),
  ].fold(0, math.max);
}
