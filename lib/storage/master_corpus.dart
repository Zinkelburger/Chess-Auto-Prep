import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:sqlite3/sqlite3.dart';

import '../chess/game_filter.dart';
import '../diagnostics/log.dart';
import 'disk_problems.dart';
import 'master_book.dart';
import 'master_games_import.dart';
import 'master_players.dart';
import 'master_search.dart';
import 'master_shapes.dart' as shapes;

/// Which master games a page lists: the games [rules] keep, the same rules
/// the PGN Viewer's Filter tab applies to a file, from the game at [offset]
/// of them. What is typed is only ever a value SQLite compares or a
/// pattern Dart matches, never SQL. Pagination bounds the results even for
/// a multi-million-game corpus.
final class CorpusFilter {
  const CorpusFilter({
    this.rules = GameFilter.none,
    this.offset = 0,
    this.strongestFirst = false,
  });
  final GameFilter rules;
  final int offset;
  final bool strongestFirst;

  CorpusFilter copyWith({
    GameFilter? rules,
    int? offset,
    bool? strongestFirst,
  }) => CorpusFilter(
    rules: rules ?? this.rules,
    offset: offset ?? this.offset,
    strongestFirst: strongestFirst ?? this.strongestFirst,
  );
}

/// The games on a page.
const corpusPageGames = 100;

typedef CorpusGame = ({
  int id,
  String white,
  String black,
  String event,
  String date,
  String eco,
  String result,
  int whiteElo,
  int blackElo,
});

typedef CorpusPage = ({List<CorpusGame> games, bool more});

/// How much a corpus holds and where it came from: the span of dates its
/// games were played on, the TWIC issues it was built from (0 when none),
/// how many PGN files were imported into it, and how many of its games the
/// material and castling rules cannot read yet ([MasterCorpus.indexShapes]).
typedef CorpusSize = ({
  int games,
  int unindexed,
  int bytes,
  String firstDate,
  String lastDate,
  int firstIssue,
  int lastIssue,
  int imports,
});

const CorpusSize emptyCorpus = (
  games: 0,
  unindexed: 0,
  bytes: 0,
  firstDate: '',
  lastDate: '',
  firstIssue: 0,
  lastIssue: 0,
  imports: 0,
);

sealed class CorpusResult<T> {
  const CorpusResult();
}

final class CorpusRead<T> extends CorpusResult<T> {
  const CorpusRead(this.value);
  final T value;
}

final class CorpusFailure<T> extends CorpusResult<T> {
  const CorpusFailure(this.detail);

  /// The sentence the page shows; the error itself is in the log.
  final String detail;
}

/// The master games database, browsed and added to. Reads open it read-only;
/// [importPgn] writes it through `master_games_import.dart`.
abstract interface class MasterCorpus {
  Future<CorpusResult<CorpusSize>> size(String path);

  /// One page of the games [filter] keeps. A search that [cancel] overtakes
  /// is abandoned, whatever it answers.
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    Future<void>? cancel,
  });

  /// How many games [filter] keeps, on every page together.
  Future<CorpusResult<int>> count(
    String path,
    CorpusFilter filter, {
    Future<void>? cancel,
  });
  Future<CorpusResult<String>> game(String path, int id);
  Future<CorpusResult<(int, int)>> importPgn(String source, String path);

  /// Who in the database a player known by [names], and by their [fide] ID
  /// when they have one, could be ([masterPeople]).
  Future<CorpusResult<List<MasterPerson>>> people(
    String path,
    List<String> names, {
    int? fide,
  });

  /// The games of [people], newest first, as PGN texts ([masterGamesOf]).
  Future<CorpusResult<List<String>>> gamesOf(
    String path,
    List<MasterName> people,
  );

  /// Reads the next few thousand games the material and castling rules
  /// cannot search yet, and says how many it read and how many are left.
  Future<CorpusResult<({int indexed, int left})>> indexShapes(String path);
}

final class SqliteMasterCorpus implements MasterCorpus {
  const SqliteMasterCorpus();

