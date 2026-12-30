import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../../chess/game_filter.dart';
import '../../chess/pgn/chapter_line.dart';
import '../../chess/pgn/reading_place.dart';
import '../../diagnostics/log.dart';
import '../../storage/pending_writes.dart';
import '../../storage/viewer_places.dart';
import '../../workspace/document/document_session.dart';
import '../../workspace/explorer/file_filter.dart';
import 'pgn_viewer.dart';

/// Keeps where the reader is in each file [PgnViewer] opens, and puts them
/// back there: the game and move, and how the viewer lists the games. Tells
/// its listeners when [problem] changes.
///
/// Reading metadata follows the immutable document. Latest snapshots coalesce
/// per path; disposal stops capture, never the saves already accepted.
///
/// A step through the moves of one game waits [settleDelay] for the cursor
/// to settle before it is written, so holding an arrow key or AutoPlay does
/// not rewrite the preferences file on every move; another game, sort,
/// filter, perspective or file is written at once.
final class ViewerReading extends ChangeNotifier {
  ViewerReading(
    this._viewer, {
    required this.session,
    required this.filter,
    required this.pending,
    required this.store,
    this.locateElsewhere = _locateElsewhere,
  });
  final PgnViewer _viewer;
  final DocumentSession session;
  final FileFilter filter;
  final PendingWrites pending;
  final ViewerPlaces? store;

  static const settleDelay = Duration(seconds: 1);

  /// Finds a place in a long file off the UI isolate; a test may fail it.
  final Future<int> Function(ReadingPlace place, List<ChapterLine> games)
  locateElsewhere;
  final _queued = <String, ReadingPlace>{};
  Future<void>? _writing;
  bool _disposed = false;

  /// The restore whose place is still being looked for; capture waits for
  /// it. Only the newest restore counts: an older one that finishes late
  /// must not let capture write the newer file's first game over its place.
  Object? _restore;
  bool get _restoring => _restore != null;
  ChapterLine? _keyOf;
  String? _key;
  String? problem;
  GameFilter? _restoredFilter;
  Timer? _settle;
  Completer<void>? _settled;
  String? _lastPath;
  ReadingPlace? _last;

  void start() {
    session.anyChange.addListener(_moved);
    filter.addListener(_filterChanged);
  }

  Future<ReadingPlace?> load(String path) async {
    await _writing;
    if (_queued[path] case final accepted?) return accepted;
    try {
      return await store?.load(path);
    } on Object catch (error) {
      _failed(error);
      return null;
    }
  }

  Future<void> restore(ReadingPlace? place, bool Function() current) async {
    _restore = null;
    if (place == null) {
      filter.apply(GameFilter.none);
      capture();
      return;
    }
    final chapter = session.chapter;
    final cursor = session.cursor.value;
    final filtering = filter.filter;
    final sorting = _viewer.sort;
    if (chapter == null) return;
    final ticket = _restore = Object();
    var lost = false;
    try {
      final lines = chapter.lines;
      final int game;
      try {
        game = lines.length < 500
            ? place.locate(lines)
            : await locateElsewhere(place, lines);
      } on Object catch (error) {
        // The file stays open where it opened; the place kept for it is
        // left as it is for the next opening rather than overwritten.
        log.w('find the viewer reading position', error);
        lost = true;
        if (!_disposed && identical(_restore, ticket)) {
          problem = 'Could not find your place in this file.';
          notifyListeners();
        }
        return;
      }
      if (_disposed ||
          !identical(_restore, ticket) ||
          !current() ||
          !identical(session.chapter, chapter) ||
          session.cursor.value != cursor ||
          filter.filter != filtering ||
          _viewer.sort != sorting) {
        return;
      }
      _viewer.sortBy(place.sort);
      _restoredFilter = place.filter.isEmpty ? null : place.filter;
      filter.apply(place.filter);
      if (game >= 0) {
        session.showGame(game);
        final tree = session.tree;
        if (tree != null &&
            (place.fen == null || tree.fenAt(place.path).value == place.fen)) {
          session.cursor.goTo(place.path);
        }
      }
    } finally {
      if (identical(_restore, ticket)) {
        _restore = null;
        if (!lost) capture();
      }
    }
    _filterChanged();
    capture();
  }

