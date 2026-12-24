import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../chess/explorer_answer.dart';
import '../chess/fen.dart';
import '../chess/game_filter.dart';
import '../diagnostics/log.dart';
import 'disk_problems.dart';
import 'master_book.dart';
import 'master_games_import.dart';
import 'master_index.dart' as index show indexGames;
import 'master_index.dart' show IndexTable, gamesLeftOut, notLeftOut;
import 'master_lines.dart';
import 'master_players.dart';
import 'master_search.dart';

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

/// One listed game; [moves] is its main line as the database writes it
/// (`1. e4 e5 2. Nf3`), empty when it cannot be unpacked.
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
  String moves,
});

typedef CorpusPage = ({List<CorpusGame> games, bool more});

/// The games that reach a position, and what they played from it.
typedef CorpusPosition = ({PositionGames games, ExplorerAnswer answer});

/// How many games a filter keeps on every page together, and what they
/// played from the position it was asked with; null when there was none.
typedef CorpusCount = ({int games, ExplorerAnswer? answer});

/// How much a corpus holds and where it came from: the span of dates its
/// games were played on, the TWIC issues it was built from (0 when none),
/// how many PGN files were imported into it, and how many of its games are
/// not indexed yet ([MasterCorpus.indexGames]): [unindexed] for the material
/// and castling rules, [unplaced] for positions.
typedef CorpusSize = ({
  int games,
  int unindexed,
  int unplaced,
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
  unplaced: 0,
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

  /// The games that reach [position], by any moves and at any move: the
  /// same position the PGN Viewer's `Reaching this position` finds
  /// ([Fen.position]). Games not indexed for positions are left out. A
  /// search that [cancel] overtakes is abandoned, whatever it answers.
  Future<CorpusResult<CorpusPosition>> reaching(
    String path,
    Fen position, {
    Future<void>? cancel,
  });

  /// One page of the games [filter]'s rules keep, of those in [among] when
  /// it is given.
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  });

  /// How many games [filter]'s rules keep, on every page together, of those
  /// in [among] when it is given, and what those played from there.
  Future<CorpusResult<CorpusCount>> count(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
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

  /// Reads the next few thousand games that are not indexed yet, and says
  /// how many it read and how many are left.
  Future<CorpusResult<({int indexed, int left})>> indexGames(String path);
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
          final all = count['n'] as int;
          final games = all - gamesLeftOut(db);
          return (
            games: games,
            unindexed: all - IndexTable.shapes.gamesIn(db),
            unplaced: all - IndexTable.lines.gamesIn(db),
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
  Future<CorpusResult<CorpusPosition>> reaching(
    String path,
    Fen position, {
    Future<void>? cancel,
  }) async {
    final parts = positionReaders();
    final read = await Future.wait([
      for (var part = 0; part < parts; part++)
        _read(
          'look for a position in the master games',
          _unread,
          _reachingPart(path, position, part, parts),
          cancel: cancel,
        ),
    ]);
    final found = <CorpusPosition>[];
    for (final part in read) {
      switch (part) {
        case CorpusFailure(:final detail):
          return CorpusFailure(detail);
        case CorpusRead(:final value):
          found.add(value);
      }
    }
    return CorpusRead((
      games: PositionGames.joined([for (final part in found) part.games]),
      answer: joinedAnswers([for (final part in found) part.answer]),
    ));
  }

  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async {
    final known = _hitsFor(path);
    final condition = among == null ? null : _Among.of(among);
    final result = await _read(
      'browse master games',
      _unread,
      () => _search(path, filter, condition, known),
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
  Future<CorpusResult<CorpusCount>> count(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) {
    final known = _hitsFor(path);
    return _read(
      'count master games',
      _unread,
      () => _count(path, filter, among, known),
      cancel: cancel,
    );
  }

  @override
  Future<CorpusResult<({int indexed, int left})>> indexGames(String path) =>
      _read(
        'index master games',
        (error) =>
            failedBecause('Could not index the master games database.', error),
        () => index.indexGames(path),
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
/// isolate is killed, so a search nobody waits for stops, in a regular
/// expression that would never end too; what SQLite had open is closed as
/// the isolate goes. Killing is safe because SQLite never calls into Dart
/// here: a statement under way runs to its next row, and Dart stops there.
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

/// What the spawned isolate runs. The work comes as its message: whatever a
/// closure given to [Isolate.spawn] as the entry point holds is never freed,
/// and a search holds megabytes of games.
Future<void> _answer((SendPort, FutureOr<Object?> Function()) job) async {
  final (answer, work) = job;
  Isolate.exit(answer, (await work(),));
}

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
      _answer,
      (port.sendPort, work),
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

/// How many isolates look for a position at once: half the processor's
/// cores, as many as eight. The rest of the machine is the engine's and the
/// window's.
int positionReaders() => (Platform.numberOfProcessors ~/ 2).clamp(1, 8);

/// What the isolate for one [part] runs, made where nothing of the caller's
/// comes along with it.
CorpusPosition Function() _reachingPart(
  String path,
  Fen position,
  int part,
  int parts,
) => () {
  if (!File(path).existsSync()) {
    return (games: PositionGames.none, answer: ExplorerAnswer.empty);
  }
  final db = _open(path);
  try {
    final games = gamesReaching(db, position, part: part, of: parts);
    return (games: games, answer: games.answer());
  } finally {
    db.close();
  }
};

/// The games a search is held to, as a condition: a list of ids SQLite looks
/// up one by one while there are few, and past that a bit for each game,
/// asked as it walks the games in the order they are shown.
sealed class _Among {
  factory _Among.of(PositionGames games) =>
      games.length <= _mostListed ? _Ids(games.ids) : _Bits(games.bits);

  /// Written out by the isolate that searches: millions of games are too
  /// many to go through in the window's.
  GameCondition get condition;
}

final class _Ids implements _Among {
  const _Ids(this.ids);
  final List<int> ids;

  @override
  GameCondition get condition =>
      (sql: 'id IN (${ids.join(',')})', args: const []);
}

final class _Bits implements _Among {
  const _Bits(this.bits);
  final Uint8List bits;

  @override
  GameCondition get condition => hasBit(bits);
}

/// Reading a row costs as much as passing a hundred by.
const _mostListed = 20000;

/// [conditions], all of which a game must meet.
GameCondition _all(List<GameCondition> conditions) => (
  sql: conditions.map((condition) => condition.sql).join(' AND '),
  args: [for (final condition in conditions) ...condition.args],
);

(CorpusPage, ShapeHits?) _search(
  String path,
  CorpusFilter filter,
  _Among? among,
  ShapeHits? known,
) {
  if (!File(path).existsSync()) {
    return ((games: <CorpusGame>[], more: false), null);
  }
  final db = _open(path);
  try {
    final query = GameQuery(db, filter.rules, known: known);
    final from = _all([
      ?among?.condition,
      (sql: notLeftOut(db), args: const []),
    ]);
    final few = among is _Ids;
    final rows = switch (query.condition) {
      final condition? => _pageOf(db, filter, _all([from, condition]), few),
      // To put the strongest first every game has to be asked anyway.
      null when filter.strongestFirst || few => switch (_kept(query, from)) {
        final kept => _pageOf(db, filter, kept.condition, kept is _Ids),
      },
      null => _pageWalked(db, filter, query, from),
    };
    final moves = MasterMovetext(db);
    return (
      (
        games: [
          for (final row in rows.take(corpusPageGames)) _game(row, moves),
        ],
        more: rows.length > corpusPageGames,
      ),
      query.hits,
    );
  } finally {
    db.close();
  }
}

/// The games of [from] that pass [query].
_Among _kept(GameQuery query, GameCondition from) {
  final ids = <int>[];
  query.walk(from, (id) {
    ids.add(id);
    return true;
  });
  if (ids.length <= _mostListed) return _Ids(ids);
  final bits = Uint8List((ids.reduce(max) >> 3) + 1);
  for (final id in ids) {
    bits[id >> 3] |= 1 << (id & 7);
  }
  return _Bits(bits);
}

const _page = corpusPageGames + 1;
const _shown =
    'SELECT id, white, black, event, date, eco, result, white_elo, '
    'black_elo, movetext FROM games';

/// The complement of [_dated] spelled so the date index finds it.
const _undated = "(date < '1' OR date >= '3')";

/// The page [filter] asks for of the games [kept] keeps, and one more when
/// there are more. [few] games are read and sorted whole.
List<Row> _pageOf(
  Database db,
  CorpusFilter filter,
  GameCondition kept,
  bool few,
) {
  final (sql: where, :args) = kept;
  List<Row> select(String also, String order, int limit, int offset) =>
      db.select(
        '$_shown WHERE $where AND $also ORDER BY $order LIMIT ? OFFSET ?',
        [...args, limit, offset],
      );
  final offset = filter.offset.clamp(0, 100000000);
  if (filter.strongestFirst) {
    return select(
      '1',
      'min(coalesce(white_elo, 0), coalesce(black_elo, 0)) DESC, '
          '($_dated) DESC, date DESC, id DESC',
      _page,
      offset,
    );
  }
  if (few) {
    return select(
      '1',
      '($_dated) DESC, CASE WHEN $_dated THEN date END DESC, id DESC',
      _page,
      offset,
    );
  }
  // Dates like `????.??.??` sort after the digits, so the dated games are
  // paged first along the date index and the undated ones after.
  final rows = select(_dated, 'date DESC, id DESC', _page, offset);
  if (rows.length == _page) return rows;
  final dated = rows.isNotEmpty
      ? offset + rows.length
      : db
                .select(
                  'SELECT count(*) AS n FROM games WHERE $where AND $_dated',
                  args,
                )
                .first['n']
            as int;
  return [
    ...rows,
    ...select(_undated, 'id DESC', _page - rows.length, max(0, offset - dated)),
  ];
}

/// The same page when Dart has to be asked about each game: the games are
/// walked in the order they are shown, only as far as the page reaches.
List<Row> _pageWalked(
  Database db,
  CorpusFilter filter,
  GameQuery query,
  GameCondition from,
) {
  final page = <int>[];
  var before = filter.offset;
  bool visit(int id) {
    if (before > 0) {
      before--;
    } else {
      page.add(id);
    }
    return page.length < _page;
  }

  for (final (dates, order) in const [
    (_dated, 'date DESC, id DESC'),
    (_undated, 'id DESC'),
  ]) {
    if (page.length == _page) break;
    query.walk(_all([from, (sql: dates, args: const [])]), visit, order: order);
  }
  final rows = {
    for (final row in db.select('$_shown WHERE id IN (${page.join(',')})'))
      row['id'] as int: row,
  };
  return [for (final id in page) rows[id]!];
}

CorpusCount _count(
  String path,
  CorpusFilter filter,
  PositionGames? among,
  ShapeHits? known,
) {
  if (!File(path).existsSync()) return (games: 0, answer: null);
  final db = _open(path);
  try {
    final query = GameQuery(db, filter.rules, known: known);
    final from = among == null
        ? (sql: notLeftOut(db), args: const <Object?>[])
        : _Among.of(among).condition;
    if (query.condition case final condition? when among == null) {
      final (:sql, :args) = _all([from, condition]);
      final rows = db.select(
        'SELECT count(*) AS n FROM games WHERE $sql',
        args,
      );
      return (games: rows.first['n'] as int, answer: null);
    }
    final kept = Uint8List(
      among == null || among.length == 0 ? 0 : (among.ids.last >> 3) + 1,
    );
    var games = 0;
    query.walk(from, (id) {
      if (among != null) kept[id >> 3] |= 1 << (id & 7);
      games++;
      return true;
    });
    return (games: games, answer: among?.answer(kept));
  } finally {
    db.close();
  }
}

CorpusGame _game(Row row, MasterMovetext movetext) {
  String moves;
  try {
    moves = movetext.of(row);
  } on FormatException catch (error) {
    log.w('read the moves of master game ${row['id']}', error);
    moves = '';
  }
  return (
    id: row['id'] as int,
    white: row['white'] as String? ?? '',
    black: row['black'] as String? ?? '',
    event: row['event'] as String? ?? '',
    date: row['date'] as String? ?? '',
    eco: row['eco'] as String? ?? '',
    result: row['result'] as String? ?? '*',
    whiteElo: row['white_elo'] as int? ?? 0,
    blackElo: row['black_elo'] as int? ?? 0,
    moves: moves,
  );
}
