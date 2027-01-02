import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/opponent_model.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/line_edits.dart' show startPath;
import '../../chess/pgn/tree_edit.dart' show pathOfSans;
import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/settings_store.dart';
import '../document/document_session.dart';
import '../latest.dart';
import 'book_moves.dart';
import 'gap_tour.dart';
import 'gap_walk.dart';
import 'repertoire_tree.dart' show TreePlace;
import 'replies.dart';
import 'walked_book.dart';

/// What the walk on hand is of. The analysis board is walked from its first
/// position, whatever is played on it; a chapter as its tree stands.
typedef _Walked = ({
  Object over,
  String from,
  Side side,
  OpponentModel model,
  int elo,
  int onceIn,
});

/// Where the opponent's likely replies go unanswered by the player's book:
/// the walk from where the open chapter starts, through it and every other
/// chapter in the book in use, and the gap `Next gap` took the user to.
///
/// The chapters are the [BookMoves]', the same ones whose moves are ticked,
/// so a move the book answers is never called a gap beside its tick. Walks
/// again when the chapter's moves, another chapter, the rating or the floor
/// changed; never holds a copy of the tree or the cursor. Notifies when a
/// walk starts or ends and when the marked gap changes, not for every
/// cursor move.
final class GapHunt extends ChangeNotifier {
  GapHunt({
    required this._session,
    required this._model,
    required this._settings,
    required this._book,
  }) {
    _session.anyChange.addListener(_follow);
    _settings.addListener(_follow);
    _book.addListener(_bookChanged);
    _follow();
  }

  final DocumentSession _session;
  final ReplyModel _model;
  final SettingsStore _settings;
  final BookMoves _book;

  ChapterRef? _source;
  GapWalk? _walk;
  bool _walking = false;
  String? _problem;

  _Walked? _walkedFor;

  /// The other chapters the current walk goes through; null before it has
  /// them.
  List<(ChapterRef, Object)>? _others;

  /// Whether the book is kept read for the walk.
  bool _watching = false;

  /// One ticket per walk: a walk of a chapter left behind is dropped.
  final _walks = Latest();
  final _played = PlayedReplies();

  late final _tour = GapTour(_session);
  Gap? _marked;

  /// The last finished walk for the open chapter, or null before the first
  /// one finishes. While [walking] after an edit it is the walk before the
  /// edit; another chapter or the other side never shows this one's.
  GapWalk? get walk => _walk;

  bool get walking => _walking;

  /// Why the chapters could not be read at all, when they could not.
  String? get problem => _problem;

  /// The walk over the book as it is now; null while one is on its way.
  GapWalk? get currentWalk => !_walking && _problem == null ? _walk : null;

  /// The side the walk is for ([BookMoves.side]).
  Side get side => _book.side;

  /// Whether `Next gap` has one to go to: on from the board's position, or
  /// from where the round the user is on began.
  bool get canNextGap => _tour.gapsIn(currentWalk).isNotEmpty;

  /// The gap Next took the user to, until the cursor leaves it.
  Gap? get highlighted => currentWalk == null ? null : _marked;

  /// A committed change may have taken an answer away: the walk and the gaps
  /// it names go at once, and the files are read before the next one.
  void refreshAnswers() {
    _clear();
    _follow(again: true);
  }

  /// Takes the board to the next gap on from its position, most reached
  /// first, round and round. A missing reply lands on the position before
  /// it, with the reply's row marked in the table; a dead end lands where
  /// the line stops. One in another chapter is opened with [open].
  void nextGap({ValueChanged<TreePlace>? open}) {
    final walk = currentWalk;
    if (walk == null) return;
    final gap = _tour.next(walk);
    if (gap == null) return;
    if (_pathTo(gap.at, walk.book) case final path?) {
      _tour.land(gap, path);
      _session.cursor.goTo(path);
    } else if (walk.book.placeOf(gap.at) case final place? when open != null) {
      _tour.leaveFor(gap, place.ref);
      open(place);
    }
    _marked = _tour.marked;
    notifyListeners();
  }

  /// Where the walk starts: where the chapter does, which may be further on
  /// than its games.
  Fen get _start {
    final tree = _session.tree!;
    final chapter = _session.chapter;
    return chapter == null || _session.isScratch
        ? tree.rootFen
        : tree.fenAt(startPath(chapter));
  }

  /// Where the open chapter holds [position]: on from the board if it does
  /// there, else where it first comes to it; null when it never does.
  NodePath? _pathTo(String position, WalkedBook book) {
    final tree = _session.tree;
    if (tree == null) return null;
    if (_below(tree, _session.cursor.value, position) case final path?) {
      return path;
    }
    if (tree.rootFen.isAt(position)) return const NodePath.root();
    final into = book.open?.into(position);
    return into == null ? null : pathOfSans(tree, into.sans);
  }