  void _filterChanged() {
    if (_restoring || filter.busy) return;
    if (_restoredFilter == filter.applied) {
      _restoredFilter = null;
      if (filter.problem == null && filter.kept == 0) {
        filter.apply(GameFilter.none);
      }
    }
    capture();
  }

  /// Keeps the place now: an open, a restore, a sort, a filter or a
  /// followed player.
  void capture() => _capture(soon: false);

  /// The cursor or the document moved: a step within the same game waits
  /// for the cursor to settle.
  void _moved() => _capture(soon: true);

  void _capture({required bool soon}) {
    final path = _viewer.file?.path;
    final game = session.game;
    final lines = session.chapter?.lines;
    if (_disposed ||
        _restoring ||
        store == null ||
        path == null ||
        game == null ||
        lines == null ||
        game >= lines.length ||
        session.hasHeldEdits ||
        filter.busy) {
      return;
    }
    final line = lines[game];
    if (!identical(_keyOf, line)) {
      _keyOf = line;
      _key = readingGameKey(line);
    }
    final place = ReadingPlace(
      game: game,
      key: _key!,
      path: session.cursor.value,
      fen: session.cursor.fen.value,
      sort: _viewer.sort,
      filter: filter.applied,
      perspective: _viewer.perspective,
    );
    _queued[path] = place;
    final last = _last;
    final sameGame =
        path == _lastPath &&
        last != null &&
        last.game == place.game &&
        last.key == place.key &&
        last.sort == place.sort &&
        last.filter == place.filter &&
        last.perspective == place.perspective;
    _lastPath = path;
    _last = place;
    if (soon && sameGame) return _writeSoon();
    unawaited(retry());
  }

  /// Writes the queued places once the cursor has been still for
  /// [settleDelay]. Shutdown waits for the timer as for any accepted write.
  void _writeSoon() {
    _settle?.cancel();
    _settle = Timer(settleDelay, () => unawaited(retry()));
    if (_settled == null) {
      final settled = _settled = Completer<void>();
      unawaited(pending.track(this, settled.future, label: 'Reading position'));
    }
  }

  /// Writes every queued place now.
  Future<void> retry() {
    _settle?.cancel();
    _settle = null;
    final settled = _settled;
    _settled = null;
    final work = _write();
    // A failure is reported by the write's own obligation, not by the wait.
    settled?.complete(work.then((_) {}, onError: (Object _) {}));
    return work;
  }

  Future<void> _write() {
    if (_writing != null) return _writing!;
    if (_queued.isEmpty) return Future.value();
    final work = _writing = _drain().whenComplete(() => _writing = null);
    return pending.track(
      this,
      work,
      label: 'Reading position',
      obligation: this,
      problem: (_) => problem,
    );
  }

  Future<void> _drain() async {
    while (_queued.isNotEmpty) {
      final entry = _queued.entries.first;
      try {
        await store!.save(entry.key, entry.value);
      } on Object catch (error) {
        _failed(error);
        return;
      }
      if (identical(_queued[entry.key], entry.value)) _queued.remove(entry.key);
      if (problem != null) {
        problem = null;
        if (!_disposed) notifyListeners();
      }
    }
  }

  void _failed(Object error) {
    log.w('keep viewer reading position', error);
    problem = 'The reading position could not be kept. Move again to retry.';
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_settle != null) unawaited(retry());
    session.anyChange.removeListener(_moved);
    filter.removeListener(_filterChanged);
    super.dispose();
  }
}

/// [ReadingPlace.locate], on another isolate when the file has changed
/// around the game. The games go as their texts: a string is shared, while
/// thirty thousand games' headers and moves would be copied here first.
Future<int> _locateElsewhere(ReadingPlace place, List<ChapterLine> games) =>
    place.isWhereItWas(games)
    ? Future.value(place.game)
    : _locateIn(place, [for (final line in games) line.text]);

/// Top level, so the closure sent carries only [place] and [texts]: one made
/// inside a [ViewerReading] method shares its context with the closures
/// there that hold `this`, and so would try to send the session and
/// everything it holds.
Future<int> _locateIn(ReadingPlace place, List<String> texts) =>
    Isolate.run(() => place.locateIn(texts));
