import 'dart:math' as math;

import 'package:dartchess/dartchess.dart' show Side;

import '../../chess/fen.dart';
import '../../chess/pgn/game_tree.dart' show MoveNode;
import '../../chess/pgn/tree_edit.dart' show moveNode, nullMoveSan;
import '../../chess/repertoire_index.dart';
import '../../chess/uci_move.dart';
import '../../storage/chapter_files.dart';
import 'player_games.dart';

/// Whether a reply played in [games] of the [total] games that went on from
/// a position is common enough to prepare for: one game in twenty, and more
/// than once. Of a person with only a few games ([scarce]) every game counts,
/// being all there is to go by.
bool isCommonReply(int games, int total, {required bool scarce}) =>
    games >= (scarce ? 1 : 2) && games * 20 >= total;

/// With fewer games of one colour than this, every reply counts.
const scarceGames = 10;

/// How many ways into the book are listed: what can be gone over in an
/// evening.
const likelyLinesListed = 8;

/// Ways less likely than this are left out.
const _leastChance = 0.02;

/// How much of what they play from a position its common replies must be for
/// the line to be split into them.
const _mostOfTheirs = 0.6;

/// A move with fewer lines than one in this many of its repertoire's main
/// move there is an aside, not what the user plays.
const _asideBelow = 5;

/// How deep the walk goes: the games are read to move 20.
const _plies = 40;

/// A chapter of the user's book for the side they will have, and the
/// repertoire it is in.
typedef BookChapter = ({
  ChapterRef ref,
  RepertoireIndex index,
  String repertoire,
});

/// The chapter with the most lines at a position, and its moves to there from
/// its own start. None at the first move, which is every chapter's.
typedef BookSpot = ({ChapterRef chapter, List<String> sans});

/// How many of their games reached a position, and how they went for them.
typedef LikelyRecord = ({int games, int wins, int draws, int losses});

/// A reply the person plays that the book does not answer.
final class BookGap {
  const BookGap({
    required this.san,
    required this.before,
    required this.sans,
    required this.games,
    required this.place,
  });

  final String san;

  /// The position it is played from, and the moves to there.
  final Fen before;
  final List<String> sans;

  /// How many of their games played it.
  final int games;

  /// Where the book has [before].
  final BookSpot? place;
}

/// A way into the user's book that the person takes: the moves up to the one
/// of theirs that the user has to answer.
final class LikelyLine {
  const LikelyLine({
    required this.fen,
    required this.sans,
    required this.last,
    required this.chance,
    required this.record,
    required this.answered,
    required this.place,
    required this.bookPly,
    required this.gaps,
  });

  /// The position after their move, the user to play.
  final Fen fen;

  /// The moves to [fen].
  final List<String> sans;

  /// The last of them, theirs; null where a chapter starts.
  final ({Fen from, String uci})? last;

  /// How likely they are to come here when the user plays the book: the
  /// shares of their replies along the way, the user's moves being certain.
  final double chance;

  final LikelyRecord record;

  /// Whether the book has a move here. Where it has none the line is a gap.
  final bool answered;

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
    required this.lines,
    this.onTheWay = const {},
  });

  /// How many games it is from.
  final int games;

  /// The most likely first.
  final List<LikelyLine> lines;

  /// The positions ([Fen.position]) their games go through to where a chapter
  /// of the book starts from a position set up. The book has nothing there
  /// and still knows where it goes: they are no gaps.
  final Set<String> onTheWay;

  /// How many of [lines] have a gap in them.
  int get gaps => lines.where((line) => line.gaps.isNotEmpty).length;
}

/// What [TheirGames.wayTo] says.
typedef WayTo = ({double chance, List<String> sans, Set<String> through});

/// The person's games of one colour, as the walk asks them.
abstract interface class TheirGames {
  /// How many of the games there are.
  int get count;

  /// The moves played at [fen], by UCI, with how many games played each.
  Map<String, int> movesAt(Fen fen);

  /// The games that reached [fen].
  LikelyRecord at(Fen fen);

  /// How likely they are to come to [fen] when the user plays for it, by any
  /// order of moves the games had, the moves of one of them, and the positions
  /// ([Fen.position]) those orders go through; null when none did.
  WayTo? wayTo(Fen fen);
}

