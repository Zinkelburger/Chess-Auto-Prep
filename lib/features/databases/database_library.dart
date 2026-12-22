import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../chess/explorer_answer.dart';
import '../../chess/explorer_choice.dart';
import '../../chess/game_filter.dart';
import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/disk_problems.dart';
import '../../storage/disk_usage.dart';
import '../../storage/master_corpus.dart';
import '../../storage/pending_writes.dart';
import '../../storage/pgn_document_store.dart';
import '../../storage/pgn_file_picker.dart';
import '../../workspace/explorer/game_fetcher.dart';
import 'twic_download.dart';

enum DatabaseActivity { idle, reading, importing }

/// What the database is, said on the page under its heading.
const databaseAbout =
    'Games from The Week in Chess (theweekinchess.com), a free weekly '
    'bulletin of recent tournament games, and the PGN files you import. The '
    'explorer’s TWIC source reads them.';

/// Browsing and adding to the master games database at [path]. One search
/// runs at a time: a newer one stops the one it overtakes, so typing never
/// queues SQLite workers and a slow search never holds up the next.
final class DatabaseLibrary extends ChangeNotifier {
  DatabaseLibrary({
    required this.path,
    required this.corpus,
    required this.picker,
    required this.documents,
    required this.collections,
    required this.pending,
    this.download,
    this.places,
    this.measureWith = _measure,
    this.delay = const Duration(milliseconds: 300),
    this.patience = const Duration(seconds: 10),
  });

  /// How long the rules may take before the page says so and how to stop.
  final Duration patience;

  /// How long typing a rule's value must rest before the games are
  /// searched.
  final Duration delay;

  /// `<support>/master_games.db`; null where there is none to keep.
  final String? path;

  /// Whether the page offers TWIC: a first download or bringing it up to
  /// date, both into [path].
  bool get offersDownload => download != null;
  final MasterCorpus corpus;
  final PgnFilePicker picker;
  final PgnDocumentStore documents;
  final String collections;
  final PendingWrites pending;
  final TwicDownload? download;

  /// What the Storage list measures; null hides it.
  final StoragePlaces? places;

  /// Measures [places]: [measureStorage], unless a test says otherwise.
  final Future<List<StoreUsage>> Function(StoragePlaces places) measureWith;
  List<StoreUsage> storage = const [];
  bool measuring = false;

  /// The store being deleted, until its files are gone.
  String? removing;
  CorpusFilter filter = const CorpusFilter();
  CorpusPage page = (games: const [], more: false);
  CorpusSize size = emptyCorpus;

  /// How many games the rules keep, on every page together; null while
  /// they are being counted or could not be.
  int? total;

  /// Whether the rules have been read against the games, or counted, for
  /// longer than [patience].
  bool slow = false;

  /// Whether games are being indexed for the material and castling rules.
  bool indexing = false;
  bool _stopIndexing = false;
  DatabaseActivity activity = DatabaseActivity.idle;
  String? problem;
  String? message;
  int? opening;
  int _revision = 0;
  int get revision => _revision;
  bool _reading = false;
  bool _disposed = false;
  Timer? _typing;
  Timer? _waiting;

  /// Completed when a newer search starts, which stops the one running.
  var _overtaken = Completer<void>();

  /// The search whose [total] is known or being counted.
  String? _counted;

  Future<void> search(CorpusFilter value) {
    _typing?.cancel();
    filter = value;
    return refresh();
  }

  /// Takes [rules] as they are typed; the games are searched once the
  /// typing rests.
  void editRules(GameFilter rules) {
    final same = _sameSearch(rules);
    filter = filter.copyWith(rules: rules, offset: same ? null : 0);
    _notify();
    if (same) return;
    _typing?.cancel();
    _typing = Timer(delay, () => unawaited(refresh()));
  }

  /// Takes [rules] at once: a rule added or removed, all turned to any.
  Future<void> applyRules(GameFilter rules) async {
    if (_sameSearch(rules)) {
      filter = filter.copyWith(rules: rules);
      return _notify();
    }
    await search(filter.copyWith(rules: rules, offset: 0));
  }

  /// Whether [rules] keep the games the rules already here keep: a blank
  /// row added or removed, or all turned to any over one rule.
  bool _sameSearch(GameFilter rules) => _signature(rules) == _signature();

  String _signature([GameFilter? rules]) {
    final asked = rules ?? filter.rules;
    final active = asked.active;
    return [
      for (final rule in active)
        '${rule.field}\n${rule.rule.name}\n${rule.value}',
      if (active.length > 1) '${asked.any}',
    ].join('\n\n');
  }