  @override
  Future<CorpusResult<CorpusSize>> size(String path) =>
      _read('measure master games', _unread, () {
        if (!File(path).existsSync()) return emptyCorpus;
        final db = _open(path);
        try {
          final count = db.select('SELECT count(*) AS n FROM games').first;
          var bytes = 0;
          for (final suffix in ['', '-wal', '-shm']) {
            final file = File('$path$suffix');
            if (file.existsSync()) bytes += file.lengthSync();
          }
          // Dates like `????.??.??` sort after the digits; only real years
          // bound the span, read along the date index where there is one.
          String date(String order) =>
              db
                      .select(
                        "SELECT date FROM games WHERE date >= '1' "
                        "AND date < '3' ORDER BY date $order LIMIT 1",
                      )
                      .firstOrNull?['date']
                  as String? ??
              '';
          final tables = {
            for (final row in db.select(
              "SELECT name FROM sqlite_master WHERE type = 'table'",
            ))
              row['name'] as String,
          };
          final issues = tables.contains('twic_issues')
              ? db
                    .select(
                      'SELECT min(issue) AS lo, max(issue) AS hi '
                      'FROM twic_issues',
                    )
                    .first
              : null;
          final imports = tables.contains('imports')
              ? db.select('SELECT count(*) AS n FROM imports').first['n'] as int
              : 0;
          final games = count['n'] as int;
          return (
            games: games,
            unindexed: games - shapes.shapedGames(db),
            bytes: bytes,
            firstDate: date('ASC'),
            lastDate: date('DESC'),
            firstIssue: issues?['lo'] as int? ?? 0,
            lastIssue: issues?['hi'] as int? ?? 0,
            imports: imports,
          );
        } finally {
          db.close();
        }
      });

  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    Future<void>? cancel,
  }) async {
    final known = _hitsFor(path);
    final result = await _read(
      'browse master games',
      _unread,
      () => _search(path, filter, known),
      cancel: cancel,
    );
    switch (result) {
      case CorpusRead(:final value):
        if (value.$2 case final hits?) _lastHits = (path: path, hits: hits);
        return CorpusRead(value.$1);
      case CorpusFailure(:final detail):
        return CorpusFailure(detail);
    }
  }

  @override
  Future<CorpusResult<int>> count(
    String path,
    CorpusFilter filter, {
    Future<void>? cancel,
  }) {
    final known = _hitsFor(path);
    return _read(
      'count master games',
      _unread,
      () => _count(path, filter, known),
      cancel: cancel,
    );
  }

  @override
  Future<CorpusResult<({int indexed, int left})>> indexShapes(String path) =>
      _read(
        'index master games',
        (error) =>
            failedBecause('Could not index the master games database.', error),
        () => shapes.indexShapes(path),
      );

  @override
  Future<CorpusResult<List<MasterPerson>>> people(
    String path,
    List<String> names, {
    int? fide,
  }) => _read(
    'find a player in the master games',
    _unread,
    () => _onDatabase(path, (db) => masterPeople(db, names, fide: fide)),
  );

  @override
  Future<CorpusResult<List<String>>> gamesOf(
    String path,
    List<MasterName> people,
  ) => _read(
    'read a player’s master games',
    _unread,
    () => _onDatabase(path, (db) => masterGamesOf(db, people)),
  );

  @override
  Future<CorpusResult<String>> game(String path, int id) async =>
      switch (await _read(
        'open master game',
        (error) => failedBecause('Could not open that game.', error),
        () => SqliteMasterBook(path).gamePgn('$id'),
      )) {
        CorpusRead(value: final text?) => CorpusRead(text),
        CorpusRead() => const CorpusFailure(
          'That game is no longer available.',
        ),
        CorpusFailure(:final detail) => CorpusFailure(detail),
      };

  @override
  Future<CorpusResult<(int, int)>> importPgn(String source, String path) =>
      _read(
        'import master games PGN',
        (error) => ['Import failed.', ?describeImportFailure(error)].join(' '),
        () => importMasterPgn(path, source),
      );
}

/// [work] off the UI isolate; a failure is logged and answered as the
/// sentence [describe] writes for it. When [cancel] completes first the
/// isolate is killed, so a search nobody waits for stops reading; SQLite
/// closes what it had open when the isolate's memory is collected.
Future<CorpusResult<T>> _read<T>(
  String action,
  String Function(Object error) describe,
  FutureOr<T> Function() work, {
  Future<void>? cancel,
}) async {
  try {
    if (cancel == null) return CorpusRead(await Isolate.run(work));
    final value = await _killable(work, cancel);
    if (value == null) return const CorpusFailure('');
    return CorpusRead(value.$1);
  } on Object catch (error) {
    log.w(action, error);
    return CorpusFailure(describe(error));
  }
}

/// What the shape rules of the last search found, so its next page and its
/// count do not read every game's shape again. The query checks that it
/// still names its rules and the games indexed.
({String path, ShapeHits hits})? _lastHits;

ShapeHits? _hitsFor(String path) =>
    _lastHits?.path == path ? _lastHits?.hits : null;

/// What the spawned isolate runs. Made here, away from [_killable]'s port
/// and completer, which a closure made beside them would try to send.
Future<void> Function(SendPort) _answering<T>(FutureOr<T> Function() work) =>
    (answer) async => Isolate.exit(answer, (await work(),));

