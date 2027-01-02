import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/tree_edit.dart' show nullMoveSan, pathOfSans;
import '../../storage/chapter_files.dart';
import '../document/chapter_commands.dart';
import '../document/document_session.dart';
import 'gap_hunt.dart';
import 'gap_walk.dart';
import 'repertoire_tree.dart' show TreePlace;

/// Opens a chapter of the repertoire with the board at a place in it;
/// answers whether it is up.
typedef OpenPlace = Future<bool> Function(TreePlace place);

/// One gap of the round: where it is filled, and the reply it is about.
final class GapStop {
  const GapStop({required this.gap, required this.place, this.reply});

  final Gap gap;

  /// The chapter it is filled in, and the moves there to the last position
  /// the book holds.
  final TreePlace place;

  /// What the opponent played to get there; null where the chapter starts at
  /// our move.
  final Reply? reply;

  /// The moves to the position the answer is played in.
  List<String> get sans => switch (gap) {
    MissingReply(:final san) => [...place.sans, san],
    DeadEnd() => place.sans,
  };
}

/// The guided way through the gaps: `Fill gaps` puts the board at each in
/// turn, the opponent's reply already played, so that what is left to the
/// user is to play the answer and go on when they have said enough.
///
/// The gaps are those there were when it began, so that the count only goes
/// one way; what an answer leaves open in turn is for the next round. It goes
/// into the other chapters the gaps are in, the open one's first. A reply it
/// played that nobody answered is taken out of the chapter again when it goes
/// on. It ends when another chapter is opened by hand, or this one is played
/// from the other side.
final class GapRound extends ChangeNotifier {
  GapRound({required this._session, required this._gaps}) {
    _session.anyChange.addListener(_follow);
  }

  final DocumentSession _session;
  final GapHunt _gaps;

  List<GapStop> _stops = const [];
  int _at = 0;

  /// The chapter the round is in, and whether another one is on its way.
  ChapterRef? _in;
  bool _opening = false;

  /// The side whose gaps they are.
  Side? _side;

  /// Whether the reply on the board was not in the chapter before.
  bool _played = false;

  /// Whether it made a line of its own, as a branch does.
  bool _ownLine = false;
  bool _answered = false;
  OpenPlace? _open;
  bool _disposed = false;

  /// The gap the board was taken to; null when no round is on.
  GapStop? get stop => _at < _stops.length ? _stops[_at] : null;

  /// Which one that is, from one, and of how many.
  int get number => _at + 1;
  int get count => _stops.length;
  bool get last => number == count;

  /// Whether the chapter plays something there now.
  bool get answered => _answered;

  /// The gaps a round from the board's position goes through: the replies
  /// unanswered right there, most often played first, else every gap of the
  /// chapter, its own before those in the chapters it leads into.
  List<Gap> get ahead {
    final walk = _gaps.walk;
    if (walk == null) return const [];
    final here = hereIn(walk);
    if (here.isNotEmpty) return here;
    final byChapter = <ChapterRef?, List<Gap>>{null: []};
    for (final gap in walk.gaps) {
      final chapter = walk.book.opens(gap.at)
          ? null
          : walk.book.placeOf(gap.at)?.ref;
      (byChapter[chapter] ??= []).add(gap);
    }
    return [for (final gaps in byChapter.values) ...gaps];
  }

  /// The replies to the board's position that [walk] found unanswered.
  List<MissingReply> hereIn(GapWalk walk) {
    final here = _session.cursor.fen.position;
    return [
      for (final gap in walk.gaps)
        if (gap is MissingReply && gap.at == here) gap,
    ];
  }

  /// Whether there is a round to start: gaps, in a chapter being written.
  bool get canStart =>
      stop == null &&
      _session.takesHandEdits &&
      !_session.isScratch &&
      (_gaps.walk?.gaps.isNotEmpty ?? false);

  /// Starts a round through [ahead], opening other chapters with [open].
  void start(OpenPlace open) {
    final walk = _gaps.walk;
    final source = _session.source;
    if (!canStart || walk == null || source == null) return;
    _stops = [
      for (final gap in ahead)
        if (_placeOf(gap, walk, source) case final place?)
          GapStop(gap: gap, place: place, reply: walk.replyTo(gap.unanswered)),
    ];
    _at = 0;
    _in = source;
    _side = _gaps.side;
    _open = open;
    unawaited(_visit());
  }

  /// On to the next gap, or the end of the round after the last.
  void next() {
    if (stop == null || _opening) return;
    _tidy();
    _at++;
    unawaited(_visit());
  }

