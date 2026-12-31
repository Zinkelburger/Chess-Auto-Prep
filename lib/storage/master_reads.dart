import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:sqlite3/sqlite3.dart';

/// The queries of the master games database, for code that runs both where
/// it is left to finish and where it may be stopped ([readStoppable]).
final class MasterReads {
  /// Queries of [_db], which stays its owner's to close, by code nobody
  /// stops: each statement is closed once it is read.
  MasterReads(this._db) : _open = null, _stop = null;

  MasterReads._stoppable(this._db, this._stop) : _open = [];

  final Database _db;

  /// The statements left open because a kill may come; null where none may.
  final List<PreparedStatement>? _open;

  /// Not zero once nobody waits for the answer.
  final Pointer<Int32>? _stop;

  /// Ends the read here when it has been overtaken. A loop over many rows
  /// asks this at each.
  void goOn() {
    if (_stop != null && _stop.value != 0) throw const _Stopped();
  }

  ResultSet select(String sql, [List<Object?> args = const []]) =>
      using(sql, (statement) => statement.select(args));

  /// What [read] makes of the statement [sql], which it must not close.
  T using<T>(String sql, T Function(PreparedStatement statement) read) {
    goOn();
    final statement = _db.prepare(sql);
    _open?.add(statement);
    try {
      return read(statement);
    } finally {
      _open == null ? statement.close() : statement.reset();
    }
  }

  /// Closes everything, once no kill can come any more.
  void _close() {
    for (final statement in _open!) {
      statement.close();
    }
    _db.close();
  }
}

/// Opens the master games database at [path] to be read.
Database openMasterReads(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  db.execute('PRAGMA busy_timeout = 2000');
  return db;
}

final class _Stopped implements Exception {
  const _Stopped();
}

/// How long an overtaken read has to stop by itself before it is killed.
const _patience = Duration(milliseconds: 500);

/// What [work] reads from the database at [path] on an isolate of its own,
/// or null when [cancel] came first. The read is then told to stop, which it
/// does at its next row; one still going after [_patience], in a regular
/// expression that would never end, is killed.
///
/// A kill at the wrong moment ends the whole process: while `package:sqlite3`
/// is opening or closing something, and while SQLite is calling into the
/// isolate. So SQLite is given no functions, a read told to stop opens nothing more, and one that
/// is done, or has stopped, asks before it closes anything and is not killed
/// from then on.
Future<(T,)?> readStoppable<T>(
  String path,
  T Function(MasterReads db) work,
  Future<void>? cancel,
) {
  final done = Completer<(T,)?>();
  final port = RawReceivePort();
  final stop = calloc<Int32>();
  Isolate? isolate;
  Timer? patience;
  var over = false;
  var closing = false;
  var killed = false;

  void end(void Function() answer) {
    if (over) return;
    over = true;
    patience?.cancel();
    port.close();
    calloc.free(stop);
    answer();
  }

  void killIfStuck() {
    if (over || closing || isolate == null || stop.value == 0) return;
    patience ??= Timer(_patience, () {
      if (over || closing) return;
      killed = true;
      isolate!.kill(priority: Isolate.immediate);
    });
  }

  port.handler = (Object? message) {
    switch (message) {
      case final SendPort mayClose:
        if (killed) return;
        closing = true;
        mayClose.send(null);
      case (final T value,):
        end(() => done.complete((value,)));
      case [final Object error, final Object? stack]:
        end(() => done.completeError(error, StackTrace.fromString('$stack')));
      default:
        // The isolate went without an answer: it was stopped or killed.
        end(() => done.complete(null));
    }
  };
  unawaited(
    Isolate.spawn(
      _answer,
      (port.sendPort, path, work, stop.address),
      onError: port.sendPort,
      onExit: port.sendPort,
      debugName: 'master games',
    ).then(
      (spawned) {
        isolate = spawned;
        killIfStuck();
      },
      onError: (Object error, StackTrace stack) =>
          end(() => done.completeError(error, stack)),
    ),
  );
  unawaited(
    cancel?.then((_) {
      if (over) return;
      stop.value = 1;
      killIfStuck();
    }),
  );
  return done.future;
}

/// What the spawned isolate runs. The work comes as its message: whatever a
/// closure given to [Isolate.spawn] as the entry point holds is never freed,
/// and a search holds megabytes of games.
Future<void> _answer(
  (SendPort, String, Object? Function(MasterReads db), int) job,
) async {
  final (answer, path, work, address) = job;
  final stop = Pointer<Int32>.fromAddress(address);
  if (stop.value != 0) Isolate.exit(answer);
  final MasterReads db;
  try {
    db = MasterReads._stoppable(openMasterReads(path), stop);
  } on Object catch (error, stack) {
    Isolate.exit(answer, [error, '$stack']);
  }
  Object? message;
  try {
    message = (work(db),);
  } on _Stopped {
    message = null;
  } on Object catch (error, stack) {
    message = [error, '$stack'];
  }
  final mayClose = ReceivePort();
  answer.send(mayClose.sendPort);
  await mayClose.first;
  db._close();
  Isolate.exit(answer, message);
}