/// [work]'s answer from another isolate, or null when [cancel] came first.
Future<(T,)?> _killable<T>(FutureOr<T> Function() work, Future<void> cancel) {
  final done = Completer<(T,)?>();
  final port = RawReceivePort();
  Isolate? isolate;
  var cancelled = false;
  port.handler = (Object? message) {
    port.close();
    if (done.isCompleted) return;
    switch (message) {
      case (final T value,):
        done.complete((value,));
      case [final Object error, final Object? stack]:
        done.completeError(
          RemoteError('$error', '$stack'),
          StackTrace.fromString('$stack'),
        );
      default:
        // The isolate exited without an answer: it was killed.
        done.complete(null);
    }
  };
  unawaited(
    Isolate.spawn(
      _answering(work),
      port.sendPort,
      onError: port.sendPort,
      onExit: port.sendPort,
      debugName: 'master games',
    ).then(
      (spawned) {
        isolate = spawned;
        if (cancelled) spawned.kill(priority: Isolate.immediate);
      },
      onError: (Object error, StackTrace stack) {
        port.close();
        if (!done.isCompleted) done.completeError(error, stack);
      },
    ),
  );
  unawaited(
    cancel.then((_) {
      cancelled = true;
      isolate?.kill(priority: Isolate.immediate);
    }),
  );
  return done.future;
}

String _unread(Object error) =>
    failedBecause('Could not read the master games database.', error);

/// A game with a real year, not `????.??.??`.
const _dated = "date >= '1' AND date < '3'";

Database _open(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  db.execute('PRAGMA busy_timeout = 2000');
  return db;
}

/// [work] on the database at [path], or an empty list where there is none.
List<T> _onDatabase<T>(String path, List<T> Function(Database) work) {
  if (!File(path).existsSync()) return [];
  final db = _open(path);
  try {
    return work(db);
  } finally {
    db.close();
  }
}

(CorpusPage, ShapeHits?) _search(
  String path,
  CorpusFilter filter,
  ShapeHits? known,
) {
  if (!File(path).existsSync()) {
    return ((games: <CorpusGame>[], more: false), null);
  }
  final db = _open(path);
  try {
    final query = GameQuery(db, filter.rules, known: known);
    final (where, args) = (query.where, query.args);
    const page = corpusPageGames + 1;
    List<Row> select(String also, String order, int limit, int offset) =>
        db.select(
          'SELECT id, white, black, event, date, eco, result, white_elo, '
          'black_elo FROM games WHERE ($where) AND $also '
          'ORDER BY $order LIMIT ? OFFSET ?',
          [...args, limit, offset],
        );
    final offset = filter.offset.clamp(0, 100000000);
    final List<Row> rows;
    if (filter.strongestFirst) {
      rows = select(
        '1',
        'min(coalesce(white_elo, 0), coalesce(black_elo, 0)) DESC, '
            '($_dated) DESC, date DESC, id DESC',
        page,
        offset,
      );
    } else {
      // Dates like `????.??.??` sort after the digits, so the dated games
      // are paged first along the date index and the undated ones after.
      rows = [...select(_dated, 'date DESC, id DESC', page, offset)];
      if (rows.length < page) {
        final dated = rows.isNotEmpty
            ? offset + rows.length
            : db
                      .select(
                        'SELECT count(*) AS n FROM games '
                        'WHERE ($where) AND $_dated',
                        args,
                      )
                      .first['n']
                  as int;
        rows.addAll(
          select(
            // The complement of [_dated] spelled so the date index finds it.
            "(date < '1' OR date >= '3')",
            'id DESC',
            page - rows.length,
            max(0, offset - dated),
          ),
        );
      }
    }
    return (
      (
        games: rows.take(corpusPageGames).map(_game).toList(),
        more: rows.length > corpusPageGames,
      ),
      query.hits,
    );
  } finally {
    db.close();
  }
}

int _count(String path, CorpusFilter filter, ShapeHits? known) {
  if (!File(path).existsSync()) return 0;
  final db = _open(path);
  try {
    final query = GameQuery(db, filter.rules, known: known);
    return db
            .select(
              'SELECT count(*) AS n FROM games WHERE ${query.where}',
              query.args,
            )
            .first['n']
        as int;
  } finally {
    db.close();
  }
}

CorpusGame _game(Row row) => (
  id: row['id'] as int,
  white: row['white'] as String? ?? '',
  black: row['black'] as String? ?? '',
  event: row['event'] as String? ?? '',
  date: row['date'] as String? ?? '',
  eco: row['eco'] as String? ?? '',
  result: row['result'] as String? ?? '*',
  whiteElo: row['white_elo'] as int? ?? 0,
  blackElo: row['black_elo'] as int? ?? 0,
);
