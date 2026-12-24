import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/pgn/comment_text.dart' show displayComment;
import '../../chess/pgn/game_tree.dart';
import '../../chess/repertoire_index.dart';
import '../../storage/chapter_files.dart';
import '../document/document_session.dart';
import 'books.dart';
import 'repertoire_shelf.dart';

/// A move as each chapter that plays it has it.
typedef SeenMove = List<(IndexedMove, ChapterRef)>;

/// One move the book plays, and the chapters that play it.
final class BookMove {
  const BookMove({
    required this.uci,
    required this.san,
    required this.after,
    required this.chapters,
  });

  /// Chapters of [repertoire], the one on screen, go by their own names; any
  /// other says whose it is, since every repertoire has its `Main`.
  factory BookMove._of(SeenMove seen, String? repertoire) {
    seen.sort((a, b) => b.$1.lines.compareTo(a.$1.lines));
    final first = seen.first.$1.node;
    return BookMove(
      uci: first.uci,
      san: first.san,
      after: first.fen,
      chapters: [
        for (final (move, ref) in seen)
          (
            name: ref.repertoire == repertoire
                ? ref.name
                : '${ref.repertoire} · ${ref.name}',
            note: displayComment(move.node.comment ?? ''),
          ),
      ],
    );
  }

  final String uci;
  final String san;
  final Fen after;

  /// Most lines first, each with what it says of the move; an empty note
  /// where it says nothing.
  final List<({String name, String note})> chapters;
}

/// What the book in use plays, looked up by position in all of its
/// chapters: what marks the player's own moves in a table of statistics
/// ([BookMark]), whoever's games the table counts.
///
/// The files are the [RepertoireShelf]'s, read once and again when one
/// changes; the chapter on the board is taken from the session, as it
/// stands, and counts although the book leaves it out or it is a draft: it
/// is what the player is writing. A viewed game and the analysis board are
/// nobody's book.
///
/// Nothing is read until a table that shows marks is up ([watch]). It
/// notifies when the files or the book change; the board's own changes are
/// the session's to tell.
final class BookMoves extends ChangeNotifier {
  BookMoves({
    required this._session,
    required this._shelf,
    required this._books,
  }) {
    _shelf.addListener(_changed);
    _books.addListener(_changed);
  }

  final DocumentSession _session;
  final RepertoireShelf _shelf;
  final Books _books;

  /// The chapter on the board, indexed from the session's own tree.
  ({GameTree tree, RepertoireIndex index})? _live;

  int _watching = 0;
  bool _reading = false;
  bool _disposed = false;

  void watch() {
    if (_watching++ == 0) _changed();
  }

  void unwatch() {
    if (_watching > 0) _watching--;
  }

  /// What was read last stays while the files are read again, so the marks
  /// do not go and come as a chapter saves itself.
  void _changed() {
    if (_disposed || _watching == 0) return;
    if (_shelf.stale && _shelf.problem == null && !_reading) {
      unawaited(_read());
    }
    notifyListeners();
  }

  Future<void> _read() async {
    _reading = true;
    try {
      await _shelf.read(gone: () => _disposed || _watching == 0);
    } finally {
      _reading = false;
    }
    if (!_disposed) notifyListeners();
  }

  /// What the active book's chapters for [side] play.
  List<(ChapterRef, RepertoireIndex)> chapters(Side side) => [
    for (final ref in _shelf.refs)
      if (_books.includes(ref))
        if (_liveFor(ref) ?? _shelf.indexOf(ref) case final index?
            when index.side == side)
          (ref, index),
  ];

  /// The moves [chapters] play at [position] ([Fen.position]), by UCI.
  Map<String, SeenMove> seenAt(String position, Side side) =>
      _seenIn(chapters(side), position);

  static Map<String, SeenMove> _seenIn(
    List<(ChapterRef, RepertoireIndex)> chapters,
    String position,
  ) {
    final seen = <String, SeenMove>{};
    for (final (ref, index) in chapters) {
      for (final move
          in index.movesAt(position)?.values ?? const <IndexedMove>[]) {
        (seen[move.node.uci] ??= []).add((move, ref));
      }
    }
    return seen;
  }

  /// What the book says at [fen], for the player of [side], to a reader in
  /// [repertoire].
  BookHere at(Fen fen, Side side, {String? repertoire}) {
    final chapters = this.chapters(side);
    if (_open() case final open? when open.$2.side == side) {
      if (chapters.every((chapter) => chapter.$1 != open.$1)) {
        chapters.add(open);
      }
    }
    final moves = [
      for (final seen in _seenIn(chapters, fen.position).values)
        (
          seen.fold(0, (sum, s) => sum + s.$1.lines),
          BookMove._of(seen, repertoire),
        ),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    return BookHere._(
      [for (final (_, move) in moves) move],
      fen.whiteToMove == (side == Side.white) ? const [] : chapters,
      repertoire,
    );
  }

  (ChapterRef, RepertoireIndex)? _open() {
    final ref = _session.source;
    if (ref == null || _session.isScratch) return null;
    final index = _liveFor(ref);
    return index == null ? null : (ref, index);
  }

  /// The chapter on the board when it is [ref], indexed from the session's
  /// tree as it stands now.
  RepertoireIndex? _liveFor(ChapterRef ref) {
    final chapter = _session.chapter;
    final tree = _session.tree;
    if (_session.source != ref || chapter == null || tree == null) return null;
    if (chapter.game != null) return null;
    final live = _live;
    // Playing the chapter from the other side keeps its tree.
    if (live != null &&
        identical(live.tree, tree) &&
        live.index.side == chapter.side) {
      return live.index;
    }
    final index = RepertoireIndex.of(tree, chapter.side);
    _live = (tree: tree, index: index);
    return index;
  }

  @override
  void dispose() {
    _disposed = true;
    _shelf.removeListener(_changed);
    _books.removeListener(_changed);
    super.dispose();
  }
}

/// What the book says at one position.
final class BookHere {
  const BookHere._(this.moves, this._answers, this._repertoire);

  static const nothing = BookHere._([], [], null);

  /// The moves it plays there, most lines first.
  final List<BookMove> moves;

  /// At the opponent's turn, the chapters that may answer a move of theirs
  /// the book writes after another order of moves; none at the player's own.
  final List<(ChapterRef, RepertoireIndex)> _answers;
  final String? _repertoire;

  /// The book's move that leads to [after], or null: one it plays here, and
  /// a move of the opponent's that comes to a position it answers.
  BookMove? leadingTo(Fen after) {
    final position = after.position;
    for (final move in moves) {
      if (move.after.isAt(position)) return move;
    }
    final seen = [
      for (final (ref, index) in _answers)
        if (index.movesAt(position)?.isNotEmpty ?? false)
          if (index.into(position) case final into?) (into, ref),
    ];
    return seen.isEmpty ? null : BookMove._of(seen, _repertoire);
  }

  /// Its moves that lead to none of [listed]: the ones a table over other
  /// people's games has no row for.
  List<BookMove> beside(Iterable<Fen> listed) {
    final there = {for (final after in listed) after.position};
    return [
      for (final move in moves)
        if (!there.contains(move.after.position)) move,
    ];
  }
}
