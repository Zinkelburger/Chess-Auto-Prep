import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/game_filter.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/move_label.dart' show plainSans;
import '../../chess/pgn/tree_edit.dart';
import '../../chess/uci_move.dart';
import '../../storage/master_corpus.dart';
import '../../workspace/board/pointed_move.dart';
import 'database_library.dart';

/// Moves from a position, with how many of them are played on the board.
final class BoardLine {
  BoardLine(this.root, [Iterable<MoveNode> moves = const [], int? at])
    : moves = List.unmodifiable(moves),
      at = at ?? moves.length;

  final Fen root;
  final List<MoveNode> moves;
  final int at;

  Fen get fen => at == 0 ? root : moves[at - 1].fen;

  /// The move that led here, for the board's highlight.
  MoveNode? get last => at == 0 ? null : moves[at - 1];

  BoardLine to(int ply) => BoardLine(root, moves, ply.clamp(0, moves.length));

  /// [move] played here: a step where the line plays it next, else a new
  /// line from here.
  BoardLine playing(MoveNode move) =>
      at < moves.length && moves[at].uci == move.uci
      ? to(at + 1)
      : BoardLine(root, [...moves.take(at), move]);
}

/// The position every game starts from.
final startLine = BoardLine(Fen.initial);

/// The board of the Databases page: the position being searched for with the
/// moves that led to it, or one of the games found, stepped through.
///
/// Moving on the search's own line searches for where it goes. A game shown
/// is only read: stepping through it leaves the search and its list alone,
/// and a move of one's own from any of its positions searches from there.
/// The game goes away when the search or the page of games changes.
final class PositionBoard extends ChangeNotifier {
  PositionBoard(this.library) {
    library.addListener(_follow);
  }

  final DatabaseLibrary library;

  /// The move the pointer rests on in the table, drawn on the board.
  final pointed = PointedMove();

  BoardLine _search = startLine;
  ({CorpusGame game, BoardLine line})? _shown;
  var _orientation = Side.white;
  bool _turning = false;
  bool _disposed = false;

  Side get orientation => _orientation;

  /// The game on the board; null while the board is the search's.
  CorpusGame? get game => _shown?.game;

  /// What the board steps through.
  BoardLine get line => _shown?.line ?? _search;

  /// Plays [uci] on the board: a move of one's own.
  void play(String uci) => _play(line, uci);

  /// A move of the table, which is of the position searched for whatever
  /// game is on the board.
  void playFromSearch(String uci) => _play(_search, uci);

  void _play(BoardLine from, String uci) {
    final move = parseUci(uci);
    final node = move == null ? null : moveNode(from.fen, move);
    if (node == null) return;
    _searchFor(from.playing(node));
  }

  /// The board after [ply] moves of what it steps through.
  void go(int ply) {
    final to = line.to(ply);
    if (to.at == line.at) return;
    if (_shown case final shown?) {
      _shown = (game: shown.game, line: to);
      notifyListeners();
    } else {
      _searchFor(to, walked: true);
    }
  }

  void back() => go(line.at - 1);
  void forward() => go(line.at + 1);
  void toStart() => go(0);
  void toEnd() => go(line.moves.length);

  /// Searches for the position at the end of [line], seen from [side] when
  /// it is given.
  void put(BoardLine line, {Side? side}) {
    if (side != null) _orientation = side;
    _searchFor(line);
  }

  /// Searches for the end of [line] with [rules] in place of the ones there
  /// were: a search another part of the app hands over.
  void search(BoardLine line, GameFilter rules, {required Side side}) {
    _orientation = side;
    _search = line;
    _shown = null;
    final here = line.fen.position == Fen.initial.position;
    unawaited(
      library.search(
        CorpusFilter(
          rules: here
              ? rules.copyWith(clearPosition: true)
              : rules.copyWith(position: line.fen),
        ),
      ),
    );
    notifyListeners();
  }

  void _searchFor(BoardLine line, {bool walked = false}) {
    _search = line;
    _shown = null;
    notifyListeners();
    library.look(line.fen, walked: walked);
  }

  void flip() {
    _orientation = _orientation.opposite;
    notifyListeners();
  }

  /// Puts [game], one of the page's, on the board where the search found
  /// it.
  void show(CorpusGame game) {
    final tree = lineTree(Fen.initial, plainSans(game.moves));
    _shown = (
      game: game,
      line: BoardLine(Fen.initial, tree.mainLine).to(library.plyIn(game) ?? 0),
    );
    notifyListeners();
  }

  /// Puts the search's own position back; whether a game was on the board.
  bool close() {
    if (_shown == null) return false;
    _shown = null;
    notifyListeners();
    return true;
  }

  /// The next (1) or previous (−1) game of the list, over its pages; the
  /// first one while none is on the board.
  Future<void> walk(int by) async {
    if (_turning || library.activity != DatabaseActivity.idle) return;
    final games = library.page.games;
    if (games.isEmpty) return;
    final at = games.indexWhere((listed) => listed.id == game?.id);
    final next = at < 0 ? 0 : at + by;
    if (next >= 0 && next < games.length) return show(games[next]);
    if (next < 0 ? library.filter.offset == 0 : !library.page.more) return;
    _turning = true;
    await library.turn(by);
    _turning = false;
    if (_disposed) return;
    final turned = library.page.games;
    if (turned.isEmpty) return _follow();
    show(by > 0 ? turned.first : turned.last);
  }

  /// A game no longer listed is not left on the board.
  void _follow() {
    final shown = _shown;
    if (_turning || shown == null) return;
    if (library.page.games.every((game) => game.id != shown.game.id)) close();
  }

  @override
  void dispose() {
    _disposed = true;
    library.removeListener(_follow);
    pointed.dispose();
    super.dispose();
  }
}