  Future<void> refresh() async {
    _revision++;
    _overtaken.complete();
    _overtaken = Completer<void>();
    _answered();
    if (_reading || _disposed || activity == DatabaseActivity.importing) return;
    _reading = true;
    try {
      await _readLatest();
    } finally {
      _reading = false;
      if (activity == DatabaseActivity.reading) {
        activity = DatabaseActivity.idle;
      }
      _notify();
    }
  }

  /// Starts the wait for what the rules keep. It is never cut short: a
  /// count over every game takes a minute and is still wanted.
  void _asked() {
    _answered();
    if (filter.rules.isEmpty) return;
    _waiting = Timer(patience, () {
      slow = true;
      _notify();
    });
  }

  void _answered() {
    _waiting?.cancel();
    slow = false;
  }

  Future<void> _readLatest() async {
    final path = this.path;
    if (path == null) return;
    while (!_disposed) {
      final revision = _revision;
      activity = DatabaseActivity.reading;
      problem = null;
      _asked();
      _notify();
      final count = await corpus.size(path);
      if (_disposed) return;
      if (revision != _revision) continue;
      final result = await corpus.search(
        path,
        filter,
        cancel: _overtaken.future,
      );
      if (_disposed) return;
      if (revision != _revision) continue;
      switch (count) {
        case CorpusRead(:final value):
          size = value;
        case CorpusFailure(:final detail):
          problem = detail;
      }
      switch (result) {
        case CorpusRead(:final value):
          page = value;
          unawaited(_count(path, revision));
        case CorpusFailure(:final detail):
          page = (games: const [], more: false);
          total = null;
          _counted = null;
          _answered();
          problem = detail;
      }
      return;
    }
  }

  /// Counts the games the rules keep, after their first page is up: the
  /// page stops at a hundred matches and the count reads them all. Another
  /// page of the same search keeps the count it has.
  Future<void> _count(String path, int revision) async {
    final search = '${size.games}\n${size.unindexed}\n${_signature()}';
    if (filter.rules.isEmpty) {
      total = size.games;
      _counted = search;
      return;
    }
    if (_counted == search) return _answered();
    _counted = search;
    total = null;
    final result = await corpus.count(path, filter, cancel: _overtaken.future);
    if (_disposed || revision != _revision) {
      if (_counted == search && total == null) _counted = null;
      return;
    }
    total = switch (result) {
      CorpusRead(:final value) => value,
      CorpusFailure() => null,
    };
    _answered();
    _notify();
  }

  /// Whether an import, a TWIC download or a deletion is writing the
  /// database. This owner runs one at a time: SQLite would make the second
  /// wait on the first's lock and then fail.
  bool get busy =>
      activity == DatabaseActivity.importing ||
      indexing ||
      (download?.running ?? false) ||
      removing != null;

  /// What to wait for while [busy], other than the action asked for.
  String get _wait => indexing
      ? 'Wait for the indexing to finish, or stop it.'
      : removing != null
      ? 'Wait for the deletion to finish.'
      : download?.running ?? false
      ? 'Wait for the TWIC download to finish.'
      : 'Wait for the import to finish.';

  /// Reads every game the material and castling rules cannot search yet,
  /// a few thousand at a time until none is left or [stopIndexing]. Each
  /// batch is kept as it finishes, so a stopped run goes on from there.
  Future<void> indexGames() async {
    final path = this.path;
    if (path == null || indexing || _disposed) return;
    if (busy || activity == DatabaseActivity.importing) {
      message = _wait;
      return _notify();
    }
    indexing = true;
    _stopIndexing = false;
    problem = null;
    message = null;
    _notify();
    var indexed = 0;
    while (!_stopIndexing && !_disposed) {
      final batch = corpus.indexShapes(path);
      pending.watch(this, batch);
      final result = await batch;
      if (_disposed) return;
      switch (result) {
        case CorpusFailure(:final detail):
          problem = detail;
          _stopIndexing = true;
        case CorpusRead(:final value):
          indexed += value.indexed;
          size = _withUnindexed(value.left);
          if (value.left == 0) _stopIndexing = true;
      }
      _notify();
    }
    indexing = false;
    if (problem == null) {
      final games = indexed == 1 ? '1 game' : '$indexed games';
      message = size.unindexed == 0
          ? 'Indexed $games.'
          : 'Stopped. Index games again to go on.';
    }
    await refresh();
  }

  void stopIndexing() {
    if (!indexing) return;
    _stopIndexing = true;
    _notify();
  }

  /// Whether a stop was asked for and the batch under way is finishing.
  bool get stoppingIndex => indexing && _stopIndexing;

