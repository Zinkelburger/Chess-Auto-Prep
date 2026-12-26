import '../../chess/pgn/game_tree.dart';
import '../../storage/chapter_files.dart';
import '../document/document_session.dart';
import 'gap_walk.dart';

/// The round `Next gap` makes: the gaps on from the position it was first
/// pressed at, each once before any comes again.
///
/// The round goes on while the board is where the last gap was, or in the
/// answer written to it; anywhere else, the next press starts one from
/// there. It names positions, so it outlives the edits that fill its gaps
/// and the chapters it opens on the way.
final class GapTour {
  GapTour(this._session);

  final DocumentSession _session;

  String? _from;
  final _been = <String>{};

  Gap? _gap;
  ChapterRef? _in;

  /// Where the gap was landed on; null while its chapter is being opened.
  NodePath? _at;
  bool _marked = false;

  /// The gap the board is at, until the cursor leaves it.
  Gap? get marked => _marked ? _gap : null;

  List<Gap> gapsIn(GapWalk? walk) {
    if (walk == null) return const [];
    if (_from case final from? when _goesOn) {
      final gaps = walk.gapsFrom(from);
      if (gaps.isNotEmpty) return gaps;
    }
    return walk.gapsFrom(_session.cursor.fen.position);
  }

  /// The gap to go to now, or null when there is none.
  Gap? next(GapWalk walk) {
    final gaps = gapsIn(walk);
    if (gaps.isEmpty) return null;
    if (!_goesOn) {
      _been.clear();
      _from = _session.cursor.fen.position;
    }
    bool fresh(Gap gap) => !_been.contains(gap.unanswered);
    if (!gaps.any(fresh)) _been.clear();
    final gap = gaps.firstWhere(fresh);
    _been.add(gap.unanswered);
    return gap;
  }

  void land(Gap gap, NodePath path) {
    _gap = gap;
    _in = _session.source;
    _at = path;
    _marked = true;
  }

  /// [gap] is in [chapter], which is being opened at it.
  void leaveFor(Gap gap, ChapterRef chapter) {
    _gap = gap;
    _in = chapter;
    _at = null;
    _marked = false;
  }

  /// The board moved or shows another document.
  void follow() {
    final gap = _gap;
    if (gap == null || _session.tree == null || _session.source != _in) {
      _marked = false;
    } else if (_at case final at?) {
      if (_session.cursor.value != at) _marked = false;
    } else if (_session.cursor.fen.isAt(gap.at)) {
      _at = _session.cursor.value;
      _marked = true;
    }
  }

  void unmark() => _marked = false;

  void end() {
    _from = null;
    _been.clear();
    _gap = null;
    _in = null;
    _at = null;
    _marked = false;
  }

  bool get _goesOn {
    final gap = _gap;
    final at = _at;
    final tree = _session.tree;
    if (gap == null || at == null || tree == null) return false;
    if (_session.source != _in) return false;
    final here = _session.cursor.value;
    if (!here.startsWith(at)) return false;
    if (here == at || gap is DeadEnd) return true;
    final reply = NodePath.of(here.indexes.take(at.indexes.length + 1));
    return tree.fenAt(reply).isAt(gap.unanswered);
  }
}
