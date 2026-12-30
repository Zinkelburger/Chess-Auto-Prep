import 'package:flutter/foundation.dart';

import '../../storage/pending_writes.dart';
import '../../storage/recent_pgn_files.dart';

/// The PGN files opened before, newest first, over the store that keeps them.
///
/// The list is kept by read, change, write, and two of those overlapping
/// would each write over what the other added, so they take turns. A file
/// added is shown at once and stays shown while its write waits; the write is
/// accepted once and outlives this owner, and [load] tries again what failed.
final class RecentPgns extends ChangeNotifier {
  RecentPgns(this._store, this._pending);

  /// How many files are remembered.
  static const most = 10;

  final RecentFiles _store;
  final PendingWrites _pending;

  List<String> _paths = const [];
  String? _problem;

  /// The files whose addition is not kept yet, oldest first, each under the
  /// request that added it.
  final _unsaved = <Object, String>{};
  Future<void> _turn = Future.value();
  bool _disposed = false;

  /// Absolute paths.
  List<String> get paths => _paths;

  /// Why the list could not be read or kept, or null when it could.
  String? get problem => _problem;

  /// Retries accepted additions before reading the list. Failed additions
  /// remain owned by the registry even when this owner has been replaced.
  Future<void> load() async {
    await _pending.retry(_store);
    await _inTurn(() async {
      final read = await _store.load();
      if (_disposed) return;
      final unsaved = _pending.unfinished(_store).firstOrNull;
      switch (read) {
        case RecentFilesListed(:final paths):
          _show(paths);
          _problem = unsaved?.detail;
        case RecentFilesUnreadable():
          _problem = unsaved?.detail ?? _unreadable;
      }
      notifyListeners();
    });
  }

  /// Puts [path] at the top. Additions are kept in the order they are asked
  /// for; done when this one has been tried.
  Future<void> add(String path) {
    final intent = Object();
    _unsaved[intent] = path;
    _paths = _first(path, _paths);
    final accepted = _pending.accept<String?>(
      resource: _store,
      label: 'Recent files',
      work: () => _inTurn(() => _keep(intent, path)),
      problem: (detail) => detail,
      blocked: () => _problem ?? 'An earlier recent file was not saved.',
    );
    final kept = accepted.run().then<void>((_) {});
    notifyListeners();
    return kept;
  }

  /// Applies the accepted addition to the latest persisted list. Disposal only
  /// stops notifications: it cannot abandon the accepted write or its result.
  /// Repeating an addition changes nothing, also after a lost save
  /// acknowledgement.
  Future<String?> _keep(Object intent, String path) async {
    try {
      switch (await _store.load()) {
        case RecentFilesUnreadable():
          _problem = _unreadable;
        case RecentFilesListed(:final paths):
          final next = _first(path, paths);
          _show(next);
          if (await _store.save(next)) {
            _unsaved.remove(intent);
            _problem = null;
          } else {
            _problem = 'The recent files list was not saved.';
          }
      }
    } on Object catch (error) {
      _problem = 'The recent files list was not saved: $error';
    }
    if (!_disposed) notifyListeners();
    return _problem;
  }

  /// Keeps accepted, unsaved additions visible across a read of the list.
  void _show(List<String> paths) {
    _paths = List.unmodifiable(paths);
    for (final path in _unsaved.values) {
      _paths = _first(path, _paths);
    }
  }

  /// Reads and writes take turns. Only accepted additions enter
  /// [PendingWrites]; a successful read must never acknowledge an earlier
  /// failed write.
  Future<T> _inTurn<T>(Future<T> Function() job) {
    final run = _turn.then((_) => job());
    _turn = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  static const _unreadable = 'The recent files could not be read.';

  /// [paths] with [path] at the top, once, as many as the list keeps.
  static List<String> _first(String path, List<String> paths) =>
      List.unmodifiable(
        [path, ...paths.where((other) => other != path)].take(most),
      );

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