  static NodePath? _below(GameTree tree, NodePath from, String position) {
    final ahead = [from];
    while (ahead.isNotEmpty) {
      final path = ahead.removeLast();
      if (tree.fenAt(path).isAt(position)) return path;
      final children = tree.nodeAt(path)?.children ?? tree.children;
      for (var i = children.length - 1; i >= 0; i--) {
        ahead.add(path.child(i));
      }
    }
    return null;
  }

  /// Walks again when what it is of changed, and lets go of the marked gap
  /// when the cursor leaves it: a refusal, a flip or another setting changes
  /// nothing here.
  void _follow({bool again = false}) {
    final tree = _session.tree;
    if (tree == null) {
      if (_walkedFor != null || _marked != null) _clear();
      return;
    }
    var changed = false;
    if (_session.source != _source) {
      _source = _session.source;
      _walk = null;
      changed = true;
    }
    _tour.follow();
    if (_tour.marked != _marked) {
      _marked = _tour.marked;
      changed = true;
    }
    final s = _settings.value;
    final wanted = (
      over: _session.isScratch ? tree.rootFen.position : tree,
      from: _start.position,
      side: side,
      model: s.opponentModel,
      elo: s.opponentElo,
      onceIn: s.coverOnceIn,
    );
    final seen = _walkedFor;
    if (seen != wanted) {
      // An edit or another chapter goes on with the round; other settings
      // make other gaps.
      if (seen == null || seen.over == wanted.over) {
        _tour.end();
        _marked = null;
      }
      // What one side leaves open says nothing of the other's book.
      if (seen?.side != wanted.side) _walk = null;
      _walkedFor = wanted;
      _rewalk(again: again);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// The files or the book in use changed: only another chapter to walk
  /// through, or one that says something else, is a reason to walk again.
  void _bookChanged() {
    final others = _others;
    if (_walkedFor == null || _session.game != null) return;
    // Being read for a walk already, or not read yet.
    if (others == null && (_walking || !_book.current)) return;
    final now = _book.walked().others;
    if (others != null && _same(others, now)) return;
    _rewalk();
    notifyListeners();
  }

  static bool _same(
    List<(ChapterRef, Object)> a,
    List<(ChapterRef, Object)> b,
  ) {
    if (a.length != b.length) return false;
    for (final (i, (ref, index)) in a.indexed) {
      if (ref != b[i].$1 || !identical(index, b[i].$2)) return false;
    }
    return true;
  }

  void _clear() {
    _walks.cancel();
    _walk = null;
    _walking = false;
    _tour.end();
    _marked = null;
    _walkedFor = null;
    _others = null;
    _problem = null;
    _keepRead(false);
    notifyListeners();
  }

  void _keepRead(bool wanted) {
    if (wanted == _watching) return;
    _watching = wanted;
    wanted ? _book.watch() : _book.unwatch();
  }

  /// A repertoire chapter is walked; a single game of a file is not, since
  /// its gaps are not anybody's to fill. The analysis board is walked with
  /// what a table that shows the book has had read, and has nothing read for
  /// itself.
  void _rewalk({bool again = false}) {
    final ticket = _walks.begin();
    _others = null;
    _problem = null;
    final chapter = !_session.isScratch;
    if (_session.game != null || !(chapter || _book.current)) {
      _walk = null;
      _walking = false;
      _keepRead(false);
      return;
    }
    _walking = true;
    _keepRead(chapter);
    unawaited(_walked(ticket, again: again));
  }

  Future<void> _walked(Ticket ticket, {required bool again}) async {
    try {
      if (!_session.isScratch) await _book.ready(again: again);
      if (ticket.overtaken) return;
      final book = _book.walked();
      _others = book.others;
      final walk = await walkGaps(
        root: _start,
        book: book,
        side: side,
        floor: 1 / _settings.value.coverOnceIn,
        shares: _model.chosen.sharesAt,
        overtaken: () => ticket.overtaken,
        played: _played,
      );
      if (ticket.overtaken || walk == null) return;
      _walk = walk;
      _walking = false;
      if (_marked case final gap? when walk.gapAt(gap.unanswered) == null) {
        _tour.unmark();
        _marked = null;
      }
      notifyListeners();
    } on Object catch (error) {
      if (ticket.current) _failed(error);
    }
  }

  void _failed(Object error) {
    log.w('walk gaps', error);
    _problem = '$error';
    _walking = false;
    _others = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _walks.close();
    _keepRead(false);
    _session.anyChange.removeListener(_follow);
    _settings.removeListener(_follow);
    _book.removeListener(_bookChanged);
    super.dispose();
  }
}
