part of 'document_session.dart';

/// Where the reader is in the document on screen: the move the cursor is on,
/// and a line read out of a comment, shown on the board in its place.
///
/// It notifies for its own moves only, the cursor's as a
/// `ValueListenable<NodePath>` and the comment line's apart; the session
/// notifies for the document. Moving the cursor puts the board back on the
/// file. Only the session puts the cursor on a path it has not checked: one
/// it found in the document it just put up.
final class DocumentCursor implements ValueListenable<NodePath> {
  DocumentCursor._(this._tree, this._shownTo, this._stays, this._session) {
    _path
      ..addListener(closeCommentLine)
      ..addListener(_forgetNoteAsked)
      ..addListener(() => folds.openTo(value));
  }

  final DocumentSession _session;

  /// The move whose note was asked to be written, until the box for it, which
  /// may not be on screen yet, has taken the keys.
  final noteAsked = ValueNotifier<NodePath?>(null);

  /// Gone from that move, nobody waits to write about it.
  void _forgetNoteAsked() {
    if (noteAsked.value != value) noteAsked.value = null;
  }

  /// The side lines the reader has folded; the cursor opens the ones it goes
  /// into.
  late final folds = LineFolds(
    () => (
      file: _session._source ?? _session.analysisPage,
      game: _session.game,
      games: _session._chapter?.lines ?? const [],
      arrangement: _session._arrangement,
    ),
    _tree,
    () => value,
  );

  /// The move tree of the document on screen, read at every step.
  final GameTree? Function() _tree;

  /// The session's [DocumentSession.shownTo]: the cursor cannot pass it.
  final NodePath? Function() _shownTo;

  /// The session's [DocumentSession.cursorStays]: only the document changing
  /// under it moves the cursor.
  final bool Function() _stays;

  final _path = ValueNotifier<NodePath>(const NodePath.root());
  final _commentLine = ValueNotifier<CommentLine?>(null);

  /// The move the pointer rests on beside the board, drawn there as an arrow.
  final pointed = PointedMove();

  /// The move the cursor is on; the root before the first move.
  @override
  NodePath get value => _path.value;

  /// Notifies when the cursor moves, and only then.
  @override
  void addListener(VoidCallback listener) => _path.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _path.removeListener(listener);

  /// Puts the cursor on [path] as it is: the session's, for the document it
  /// just put up or changed.
  void _place(NodePath path) => _path.value = path;

  /// The move the cursor is on; null at the root.
  MoveNode? get currentMove => _tree()?.nodeAt(value);

  /// The position of the file at the cursor.
  Fen get fen => _tree()?.fenAt(value) ?? Fen.initial;

  /// A line written in a comment, shown on the board in place of the
  /// cursor's position; null otherwise. None of it is in the file: the cursor
  /// stays on the comment's move, the board takes no moves, and moving in or
  /// changing the file puts the board back on it.
  ValueListenable<CommentLine?> get commentLine => _commentLine;

  /// The position on the board: the comment line's while one is shown.
  Fen get boardFen => _commentLine.value?.fen ?? fen;

  /// How [boardFen] came about, for the engine to see a repetition.
  PlayedFrom? get boardPlayed {
    final line = _commentLine.value;
    return _played([
      for (final move in line?.moves.take(line.at + 1) ?? const <PvMove>[])
        (san: move.san, uci: move.uci, after: move.after),
    ]);
  }

  /// How the position after [moves], played on from the cursor, came about.
  PlayedFrom? playedOn(List<MoveNode> moves) =>
      _played([for (final move in moves) _asPlayed(move)]);

  PlayedFrom? _played(List<HistoryMove> further) {
    final tree = _tree();
    return repeatableMoves(tree?.rootFen ?? Fen.initial, [
      if (tree != null) ...tree.lineTo(value).map(_asPlayed),
      ...further,
    ]);
  }

  static HistoryMove _asPlayed(MoveNode move) =>
      (san: move.san, uci: move.uci, after: move.fen);

  /// The move that reached [boardFen], as UCI, for the highlight.
  String? get boardLastMove => _commentLine.value?.move.uci ?? currentMove?.uci;

  /// Reads the line written in a comment on the move at [from], as far as
  /// its move at [at]. When the file already plays those moves from there,
  /// the cursor follows them instead; otherwise the board shows the line
  /// and the file is left as it is.
  void showCommentLine(NodePath from, List<PvMove> moves, int at) {
    final tree = _tree();
    if (tree == null || _shownTo() != null || _stays()) return;
    if (!from.isRoot && tree.nodeAt(from) == null) return;
    final inFile = pathPlaying(tree, from, moves.take(at + 1));
    if (inFile != null) {
      closeCommentLine();
      _path.value = inFile;
      return;
    }
    _path.value = from;
    _commentLine.value = CommentLine(from: from, moves: moves, at: at);
  }

  /// Puts the board back on the file's position.
  void closeCommentLine() => _commentLine.value = null;

  /// Moves the cursor; a path not in the tree is ignored. Going to the move
  /// the cursor is already on still puts the board back on the file. Nothing
  /// moves it while a lesson has the board.
  void goTo(NodePath path) {
    final tree = _tree();
    if (path == value) closeCommentLine();
    if (tree == null || path == value || _stays()) return;
    if (!path.isRoot && tree.nodeAt(path) == null) return;
    if (_shownTo() case final limit? when !limit.startsWith(path)) return;
    _path.value = path;
  }

  /// The next move of the file, or of the comment line on the board.
  void forward() {
    if (_commentLine.value case final line?) {
      if (line.at + 1 < line.moves.length) {
        _commentLine.value = line.atMove(line.at + 1);
      }
      return;
    }
    goTo(value.mainChild);
  }

  /// The move before in the file; while a comment line is on the board, its
  /// move before, and from its first move back to the file.
  void back() {
    if (_commentLine.value case final line?) {
      _commentLine.value = line.at == 0 ? null : line.atMove(line.at - 1);
      return;
    }
    goTo(value.parent);
  }

  void toStart() => goTo(const NodePath.root());

  /// Steps into the first variation that branches off where the cursor is:
  /// the move played instead of the main continuation. Whether there was
  /// one to step into.
  bool enterVariation() {
    final variation = value.child(1);
    if (_tree()?.nodeAt(variation) == null) return false;
    goTo(variation);
    return value == variation;
  }

  /// Back out of the variation the cursor is in, to the move of the line
  /// it branches from. Whether the cursor was in one.
  bool leaveVariation() {
    final branch = value.branchPoint;
    if (branch == null) return false;
    goTo(branch);
    return value == branch;
  }

  void toEnd() {
    final tree = _tree();
    if (tree != null) goTo(tree.endOfLineFrom(value));
  }

  void _dispose() {
    folds.dispose();
    noteAsked.dispose();
    pointed.dispose();
    _path.dispose();
    _commentLine.dispose();
  }
}
