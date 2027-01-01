import 'dart:async';

import 'package:collection/collection.dart' show IterableExtension;
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../chess/fen.dart';
import '../../chess/pgn/comment_text.dart' show displayComment;
import '../../chess/pgn/game_tree.dart';
import '../../chess/repertoire_index.dart';
import '../../storage/chapter_files.dart';
import '../../storage/chapter_tree.dart' show chapterFolder;
import '../document/document_session.dart';
import 'books.dart';
import 'repertoire_shelf.dart';
import 'walked_book.dart';

/// A move as each chapter that plays it has it.
typedef SeenMove = List<(IndexedMove, ChapterRef)>;

/// What a chapter is called to a reader in [repertoire], the one on screen:
/// its own name there, else with whose it is, since every repertoire has its
/// `Main`.
String chapterNameIn(String? repertoire, ChapterRef ref) =>
    ref.repertoire == repertoire
    ? ref.fullName
    : '${ref.repertoire} · ${ref.fullName}';

/// One move the book plays, and the chapters that play it.
final class BookMove {
  const BookMove({
    required this.uci,
    required this.san,
    required this.after,
    required this.chapters,
  });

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
            name: chapterNameIn(repertoire, ref),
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
/// is what the player is writing. So do the chapters in it, where its lines go
/// on. A viewed game and the analysis board are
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
    _session.addListener(_followSource);
  }

  final DocumentSession _session;
  final RepertoireShelf _shelf;
  final Books _books;

  /// The chapter on the board, indexed from the session's own tree.
  ({GameTree tree, RepertoireIndex index})? _live;

  /// The same without its model games.
  ({RepertoireIndex all, RepertoireIndex? lines})? _liveLines;

  /// The chapter that was open when the files were last up to date. Its own
  /// saves since then change nothing here, since it is read from the session.
  ({ChapterRef? source})? _currentFor;
  ChapterRef? _source;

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
    if (_disposed) return;
    if (!_shelf.stale) _currentFor = (source: _session.source);
    if (_watching == 0) return;
    if (_behind && _shelf.problem == null && !_reading) unawaited(_read());
    notifyListeners();
  }

  /// Another chapter: what was written to the one left is read now.
  void _followSource() {
    if (_session.source == _source) return;
    _source = _session.source;
    _changed();
  }

  /// Whether every change to the files has been read.
  bool get current => !_shelf.stale;

  /// Whether the files changed by more than the open chapter's own saves.
  bool get _behind {
    if (!_shelf.stale) return false;
    final source = _session.source;
    return source == null ||
        _currentFor != (source: source) ||
        !_shelf.changedOnly(source.path);
  }

  /// Completes once the chapters can be looked up: read at least once, and
  /// again where another chapter was open since; or, when [again], with
  /// every change there is. Throws when they cannot be read.
  Future<void> ready({bool again = false}) async {
    final settled =
        _shelf.version > 0 &&
        !again &&
        _currentFor == (source: _session.source);
    if (settled || !_shelf.stale) return;
    await _shelf.read(gone: () => _disposed);
    if (_shelf.problem case final problem? when !_disposed) {
      throw StateError(problem);
    }
  }

  /// The side whose book counts for the board: the chapter's own, whichever
  /// way the board is turned, and the board's for a game or an analysis.
  Side get side => _open()?.$2.side ?? _session.orientation;

  /// The chapters [at] looks in for [side], as the gap walk takes them.
  WalkedBook walked() {
    final open = _open();
    return WalkedBook(open: open?.$2, others: beside(open?.$1, side));
  }

  /// The book's chapters for [side] and the ones in [chapter], but [chapter]
  /// itself, its repertoire's first.
  List<(ChapterRef, RepertoireIndex)> beside(ChapterRef? chapter, Side side) {
    final others = [
      for (final other in _around(chapter, side))
        if (other.$1 != chapter) other,
    ];
    bool near((ChapterRef, RepertoireIndex) other) =>
        other.$1.repertoire == chapter?.repertoire;
    return [...others.where(near), ...others.whereNot(near)];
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
  List<(ChapterRef, RepertoireIndex)> chapters(Side side) =>
      _around(null, side);

  /// [chapters], and the ones in [chapter] though the book leaves them out.
  List<(ChapterRef, RepertoireIndex)> _around(ChapterRef? chapter, Side side) =>
      [
        for (final ref in _shelf.refs)
          if (_books.includes(ref) ||
              chapter != null && p.isWithin(chapterFolder(chapter), ref.path))
            if (_liveFor(ref) ?? _shelf.indexOf(ref) case final index?
                when index.side == side)
              (ref, index),
      ];

  /// [chapters] without their model games, which are there to be read and no
  /// part of the repertoire.
  List<(ChapterRef, RepertoireIndex)> linesFor(Side side) => [
    for (final (ref, index) in chapters(side))
      if (_linesOf(ref, index) case final lines?) (ref, lines),
  ];

  RepertoireIndex? _linesOf(ChapterRef ref, RepertoireIndex index) {
    if (!identical(index, _live?.index)) return _shelf.linesOf(ref);
    if (_liveLines case final known? when identical(known.all, index)) {
      return known.lines;
    }
    final lines = linesIndex(_session.chapter!, index);
    _liveLines = (all: index, lines: lines);
    return lines;
  }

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
          in index.playedAt(position)?.values ?? const <IndexedMove>[]) {
        (seen[move.node.uci] ??= []).add((move, ref));
      }
    }
    return seen;
  }

  /// What the book says at [fen], for the player of [side], to a reader in
  /// [repertoire].
  BookHere at(Fen fen, Side side, {String? repertoire}) {
    final opened = _open();
    final chapters = _around(opened?.$1, side);
    if (opened case final open? when open.$2.side == side) {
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
    _session.removeListener(_followSource);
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
        if (index.playedAt(position)?.isNotEmpty ?? false)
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