/// The likeliest ways the person of [games] goes into [book], the user
/// playing the book's moves: each gone down as far as most of their games
/// still agree, the likeliest split first, until there would be more than
/// [likelyLinesListed].
LikelyLines likelyLines(TheirGames games, List<BookChapter> book) =>
    games.count == 0 || book.isEmpty
    ? LikelyLines(games: games.count, lines: const [])
    : _Walk(games, book).found();

/// A position of the book with the user to play, or a reply it lacks.
final class _Ours {
  _Ours(this.fen, this.sans, this.from, this.uci, {required this.answered});

  final Fen fen;
  final List<String> sans;

  /// Where the last move was played, and it; none where a chapter starts.
  final _Theirs? from;
  final String uci;
  final bool answered;

  /// The positions after the user's moves here, once worked out.
  List<_Theirs>? next;
}

/// A position with the person to play, and what they play there.
final class _Theirs {
  _Theirs(this.fen, this.sans, {required this.goesOn});

  final Fen fen;
  final List<String> sans;

  /// Whether the book has any answers after this position.
  final bool goesOn;
  int total = 0;
  final replies = <(int, _Ours)>[];
}

/// A position chapters of the book start at, and how likely they are to
/// come to it.
typedef _Entry = ({double chance, List<_Theirs> their, _Ours? ours});

/// [uci] played from [fen]: its SAN and the position after it.
(String, Fen)? _play(Fen fen, String uci) {
  final move = parseUci(uci);
  final node = move == null ? null : moveNode(fen, move);
  return node == null ? null : (node.san, node.fen);
}

final class _Walk {
  _Walk(this.games, this.book) : scarce = games.count < scarceGames;

  final TheirGames games;
  final List<BookChapter> book;
  final bool scarce;

  final _books = <String, _BookHere>{};
  final _theirs = <String, _Theirs>{};
  final _ours = <String, _Ours>{};
  final _onTheWay = <String>{};
  late final _entries = [
    for (final start in {for (final chapter in book) chapter.index.start})
      ?_entry(start),
  ];

  LikelyLines found() =>
      LikelyLines(games: games.count, lines: _lines(), onTheWay: _onTheWay);

  List<LikelyLine> _lines() {
    var rows = {
      for (final entry in _entries) ...[?entry.ours, ..._common(entry.their)],
    }.toList();
    final settled = <_Ours>{};
    while (true) {
      rows.sort((a, b) => _chance(b).compareTo(_chance(a)));
      final at = rows.where((row) => !settled.contains(row)).firstOrNull;
      if (at == null) break;
      final split = _split(at);
      final next = {
        for (final row in rows)
          if (row != at) row,
        ...?split,
      };
      if (split == null || next.length > likelyLinesListed) {
        settled.add(at);
      } else {
        rows = next.toList();
      }
    }
    return [
      for (final row in rows.take(likelyLinesListed))
        if (_chance(row) case final chance when chance >= _leastChance)
          _line(row, chance),
    ];
  }

  _Entry? _entry(Fen start) {
    final ours = start.whiteToMove == (book.first.index.side == Side.white);
    if (start.isAt(Fen.initial.position)) {
      return (
        chance: 1,
        their: ours ? _after(start, const []) : [_theirsAt(start, const [])],
        ours: null,
      );
    }
    final way = games.wayTo(start);
    if (way == null) return null;
    _onTheWay.addAll(way.through);
    return (
      chance: way.chance,
      their: ours ? const [] : [_theirsAt(start, way.sans)],
      ours: ours
          ? _ours[start.position] ??= _Ours(
              start,
              way.sans,
              null,
              '',
              answered: true,
            )
          : null,
    );
  }

  bool _isCommon(int games, _Theirs at) =>
      isCommonReply(games, at.total, scarce: scarce);

  /// The common replies from [at]; where a line of the book ends, only those
  /// that come back to another of its lines, and none that is [_onTheWay].
  Iterable<(int, _Ours)> _commonAt(_Theirs at) => at.replies.where((reply) {
    final (games, ours) = reply;
    if (!_isCommon(games, at)) return false;
    return ours.answered || at.goesOn && !_onTheWay.contains(ours.fen.position);
  });

  List<_Ours> _common(List<_Theirs> from) => {
    for (final at in from)
      for (final (_, reply) in _commonAt(at)) reply,
  }.toList();

