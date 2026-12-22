/// The kept versions undo and redo can still put back, whatever their age.
///
/// A restore is refused unless the store still has the version it writes
/// (`pgn_file_store.dart`), and versions thin out as they age
/// (`version_thinning.dart`). So whoever holds saves that can be taken back
/// or put back answers for them here, and thinning leaves those alone. It is
/// asked for what is held, not told a number of saves: under any number of
/// saves undone and made anew, the oldest one can still be reached.
///
/// One for the app, as the kept versions are: every store reads and thins
/// the same archive.
abstract final class UndoReach {
  static final _holders = <Object, Iterable<String> Function()>{};

  /// [holder] can put back the versions whose content hashes [hashes]
  /// answers, asked each time, until it is [release]d.
  static void hold(Object holder, Iterable<String> Function() hashes) =>
      _holders[holder] = hashes;

  static void release(Object holder) => _holders.remove(holder);

  /// The content hash of every version that can still be put back.
  static Set<String> get hashes => {
    for (final held in _holders.values) ...held(),
  };
}