  /// Ends the round where the board is.
  void end() {
    if (stop == null) return;
    _tidy();
    _finish();
  }

  /// Where [gap] is filled: on the line the board is on where that comes to
  /// it, else where the open chapter first does, else in another.
  TreePlace? _placeOf(Gap gap, GapWalk walk, ChapterRef source) {
    final tree = _session.tree;
    if (tree != null && _session.cursor.fen.isAt(gap.at)) {
      return TreePlace(source, [
        for (final node in tree.lineTo(_session.cursor.value)) node.san,
      ]);
    }
    final sans = walk.book.sansInOpen(gap.at);
    return sans == null ? walk.book.placeOf(gap.at) : TreePlace(source, sans);
  }

  /// Puts the board at the stop, past the ones that were answered or whose
  /// line went since the round began.
  Future<void> _visit() async {
    _played = false;
    _answered = false;
    while (_at < _stops.length) {
      final stop = _stops[_at];
      if (_session.source != stop.place.ref && !await _enter(stop.place)) {
        if (!_disposed && identical(stop, this.stop)) _finish();
        return;
      }
      if (_land(stop)) return notifyListeners();
      _at++;
    }
    _finish();
  }

  /// False when the chapter did not open, or the round went meanwhile.
  Future<bool> _enter(TreePlace place) async {
    final stops = _stops;
    _opening = true;
    notifyListeners();
    final opened = await _open!(place);
    _opening = false;
    if (_disposed || !identical(stops, _stops)) return false;
    _in = place.ref;
    return opened && _session.source == place.ref;
  }

  /// Plays up to [stop]; false where there is nothing to answer.
  bool _land(GapStop stop) {
    final tree = _session.tree;
    final at = tree == null ? null : pathOfSans(tree, stop.place.sans);
    if (at == null || _answeredIn(tree!, stop)) return false;
    _session.cursor.goTo(at);
    var known = true;
    final lines = _session.chapter?.lines.length ?? 0;
    if (stop.gap case MissingReply(:final uci)) {
      known = pathOfSans(tree, stop.sans) != null;
      _session.playMove(uci);
    }
    // The chapter may not take the reply: then there is none to take out.
    final there = _session.cursor.fen.isAt(stop.gap.unanswered);
    _played = there && !known;
    _ownLine = (_session.chapter?.lines.length ?? 0) > lines;
    return there;
  }

  /// A pass, which shows a threat, is no answer, as for the walk.
  static bool _answeredIn(GameTree tree, GapStop stop) {
    final path = pathOfSans(tree, stop.sans);
    if (path == null) return false;
    final moves = tree.nodeAt(path)?.children ?? tree.children;
    return moves.any((move) => move.san != nullMoveSan);
  }

  /// Takes out the reply the round played, unless something was made of it.
  void _tidy() {
    final tree = _session.tree;
    final stop = this.stop;
    if (!_played || tree == null || stop == null || _session.source != _in) {
      return;
    }
    _played = false;
    final path = pathOfSans(tree, stop.sans);
    final reply = path == null ? null : tree.nodeAt(path);
    if (reply == null || reply.children.isNotEmpty) return;
    if (reply.comment != null || reply.nags.isNotEmpty) return;
    if (_ownLine) {
      if (_lineOf(stop) case final line?) {
        deleteLine(_session, line);
        return;
      }
    }
    deleteFrom(_session, path!);
  }

  /// The line of the chapter that is the moves to [stop] and nothing more:
  /// without the reply it would be left there as half of another one.
  int? _lineOf(GapStop stop) {
    final chapter = _session.chapter!;
    final at = chapter.lines.lastIndexWhere((line) {
      var moves = chapter.treeInChapter(line)?.children;
      for (final san in stop.sans) {
        if (moves?.singleOrNull case final move?
            when move.san == san && move.comment == null && move.nags.isEmpty) {
          moves = move.children;
        } else {
          return false;
        }
      }
      return moves?.isEmpty ?? false;
    });
    return at < 0 ? null : at;
  }

  void _finish() {
    _stops = const [];
    _at = 0;
    _in = null;
    _side = null;
    _open = null;
    _played = false;
    _answered = false;
    notifyListeners();
  }

  void _follow() {
    final stop = this.stop;
    if (stop == null || _opening) return;
    final tree = _session.tree;
    if (tree == null || _session.source != _in || _gaps.side != _side) {
      return _finish();
    }
    final answered = _answeredIn(tree, stop);
    if (answered == _answered) return;
    _answered = answered;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _session.anyChange.removeListener(_follow);
    super.dispose();
  }
}