  CorpusSize _withUnindexed(int unindexed) => (
    games: size.games,
    unindexed: unindexed,
    bytes: size.bytes,
    firstDate: size.firstDate,
    lastDate: size.lastDate,
    firstIssue: size.firstIssue,
    lastIssue: size.lastIssue,
    imports: size.imports,
  );

  /// Downloads [weeks] of TWIC into the database, unless an import or a
  /// deletion is writing it.
  Future<void> downloadTwic(int weeks) async {
    final download = this.download;
    if (download == null || download.running || _disposed) return;
    if (busy) {
      message = _wait;
      _notify();
      return;
    }
    final work = download.start(weeks);
    _notify();
    await work;
    if (_disposed) return;
    _notify();
    await refresh();
    await measure();
  }

  Future<void> importFile() async {
    final database = path;
    if (database == null || activity != DatabaseActivity.idle || _disposed) {
      return;
    }
    if (busy) {
      message = _wait;
      _notify();
      return;
    }
    activity = DatabaseActivity.importing;
    problem = null;
    message = null;
    _notify();
    final source = await picker.pickPgn();
    if (_disposed) return;
    if (source != null) {
      final work = corpus.importPgn(source, database);
      pending.watch(this, work);
      final result = await work;
      if (_disposed) return;
      switch (result) {
        case CorpusRead(value: final counts):
          message = counts.$1 == 0
              ? 'This file was already imported.'
              : 'Imported ${counts.$1 == 1 ? '1 game' : '${counts.$1} games'} · ${counts.$2} skipped.';
          filter = const CorpusFilter();
        case CorpusFailure(:final detail):
          problem = detail;
      }
    }
    activity = DatabaseActivity.idle;
    // A failed import stays visible until the user retries or refreshes.
    if (problem == null) await refresh();
    _notify();
    // The database grew: the Storage total was measured before it.
    if (source != null) await measure();
  }

  Future<ChapterRef?> keep(CorpusGame game) async {
    final path = this.path;
    if (path == null || opening != null || _disposed) return null;
    opening = game.id;
    problem = null;
    _notify();
    final result = await corpus.game(path, game.id);
    if (_disposed) return null;
    ChapterRef? kept;
    switch (result) {
      case CorpusRead(:final value):
        // Twelve hex digits tell games apart and keep the name under the
        // length at which it would be cut mid-word.
        final digest = '${sha256.convert(utf8.encode(value))}'.substring(0, 12);
        final name = gameFileName(
          ExplorerGame(
            id: digest,
            white: game.white,
            black: game.black,
            result: game.result,
            event: game.event,
          ),
          ExplorerSource.twic,
          sourceName: 'database',
        );
        final ref = ChapterRef.at(
          p.join(collections, 'database games', '$name.pgn'),
        );
        switch (await documents.create(ref, value)) {
          case Created() || Collision():
            kept = ref;
          case IoFailure(:final detail):
            problem = failedWithDetail('Could not keep the game.', detail);
        }
      case CorpusFailure(:final detail):
        problem = detail;
    }
    if (_disposed) return null;
    opening = null;
    _notify();
    return kept;
  }

  /// Measures every kept store. Never throws: a measurement that fails is
  /// logged and said on the problem line, and the last sizes stay. A
  /// request made while one runs measures once more after it: the running
  /// one may have sized a store that has since been deleted.
  Future<void> measure() async {
    if (places == null || _disposed) return;
    if (measuring) {
      _measureAgain = true;
      return;
    }
    measuring = true;
    _notify();
    try {
      do {
        _measureAgain = false;
        final places = this.places;
        if (places == null) break;
        storage = await measureWith(places);
      } while (_measureAgain && !_disposed);
    } on Object catch (error) {
      log.w('measure storage', error);
      if (!_disposed) problem = 'Could not measure the storage.';
    } finally {
      measuring = false;
      _measureAgain = false;
      _notify();
    }
  }

  bool _measureAgain = false;

  /// Deletes a removable store's files and frees the space. Refused while a
  /// download or import could be writing it.
  Future<void> remove(StoreUsage store) async {
    if (!store.removable || busy || _disposed) return;
    removing = store.path;
    problem = null;
    message = null;
    _notify();
    switch (await deleteDerivedFile(store.path)) {
      case null:
        message = 'Deleted ${store.name} · freed ${formatBytes(store.bytes)}.';
      case final detail:
        problem = 'Could not delete ${store.name}: $detail';
    }
    removing = null;
    if (_disposed) return;
    await measure();
    await refresh();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _revision++;
    _typing?.cancel();
    _waiting?.cancel();
    _overtaken.complete();
    download?.dispose();
    super.dispose();
  }
}

Future<List<StoreUsage>> _measure(StoragePlaces places) => measureStorage(
  places.stores,
  support: places.support,
  derived: places.derived,
);
