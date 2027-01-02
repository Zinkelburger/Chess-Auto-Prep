import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../../chess/explorer_answer.dart';
import '../../chess/explorer_choice.dart';
import '../../chess/fen.dart';
import '../../chess/game_filter.dart';
import '../../chess/move_sequence.dart' show normalSan;
import '../../chess/pgn/move_label.dart' show plainSans;
import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/disk_problems.dart';
import '../../storage/disk_usage.dart';
import '../../storage/master_corpus.dart';
import '../../storage/master_lines.dart' show PositionGames;
import '../../storage/pending_writes.dart';
import '../../storage/pgn_document_store.dart';
import '../../storage/pgn_file_picker.dart';
import '../../workspace/explorer/game_fetcher.dart';
import 'found_positions.dart';
import 'twic_download.dart';

enum DatabaseActivity { idle, reading, importing }

/// What the database is, said on the page while it is empty and on hover
/// after that.
const databaseAbout =
    'Games from The Week in Chess (theweekinchess.com), a free weekly '
    'bulletin of recent tournament games, and the PGN files you import. The '
    'explorer’s TWIC source reads them.';

/// Browsing and adding to the master games database at [path]. One search
/// runs at a time: a newer one stops the one it overtakes, so typing never
/// queues SQLite workers and a slow search never holds up the next.
///
/// A search is a position and the rules together ([CorpusFilter.rules]). The
/// games that reach the position are found first and the rules read only
/// those; what they played next is [answer].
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
    this.rest = const Duration(milliseconds: 150),
    this.patience = const Duration(seconds: 10),
  });

  /// How long the rules may take before the page says so and how to stop.
  final Duration patience;

  /// How long typing a rule's value must rest before the games are
  /// searched.
  final Duration delay;

  /// How long the board must rest on a position it was walked to before the
  /// position is searched, so a held arrow key asks once.
  final Duration rest;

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

  /// Whether there is nothing to search: the file was looked at and holds no
  /// game, or there is no file to keep.
  bool get vacant => path == null || (_looked && size.games == 0);
  bool _looked = false;

  /// Moves on when the database holds other games, or has more of them
  /// indexed, than the last time it was read: what was found in it before
  /// is out of date. Indexing moves it once, at its end.
  ValueListenable<int> get edition => _edition;
  final _edition = ValueNotifier(0);

  /// The size [edition] is of; [size] itself counts down as games are
  /// indexed.
  CorpusSize _sizeRead = emptyCorpus;

  /// How many games the rules keep, on every page together; null while
  /// they are being counted or could not be.
  int? total;

  /// The games the [page] was picked from, when a position was searched for.
  PositionGames? _pageAmong;

  /// What the games kept played from the position searched for, once it is
  /// known; until then what the last search found, which [answered] says.
  ({Fen position, ExplorerAnswer answer})? get answer => _answer;
  ({Fen position, ExplorerAnswer answer})? _answer;

  /// Whether [total] is of the search on the page.
  bool get counted => _counted == _key();

  /// Whether [answer] is about the search on the page.
  bool get answered => _answer != null && _answerOf == _key();
  String? _answerOf;

  /// The position searched for: the start, which every game reaches, when
  /// none is set.
  Fen get position => filter.rules.position ?? Fen.initial;

  /// The games that reach the positions looked at last.
  final _places = FoundPositions();

  /// Whether the rules have been read against the games, or counted, for
  /// longer than [patience].
  bool slow = false;

  /// Whether games are being indexed for positions and the material and
  /// castling rules.
  bool indexing = false;
  bool _stopIndexing = false;
  DatabaseActivity activity = DatabaseActivity.idle;

  /// What went wrong: with the last job, until the next one or a search the
  /// player makes, else with the last read, until the next.
  String? get problem => _jobProblem ?? _readProblem;

  /// Of an import, indexing, a deletion, a game kept or something refused.
  String? _jobProblem;

  /// Of the search on the page or a measurement of the storage.
  String? _readProblem;

  /// What the last job came to, until the next one or a search the player
  /// makes.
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

  /// Whether the database may have changed since [size] was read.
  bool _sizeStale = true;

  Future<void> search(CorpusFilter value) {
    _typing?.cancel();
    _forgetJob();
    filter = value;
    return _read();
  }

  /// Searches for the games that reach [position], with the rules as they
  /// are; at once, or when the board was [walked] there, once it rests.
  void look(Fen position, {bool walked = false}) {
    final wanted = position.position;
    if (wanted == this.position.position) return;
    _typing?.cancel();
    _forgetJob();
    filter = filter.copyWith(
      rules: wanted == Fen.initial.position
          ? filter.rules.copyWith(clearPosition: true)
          : filter.rules.copyWith(position: position),
      offset: 0,
    );
    if (walked && rest > Duration.zero) {
      _notify();
      _typing = Timer(rest, () => unawaited(_read()));
    } else {
      unawaited(_read());
    }
  }

  /// What the last job came to has been read: another starts, or the player
  /// goes on searching.
  void _forgetJob() {
    _jobProblem = null;
    message = null;
  }

  /// Every rule and the order off; the position stays.
  Future<void> clearRules() =>
      search(CorpusFilter(rules: GameFilter(position: filter.rules.position)));

  /// The next page (1) or the one before (−1).
  Future<void> turn(int by) =>
      search(filter.copyWith(offset: filter.offset + by * corpusPageGames));

  /// How many plies into [game], of the ones on the [page], its search first
  /// finds it: at the position searched for, else at the end of a `Moves`
  /// rule's moves; null when the search names no place in it.
  int? plyIn(CorpusGame game) {
    if (_pageAmong case final among?) return among.plyIn(game.id);
    if (!filter.rules.readsMoves) return null;
    return filter.rules.reachIn([
      for (final san in plainSans(game.moves)) normalSan(san),
    ]);
  }

  /// Takes [rules] as they are typed; the games are searched once the
  /// typing rests.
  void editRules(GameFilter rules) {
    final same = _sameSearch(rules);
    filter = filter.copyWith(rules: rules, offset: same ? null : 0);
    _notify();
    if (same) return;
    _typing?.cancel();
    _forgetJob();
    _typing = Timer(delay, () => unawaited(_read()));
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
      asked.position?.position ?? '',
      for (final rule in active)
        '${rule.field}\n${rule.rule.name}\n${rule.value}',
      if (active.length > 1) '${asked.any}',
    ].join('\n\n');
  }

  /// The search on the page and the edition of the database it is of.
  String _key() => '${_edition.value}\n${_signature()}';

  /// Reads the database again: its size, which another part of the app may
  /// have changed, and the games of the search.
  Future<void> refresh() {
    _sizeStale = true;
    return _read();
  }

  Future<void> _read() async {
    _overtake();
    if (_reading || _waits) return;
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

  /// Stops the search and the count that are running.
  void _overtake() {
    if (_disposed) return;
    _revision++;
    _overtaken.complete();
    _overtaken = Completer<void>();
    _answered();
  }

  /// Whether a search waits for what is under way, which reads the database
  /// again at its end: an import, or a deletion, which Windows refuses while
  /// anything reads the file.
  bool get _waits =>
      _disposed || activity == DatabaseActivity.importing || removing != null;

  /// Starts the wait for what the rules keep. It is never cut short: a
  /// count over every game takes a minute and is still wanted.
  void _asked() {
    _answered();
    if (filter.rules.active.isEmpty) return;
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
    while (!_waits) {
      final revision = _revision;
      activity = DatabaseActivity.reading;
      _readProblem = null;
      _asked();
      _notify();
      if (await _readOnce(path, revision)) return;
    }
  }

  /// One search, start to first page; false when a newer one overtook it.
  Future<bool> _readOnce(String path, int revision) async {
    bool overtaken() => _disposed || revision != _revision;
    if (_sizeStale) {
      final read = await corpus.size(path);
      if (overtaken()) return _disposed;
      _looked = true;
      switch (read) {
        case CorpusRead(:final value):
          _sizeStale = false;
          size = value;
          if (value != _sizeRead) {
            _sizeRead = value;
            _places.clear();
            _edition.value++;
          }
        case CorpusFailure(:final detail):
          _readProblem = detail;
      }
    }
    PositionGames? among;
    if (filter.rules.position case final position?) {
      switch (await _reaching(path, position)) {
        case CorpusRead(:final value):
          among = value.games;
        case CorpusFailure(:final detail):
          if (overtaken()) return _disposed;
          _nothing(detail);
          return true;
      }
      if (overtaken()) return _disposed;
    }
    final result = await corpus.search(
      path,
      filter,
      among: among,
      cancel: _overtaken.future,
    );
    if (overtaken()) return _disposed;
    switch (result) {
      case CorpusRead(:final value):
        page = value;
        _pageAmong = among;
        unawaited(_count(path, revision, among));
      case CorpusFailure(:final detail):
        _nothing(detail);
    }
    return true;
  }

  /// The search failed: no games, and why.
  void _nothing(String detail) {
    page = (games: const [], more: false);
    _pageAmong = null;
    total = null;
    _answer = null;
    _counted = null;
    _answered();
    _readProblem = detail;
  }

  /// The games that reach [position], found now or a moment ago.
  Future<CorpusResult<CorpusPosition>> _reaching(
    String path,
    Fen position,
  ) async {
    if (_places.at(position) case final found?) return CorpusRead(found);
    final read = await corpus.reaching(
      path,
      position,
      cancel: _overtaken.future,
    );
    if (read case CorpusRead(:final value)) _places.keep(position, value);
    return read;
  }

  /// Counts the games the search keeps and what they played next, after
  /// their first page is up: the page stops at a hundred matches and the
  /// count reads them all. Another page of the same search keeps the count
  /// it has.
  ///
  /// With no position set the table is of every game's first move, so the
  /// games are only gone through for it when all of them are indexed: the
  /// count is of the rest too.
  Future<void> _count(String path, int revision, PositionGames? among) async {
    final search = _key();
    if (_counted == search) return _answered();
    _counted = search;
    final position = this.position;
    final ruled = filter.rules.active.isNotEmpty;
    total = ruled ? null : among?.length ?? size.games;
    bool overtaken() {
      if (!_disposed && revision == _revision) return false;
      if (_counted == search) _counted = null;
      return true;
    }

    CorpusPosition? found;
    if (among != null || size.unplaced == 0 && size.games > 0) {
      final read = await _reaching(path, position);
      if (overtaken()) return;
      if (read case CorpusRead(:final value)) found = value;
    }
    var answer = found?.answer;
    if (ruled) {
      final result = await corpus.count(
        path,
        filter,
        among: found?.games,
        cancel: _overtaken.future,
      );
      if (overtaken()) return;
      switch (result) {
        case CorpusRead(:final value):
          total = value.games;
          answer = value.answer;
        case CorpusFailure():
          total = null;
          answer = null;
      }
    }
    _answer = answer == null ? null : (position: position, answer: answer);
    _answerOf = search;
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

  /// Whether a PGN file can be added now.
  bool get canImport =>
      path != null && activity == DatabaseActivity.idle && !busy;

  /// Whether TWIC can be asked for now, where it is offered.
  bool get canDownload => activity != DatabaseActivity.importing;

  /// What to wait for while [busy], other than the action asked for.
  String get wait => indexing
      ? 'Wait for the indexing to finish, or stop it.'
      : removing != null
      ? 'Wait for the deletion to finish.'
      : download?.running ?? false
      ? 'Wait for the TWIC download to finish.'
      : 'Wait for the import to finish.';

  /// Reads every game a position, material or castling search skips yet,
  /// a few thousand at a time until none is left or [stopIndexing]. Each
  /// batch is kept as it finishes, so a stopped run goes on from there.
  Future<void> indexGames() async {
    final path = this.path;
    if (path == null || indexing || _disposed) return;
    if (busy || activity == DatabaseActivity.importing) {
      message = wait;
      return _notify();
    }
    indexing = true;
    _stopIndexing = false;
    _forgetJob();
    _notify();
    var indexed = 0;
    var failed = false;
    final before = size.games;
    while (!_stopIndexing && !_disposed) {
      final batch = corpus.indexGames(path);
      pending.watch(this, batch);
      final result = await batch;
      if (_disposed) return;
      switch (result) {
        case CorpusFailure(:final detail):
          _jobProblem = detail;
          failed = true;
          _stopIndexing = true;
        case CorpusRead(:final value):
          indexed += value.indexed;
          size = _withUnindexed(value.left);
          if (value.left == 0) _stopIndexing = true;
      }
      _notify();
    }
    indexing = false;
    final done = size.unplaced == 0 && size.unindexed == 0;
    await refresh();
    if (_disposed) return;
    if (!failed) {
      final left = before - size.games;
      message = !done
          ? 'Stopped. Index games again to go on.'
          : left > 0
          ? 'Indexed ${_games(indexed)} · '
                '${_number(left)} repeated or unreadable left out.'
          : 'Indexed ${_games(indexed)}.';
    }
    _notify();
    // The index is part of the file the Storage total measured.
    await measure();
  }

  void stopIndexing() {
    if (!indexing) return;
    _stopIndexing = true;
    _notify();
  }

  /// Whether a stop was asked for and the batch under way is finishing.
  bool get stoppingIndex => indexing && _stopIndexing;

  CorpusSize _withUnindexed(int left) => (
    games: size.games,
    unindexed: min(size.unindexed, left),
    unplaced: min(size.unplaced, left),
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
      message = wait;
      _notify();
      return;
    }
    _forgetJob();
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
      message = wait;
      _notify();
      return;
    }
    activity = DatabaseActivity.importing;
    _forgetJob();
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
          message = counts == (0, 0)
              ? 'This file was already imported.'
              : counts.$1 == 0
              ? 'No new games · ${_number(counts.$2)} skipped.'
              : 'Imported ${_games(counts.$1)} · '
                    '${_number(counts.$2)} skipped.';
          filter = CorpusFilter(
            rules: GameFilter(position: filter.rules.position),
          );
        case CorpusFailure(:final detail):
          _jobProblem = detail;
      }
    }
    activity = DatabaseActivity.idle;
    // Also after one that failed: a search made meanwhile waits for this.
    await refresh();
    _notify();
    // The database grew: the Storage total was measured before it.
    if (source != null) await measure();
  }

  Future<ChapterRef?> keep(CorpusGame game) async {
    final path = this.path;
    if (path == null || opening != null || _disposed) return null;
    opening = game.id;
    _jobProblem = null;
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
            _jobProblem = failedWithDetail('Could not keep the game.', detail);
        }
      case CorpusFailure(:final detail):
        _jobProblem = detail;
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
      if (!_disposed) _readProblem = 'Could not measure the storage.';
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
    _forgetJob();
    _overtake();
    _notify();
    switch (await deleteDerivedFile(store.path)) {
      case null:
        message = 'Deleted ${store.name} · freed ${formatBytes(store.bytes)}.';
      case final detail:
        _jobProblem = 'Could not delete ${store.name}: $detail';
    }
    removing = null;
    if (_disposed) return;
    await measure();
    await refresh();
  }

  /// Says why what was asked could not be done, as a job that failed does.
  void refuse(String reason) {
    _jobProblem = reason;
    _notify();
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
    _edition.dispose();
    super.dispose();
  }
}

String _games(int count) => count == 1 ? '1 game' : '${_number(count)} games';

String _number(int n) => NumberFormat.decimalPattern().format(n);

Future<List<StoreUsage>> _measure(StoragePlaces places) => measureStorage(
  places.stores,
  support: places.support,
  derived: places.derived,
);