  /// The common replies to the user's moves at [at], or null where it
  /// stands as it is: their games thin out, or the book ends.
  List<_Ours>? _split(_Ours at) {
    if (!at.answered || at.sans.length >= _plies) return null;
    final next = at.next ??= _after(at.fen, at.sans);
    for (final their in next) {
      final common = _commonAt(their).fold(0, (sum, reply) => sum + reply.$1);
      if (common == 0 || common < their.total * _mostOfTheirs) return null;
    }
    final replies = _common(next);
    // Back in a position already gone through: it would go round.
    return replies.any((r) => r.sans.length <= at.sans.length) ? null : replies;
  }

  /// The positions after the moves the user plays at [fen].
  List<_Theirs> _after(Fen fen, List<String> sans) => [
    for (final uci in _bookAt(fen).played)
      if (_play(fen, uci) case (final san, final after)?)
        _theirsAt(after, [...sans, san]),
  ];

  _BookHere _bookAt(Fen fen) =>
      _books[fen.position] ??= _BookHere(book, fen.position);

  _Theirs _theirsAt(Fen fen, List<String> sans) {
    if (_theirs[fen.position] case final seen?) return seen;
    final at = _theirs[fen.position] = _Theirs(
      fen,
      sans,
      goesOn: _bookAt(fen).goesOn,
    );
    for (final MapEntry(key: uci, value: count) in games.movesAt(fen).entries) {
      final played = _play(fen, uci);
      if (played == null) continue;
      final (san, after) = played;
      final reply = _ours[after.position] ??= _Ours(
        after,
        [...sans, san],
        at,
        uci,
        answered: _bookAt(after).goesOn,
      );
      at.total += count;
      at.replies.add((count, reply));
    }
    return at;
  }

  /// The likelihood of [target] when the user plays for it.
  double _chance(_Ours target) {
    final seen = <_Theirs, double>{};
    late final double Function(_Ours) ours;
    double theirs(_Theirs at) {
      if (seen[at] case final known?) return known;
      seen[at] = 0;
      return seen[at] = at.replies.fold(
        0.0,
        (sum, reply) => sum + reply.$1 / at.total * ours(reply.$2),
      );
    }

    double best(List<_Theirs> after) =>
        after.fold(0.0, (best, at) => math.max(best, theirs(at)));
    ours = (at) => at == target ? 1.0 : best(at.next ?? const []);
    return _entries.fold(0.0, (most, entry) {
      final start = entry.ours;
      final onward = start == null ? best(entry.their) : ours(start);
      return math.max(most, entry.chance * onward);
    });
  }

  LikelyLine _line(_Ours at, double chance) => LikelyLine(
    fen: at.fen,
    sans: at.sans,
    last: switch (at.from) {
      final from? => (from: from.fen, uci: at.uci),
      null => null,
    },
    chance: chance,
    record: games.at(at.fen),
    answered: at.answered,
    place: _bookAt(at.answered ? at.fen : at.from!.fen).place,
    bookPly: at.sans.length + _bookAt(at.fen).depth,
    gaps: at.answered
        ? _gapsAfter(at, chance)
        : [
            _gap(
              at.from!,
              at,
              at.from!.replies.firstWhere((reply) => reply.$2 == at).$1,
            ),
          ],
  );

  /// The common replies the book goes on without after [at], [chance] being
  /// its own likelihood.
  List<BookGap> _gapsAfter(_Ours at, double chance) {
    final found = <_Ours, (double, BookGap)>{};
    final gone = <_Ours>{};
    void visit(_Ours at, double chance) {
      if (!gone.add(at) || at.sans.length >= _plies) return;
      final onwards = [
        for (final their in at.next ?? _after(at.fen, at.sans))
          for (final (games, reply) in _commonAt(their))
            (their, games, reply, chance * games / their.total),
      ];
      for (final (their, games, reply, onward) in onwards) {
        if (onward < _leastChance) continue;
        if (reply.answered) {
          visit(reply, onward);
        } else {
          found[reply] ??= (onward, _gap(their, reply, games));
        }
      }
    }

    visit(at, chance);
    final gaps = found.values.toList()..sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final (_, gap) in gaps) gap];
  }

  BookGap _gap(_Theirs from, _Ours reply, int games) => BookGap(
    san: reply.sans.last,
    before: from.fen,
    sans: from.sans,
    games: games,
    place: _bookAt(from.fen).place,
  );
}

