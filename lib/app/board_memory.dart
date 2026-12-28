import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;

import '../chess/pgn/analysis_board.dart';
import '../chess/pgn/chapter.dart';
import '../chess/pgn/game_tree.dart';
import '../diagnostics/log.dart';
import '../storage/analysis_boards.dart';
import '../storage/disk_problems.dart';
import '../storage/pending_writes.dart';
import '../workspace/document/document_session.dart';
import 'document_tabs.dart';

/// Keeps the analysis boards in the tabs for the next launch, each in a file
/// of the app's own: no file of the user's holds them.
///
/// A board is written a second after it last changed, one write per burst,
/// and forgotten when its tab is closed or nothing is left on it. Which tabs
/// they are in is the settings' to say (`PlaceMemory`).
final class BoardMemory {
  BoardMemory({
    required this._store,
    required this._documents,
    required this._session,
    required this._pending,
    this.delay = const Duration(seconds: 1),
  });

  final AnalysisBoards _store;
  final DocumentTabs _documents;
  final DocumentSession _session;
  final PendingWrites _pending;
  final Duration delay;

  /// The boards as last written or read, by id. Chapters are values, so the
  /// same one is the same board.
  final _kept = <String, TabBoard>{};
  Timer? _timer;
  bool _watching = false;

  /// The boards of the last run, for their tabs. One that cannot be read
  /// again as a chapter stays on the disk and is left out.
  Future<List<TabBoard>> load() async {
    for (final saved in await _store.all()) {
      try {
        final chapter = await readChapter(
          name: analysisBoardName,
          text: saved.text,
        );
        final at = NodePath.of(saved.cursor);
        final board = (
          id: saved.id,
          name: saved.name,
          chapter: chapter,
          cursor: chapter.tree.nodeAt(at) == null ? const NodePath.root() : at,
          side: saved.black ? Side.black : Side.white,
          asked: saved.asked,
        );
        if (!isBlankBoard(chapter)) _kept[saved.id] = board;
      } on Object catch (error) {
        log.w('bring back the analysis board ${saved.id}', error);
      }
    }
    return [..._kept.values];
  }

  /// Starts keeping the boards, those of the last run in their tabs again.
  void start() {
    if (_watching) return;
    _watching = true;
    _session.anyChange.addListener(_changed);
    _documents.tabs.addListener(_changed);
  }

  void _changed() {
    _timer?.cancel();
    _timer = Timer(delay, flush);
  }

  /// Writes what changed now, rather than when its second is up: the window
  /// is closing or losing focus.
  void flush() {
    _timer?.cancel();
    _timer = null;
    if (!_watching) return;
    final boards = {for (final board in _documents.boards) board.id: board};
    for (final id in _kept.keys.toList()) {
      if (boards.containsKey(id)) continue;
      _kept.remove(id);
      _inTurn(id, () => _store.drop(id));
    }
    for (final MapEntry(key: id, value: board) in boards.entries) {
      if (_kept[id] == board) continue;
      _kept[id] = board;
      _inTurn(id, () => _write(board));
    }
  }

  Future<void> _write(TabBoard board) async {
    try {
      await _store.keep(
        SavedBoard(
          id: board.id,
          name: board.name,
          text: writeChapter(board.chapter),
          cursor: board.cursor.indexes,
          black: board.side == Side.black,
          asked: board.asked,
        ),
      );
    } on Object {
      // Not on the disk: the next change or the close tries again.
      if (_kept[board.id] == board) _kept.remove(board.id);
      rethrow;
    }
  }

  /// The writes take turns, so a board dropped is not written after that.
  /// The window waits for them as it closes, and asks about one that failed.
  Future<void> _tail = Future.value();
  void _inTurn(String id, Future<void> Function() job) {
    final work = _done(id, _tail, job);
    _tail = work;
    unawaited(
      _pending.track<String?>(
        this,
        work,
        label: 'Analysis board',
        obligation: (BoardMemory, id),
        problem: (problem) => problem,
      ),
    );
  }

  /// [job] once [before] is over; answers why it could not be done, or null.
  Future<String?> _done(
    String id,
    Future<void> before,
    Future<void> Function() job,
  ) async {
    await before;
    try {
      await job();
      return null;
    } on Object catch (error) {
      log.w('keep the analysis board $id', error);
      return failedBecause('It was not kept for the next launch.', error);
    }
  }

  void dispose() {
    _timer?.cancel();
    if (!_watching) return;
    _watching = false;
    _session.anyChange.removeListener(_changed);
    _documents.tabs.removeListener(_changed);
  }
}