/// What the book has at one position. A ply where a course has nobody move,
/// to talk about the position, is no move of it.
final class _BookHere {
  _BookHere(List<BookChapter> book, this._position)
    : _chapters = [
        for (final chapter in book)
          if (chapter.index.movesAt(_position) case final moves?)
            (
              chapter,
              {
                for (final MapEntry(key: uci, value: move) in moves.entries)
                  if (move.node.san != nullMoveSan) uci: move,
              },
            ),
      ];

  final String _position;
  final List<(BookChapter, Map<String, IndexedMove>)> _chapters;

  /// Whether it plays anything on from here.
  late final goesOn = _chapters.any((chapter) => chapter.$2.isNotEmpty);

  /// The moves the user plays here, by UCI. One a repertoire only mentions,
  /// a few lines beside the hundreds of its main move, is not among them.
  Set<String> get played {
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
  }

  BookSpot? get place {
    if (Fen.initial.isAt(_position)) return null;
    (BookSpot, int)? best;
    for (final (chapter, moves) in _chapters) {
      final lines = moves.values.fold(0, (sum, move) => sum + move.lines);
      if (best != null && lines <= best.$2) continue;
      final sans = chapter.index.into(_position)?.sans ?? const <String>[];
      best = ((chapter: chapter.ref, sans: sans), lines);
    }
    return best?.$1;
  }

  /// How many plies its longest line goes on from here.
  int get depth => [
    for (final (_, moves) in _chapters)
      for (final move in moves.values) 1 + _height(move.node),
  ].fold(0, math.max);

  static int _height(MoveNode node) => node.children.fold(
    0,
    (deepest, child) => math.max(deepest, 1 + _height(child)),
  );
}

/// Nobody's games.
final class NoGames implements TheirGames {
  const NoGames();

  @override
  int get count => 0;
  @override
  Map<String, int> movesAt(Fen fen) => const {};
  @override
  LikelyRecord at(Fen fen) => (games: 0, wins: 0, draws: 0, losses: 0);
  @override
  WayTo? wayTo(Fen fen) => null;
}

/// The games of a corpus that the filters keep.
final class CorpusGames implements TheirGames {
  CorpusGames(this._corpus, this._side, Iterable<int> kept)
    : _kept = kept.toSet();

  final PlayerCorpus _corpus;
  final Side _side;
  final Set<int> _kept;

  /// How many plies later than its own a position may be come to.
  static const _detour = 4;

  @override
  int get count => _kept.length;

  @override
  Map<String, int> movesAt(Fen fen) => _moves(fen, _kept);

  Map<String, int> _moves(Fen fen, Set<int> kept) => {
    for (final move in _corpus.openings.answer(fen, keeps: kept.contains).moves)
      move.uci: move.games,
  };

  @override
  LikelyRecord at(Fen fen) {
    final at = _corpus.at(fen, _side)?.among(_kept, _corpus.games);
    return (
      games: at?.count ?? 0,
      wins: at?.wins ?? 0,
      draws: at?.draws ?? 0,
      losses: at?.losses ?? 0,
    );
  }

  @override
  WayTo? wayTo(Fen fen) {
    final target = _corpus.at(fen, _side);
    if (target == null || !target.start.isAt(Fen.initial.position)) return null;
    final there = target.games.intersection(_kept);
    if (there.isEmpty) return null;
    final position = fen.position;
    final seen = <String, double>{};
    double from(Fen at) {
      if (at.isAt(position)) return 1;
      if (at.ply >= fen.ply + _detour) return 0;
      if (seen[at.position] case final known?) return known;
      seen[at.position] = 0;
      final all = movesAt(at);
      final total = all.values.fold(0, (sum, games) => sum + games);
      final theirs = at.whiteToMove == (_side == Side.white);
      var chance = 0.0;
      for (final uci in _moves(at, there).keys) {
        final after = _play(at, uci)?.$2;
        if (after == null) continue;
        final onward = from(after);
        chance = theirs
            ? chance + onward * all[uci]! / total
            : math.max(chance, onward);
      }
      return seen[at.position] = chance;
    }

    return (
      chance: from(Fen.initial),
      sans: target.line,
      through: {
        for (final MapEntry(key: position, value: chance) in seen.entries)
          if (chance > 0) position,
      },
    );
  }
}
