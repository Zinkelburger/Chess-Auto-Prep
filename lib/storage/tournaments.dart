import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:document_file_io/document_file_io.dart';
import 'package:path/path.dart' as p;

import '../chess/tournament/config.dart';
import '../chess/tournament/positions.dart';
import '../chess/tournament/result.dart';
import '../diagnostics/log.dart';
import 'atomic_write.dart';
import 'document_ref.dart';
import 'edit_scope.dart';
import 'file_lock.dart';
import 'operation_participants.dart';
import 'pgn_document_store.dart';
import 'recovery_files.dart';
import 'recovery_quarantine.dart';
import 'tournament_inbox.dart';

sealed class TournamentResult<T> {
  const TournamentResult();
}

final class TournamentSaved<T> extends TournamentResult<T> {
  const TournamentSaved(this.value, {this.warnings = const []});
  final T value;
  final List<String> warnings;
}

final class TournamentFailed<T> extends TournamentResult<T> {
  const TournamentFailed(this.message);
  final String message;
}

/// Which tournaments are being played right now, by any copy of the app or
/// by the runner under `tools/`.
abstract interface class TournamentPresence {
  /// This process plays [id] no more.
  void left(String id);
}

abstract interface class TournamentPreviews {
  Future<TournamentResult<List<String?>>> positions(String id);
}

abstract interface class TournamentStore {
  Future<TournamentResult<List<Tournament>>> list();
  Future<TournamentResult<Tournament>> create(Tournament initial);
  Future<TournamentResult<Tournament>> save(
    Tournament before,
    Tournament after,
    String pgn, {
    required String? expectedPgn,
  });
  Future<TournamentResult<void>> remove(Tournament tournament);
  Future<TournamentResult<List<TournamentEngine>>> engines();
  Future<TournamentResult<void>> saveEngines(
    List<TournamentEngine> before,
    List<TournamentEngine> after,
  );
  DocumentRef games(String id);
}

/// PGN and metadata are one recoverable command. The private pending record
/// keeps both metadata states, the new PGN and the hash of the PGN it
/// replaces until the document store and JSON commit.
/// Replays accept an already-applied participant and refuse unrelated edits.
final class FileTournaments
    implements
        TournamentStore,
        TournamentNotifications,
        TournamentPreviews,
        TournamentPresence {
  FileTournaments({
    required Directory root,
    required this.support,
    required this.documents,
    this.afterPgn,
  }) : _configuredRoot = root,
       root = canonicalRecoveryRoot(root);
  final Directory _configuredRoot;
  final Directory root;
  final Directory support;
  final PgnDocumentStore documents;
  final Future<void> Function()? afterPgn;

  @override
  Future<TournamentResult<List<String?>>> positions(String id) async {
    try {
      final text = await _pgn(id);
      return TournamentSaved(
        text == null ? <String?>[] : await _positionsOffThread(text),
      );
    } on Object catch (error) {
      log.w('read tournament positions', _reason(error));
      return const TournamentFailed('Could not read the final positions.');
    }
  }

  @override
  void left(String id) => _playing.remove(id)?.release();

  /// The marks of the tournaments this process plays, from [create] until
  /// [left] or the end of the process.
  final _playing = <String, LiveMark>{};
  String _mark(String id) => p.join(_folder(id), '.playing.sqlite3');

  void _enter(String id) {
    if (_playing.containsKey(id)) return;
    if (LiveMark.take(_mark(id)) case final mark?) _playing[id] = mark;
  }

  bool _isLive(String id) =>
      _playing.containsKey(id) || LiveMark.held(_mark(id));

  @override
  Stream<void> changes() => TournamentInbox(root).changes();
  @override
  Future<String?> takeRequest() {
    _checkRoot();
    return TournamentInbox(root).takeRequest();
  }

  void _checkRoot() {
    if (canonicalRecoveryRoot(_configuredRoot).path != root.path) {
      throw const FileSystemException('Tournament directory changed.');
    }
  }

  String _folder(String id) {
    _checkRoot();
    return _named(id);
  }

  /// Where the tournament [id] lives under [root], without looking at the
  /// disk.
  String _named(String id) {
    if (id.isEmpty ||
        id.startsWith('.') ||
        p.basename(id) != id ||
        id.contains('\\') ||
        id.contains('\u0000')) {
      throw const FormatException('Invalid tournament identity.');
    }
    return p.join(root.path, id);
  }

  /// The games file of [id], named without touching the disk: a screen
  /// asks for it while it builds, where a failing disk must not throw. The
  /// document store checks the file itself when it is opened. It is spelled
  /// under the configured folder, as every other document is, so a
  /// Documents folder reached through a symlink still holds it.
  @override
  DocumentRef games(String id) => DocumentRef(
    p.join(_configuredRoot.path, p.basename(_named(id)), 'games.pgn'),
  );
  String _metadata(String id) => p.join(_folder(id), 'tournament.json');
  String _pending(String id) => p.join(_folder(id), '.v2-pending.json');

  @override
  Future<TournamentResult<List<Tournament>>> list() async {
    final warnings = <String>[];
    final result = await _guard('list tournaments', () async {
      _checkRoot();
      if (!await recoveryDirectory(root)) return <Tournament>[];
      return withDirectoryLock(root, () => _readTournaments(warnings));
    });
    return switch (result) {
      TournamentSaved(:final value) => TournamentSaved(
        value,
        warnings: List.unmodifiable(warnings),
      ),
      TournamentFailed(:final message) => TournamentFailed(message),
    };
  }

  /// Every readable tournament under [root], newest first; the caller holds
  /// the directory lock.
  Future<List<Tournament>> _readTournaments(List<String> warnings) async {
    final found = <Tournament>[];
    await for (final entry in root.list(followLinks: false)) {
      if (entry is! Directory || p.basename(entry.path).startsWith('.')) {
        continue;
      }
      final id = p.basename(entry.path);
      final tournament = await _readTournament(id, warnings);
      if (tournament != null) found.add(tournament);
    }
    found.sort(
      (a, b) => '${b.json['createdAt']}'.compareTo('${a.json['createdAt']}'),
    );
    return found;
  }

  Future<Tournament?> _readTournament(String id, List<String> warnings) async {
    try {
      await _recover(id);
      final text = await _readRecord(_metadata(id));
      if (text == null) return null;
      final tournament = Tournament(tournamentObject(jsonDecode(text)));
      if (tournament.id != id) {
        throw const FormatException('Mismatched tournament identity.');
      }
      _validateHistoryFields(tournament);
      return tournament.isOver
          ? tournament
          : Tournament(tournament.json, live: _isLive(id));
    } on Object catch (error) {
      log.w('read tournament $id', _reason(error));
      warnings.add('Cannot read tournament $id: ${_reason(error)}');
      return null;
    }
  }

  @override
  Future<TournamentResult<Tournament>> create(Tournament initial) => _guard(
    'create tournament',
    () async {
      if (initial.config.problem case final problem?) throw StateError(problem);
      await recoveryDirectory(root, create: true);
      return withDirectoryLock(root, () async {
        final folder = Directory(_folder(initial.id));
        await recoveryDirectory(folder, create: true);
        final current = await _readRecord(_metadata(initial.id));
        if (current != null && !_same(current, initial)) {
          throw StateError('That tournament already exists.');
        }
        if (current == null) {
          await _publish(_metadata(initial.id), _encoded(initial));
        }
        _enter(initial.id);
        return initial;
      });
    },
  );

  @override
  Future<TournamentResult<Tournament>> save(
    Tournament before,
    Tournament after,
    String pgn, {
    required String? expectedPgn,
  }) => _guard('save tournament ${before.id}', () async {
    if (before.id != after.id) throw StateError('Tournament identity changed.');
    return withDirectoryLock(root, () async {
      if (!await recoveryDirectory(Directory(_folder(before.id)))) {
        throw StateError('The tournament was removed.');
      }
      await _recover(before.id);
      final current = await _readRecord(_metadata(before.id));
      final target = _encoded(after);
      final prior = await documents.open(games(before.id));
      final written = _text(prior);
      if (current == target && written == pgn) return after;
      if (!_same(current, before)) {
        throw StateError('The tournament changed in another window.');
      }
      if (written != expectedPgn) {
        throw StateError('The saved games changed in another window.');
      }
      // Version 2 names the PGN it replaces by hash: a checkpoint journals
      // the new games once rather than the whole file twice.
      final record = <String, Object?>{
        'version': 2,
        'before': current,
        'after': target,
        'pgnBeforeSha256': written == null ? null : _sha256(written),
        'pgnAfter': pgn,
      };
      await _publish(_pending(before.id), jsonEncode(record));
      await _finish(before.id, record, prior);
      return after;
    });
  });

  Future<String?> _pgn(String id) async =>
      _text(await documents.open(games(id)));

  Future<void> _recover(String id) async {
    final record = File(_pending(id));
    final text = await _readRecord(record.path);
    if (text == null) return;
    final Map<String, Object?> data;
    try {
      data = tournamentObject(jsonDecode(text));
      final before = data['version'] == 2 ? data['pgnBeforeSha256'] : 0;
      if ((before != null && before is! String) ||
          data['after'] is! String ||
          data['pgnAfter'] is! String) {
        throw const FormatException('Invalid tournament recovery record.');
      }
    } on FormatException catch (error) {
      await _setAside(record, _reason(error));
    }
    await _finish(id, data);
  }

  /// Carries [record] through the games, then the metadata. [prior] is the
  /// PGN as the caller just read and checked under the same lock; recovery
  /// reads it here. A save that cannot finish for now keeps its record for
  /// the next access; one another writer overtook is set aside.
  Future<void> _finish(
    String id,
    Map<String, Object?> record, [
    DocumentRead? prior,
  ]) async {
    final settlement = await finishParticipants((
      pivots: [
        _Games(documents, games(id), record, prior),
        _Metadata(_metadata(id), record, afterPgn),
      ],
      references: const [],
    ), describe: _reason);
    switch (settlement) {
      case Finished():
        await File(_pending(id)).delete();
        await flushRecoveryDirectory(_folder(id));
      case SetAside(:final detail):
        await _setAside(File(_pending(id)), detail);
      case Deferred(:final detail) || Refused(reason: Refusal(:final detail)):
        throw _Unfinished(detail);
    }
  }

  Future<Never> _setAside(File record, String detail) async {
    await quarantine(support, record, detail);
    throw StateError(
      'Tournament recovery found a conflict; its record was set aside for inspection.',
    );
  }

  @override
  Future<TournamentResult<void>> remove(Tournament tournament) =>
      _guard('remove tournament', () async {
        await withDirectoryLock(root, () async {
          await _recover(tournament.id);
          if (!_same(await _readRecord(_metadata(tournament.id)), tournament)) {
            throw StateError(
              'The tournament changed. Refresh before deleting it.',
            );
          }
          final trash = Directory(p.join(root.path, '.trash'));
          await recoveryDirectory(trash, create: true);
          await movePathNoReplace(
            _folder(tournament.id),
            p.join(
              trash.path,
              '${tournament.id}-${DateTime.now().microsecondsSinceEpoch}',
            ),
          );
          await flushRecoveryDirectory(trash.path);
          await flushRecoveryDirectory(root.path);
        });
      });

  @override
  Future<TournamentResult<List<TournamentEngine>>> engines() async {
    String? warning;
    final result = await _guard('read tournament engines', () async {
      _checkRoot();
      if (!await recoveryDirectory(root)) return <TournamentEngine>[];
      return withDirectoryLock(root, () async {
        final read = await _registry(_enginesPath);
        warning = read.setAside
            ? 'The engine registry could not be read and was set aside.'
            : switch (read.unread.length) {
                0 => null,
                1 =>
                  'An engine in engines.json could not be read. It is kept '
                      'in the file as it is.',
                final n =>
                  '$n engines in engines.json could not be read. They are '
                      'kept in the file as they are.',
              };
        return read.engines ?? <TournamentEngine>[];
      });
    });
    return switch (result) {
      TournamentSaved(:final value) => TournamentSaved(
        value,
        warnings: [?warning],
      ),
      TournamentFailed() => result,
    };
  }

  String get _enginesPath => p.join(root.path, 'engines.json');

  /// The engines `engines.json` lists, or null when there is none. A file
  /// that cannot be read is moved into quarantine, logged, and read as none,
  /// so one broken file never stops the registry; a file that cannot be moved
  /// aside fails the call instead, so nothing is ever written over it. A row
  /// that is no engine is only left out, and a save writes it back. The
  /// caller holds the directory lock.
  Future<_Registry> _registry(String path) async {
    try {
      final text = await _readRecord(path);
      if (text == null) return _noRegistry;
      final data = jsonDecode(text);
      if (data is! List) {
        throw const FormatException('Invalid engine registry.');
      }
      final unread = [
        for (final row in data)
          if (!_isEngine(row)) row,
      ];
      if (unread.isNotEmpty) {
        log.w('read $path', '${unread.length} rows that are no engine');
      }
      return (
        engines: [
          for (final row in data)
            if (_isEngine(row)) TournamentEngine(tournamentObject(row)),
        ],
        unread: unread,
        setAside: false,
      );
    } on Exception catch (error) {
      if (error is! FormatException && error is! RecoveryRequired) rethrow;
      final reason = 'Unreadable engine registry: $error';
      if (!await quarantine(support, File(path), reason)) rethrow;
      return (engines: null, unread: const <Object?>[], setAside: true);
    }
  }

  /// Whether a registry row can be run and named: an id, and text where the
  /// program and its name go.
  static bool _isEngine(Object? row) =>
      row is Map &&
      row['id'] is String? &&
      row['name'] is String? &&
      row['executablePath'] is String? &&
      (row['id'] ?? row['executablePath']) != null;

  @override
  Future<TournamentResult<void>> saveEngines(
    List<TournamentEngine> before,
    List<TournamentEngine> after,
  ) => _guard('save tournament engines', () async {
    _checkRoot();
    await recoveryDirectory(root, create: true);
    await withDirectoryLock(root, () async {
      final path = _enginesPath;
      final (:engines, :unread, setAside: _) = await _registry(path);
      final current = engines == null
          ? null
          : jsonEncode([for (final e in engines) e.json]);
      final expected = jsonEncode([for (final e in before) e.json]);
      final target = jsonEncode([for (final e in after) e.json]);
      if (current == target) return;
      final rows = jsonEncode([for (final e in after) e.json, ...unread]);
      if ((current == null && before.isNotEmpty) ||
          (current != null && current != expected)) {
        throw StateError('The engine registry changed. Refresh before saving.');
      }
      await _publish(path, rows);
    });
  });
}

typedef _Registry = ({
  List<TournamentEngine>? engines,
  List<Object?> unread,
  bool setAside,
});
const _Registry _noRegistry = (engines: null, unread: [], setAside: false);

/// History reads these fields lazily, including the seats used for standings.
/// Check them while a decoding failure can still be attributed to one file.
void _validateHistoryFields(Tournament tournament) {
  void check<T>(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value != null && (value is! T || (value is num && !value.isFinite))) {
      throw FormatException('Invalid tournament field: $key.');
    }
  }

  check<String>(tournament.json, 'status');
  check<String>(tournament.config.json, 'name');
  check<num>(tournament.config.json, 'gamesPerPairing');
  for (final engine in tournament.config.engines) {
    check<String>(engine.json, 'name');
  }
  for (final game in tournament.games) {
    check<num>(game.json, 'whiteIndex');
    check<num>(game.json, 'blackIndex');
  }
}

/// [tournamentPositions] on another isolate. Top level, so the closure sent
/// carries only [text]: one made inside a [FileTournaments] method shares
/// its context with the closures there that hold `this`, and so would try
/// to send the store and everything it holds.
Future<List<String?>> _positionsOffThread(String text) =>
    Isolate.run(() => tournamentPositions(text));

String? _text(DocumentRead read) => switch (read) {
  Opened(:final text) => text,
  Absent() => null,
  _ => throw StateError('The tournament PGN could not be read.'),
};
String _sha256(String text) => sha256.convert(utf8.encode(text)).toString();

/// Whether [text] is [tournament] as written. The time label is the time
/// control in other words, so a file written before it was kept is the same
/// tournament.
bool _same(String? text, Tournament tournament) {
  if (text == null) return false;
  Map<String, Object?> content(Map<String, Object?> json) =>
      Map.of(json)..remove(_timeLabel);
  final read = jsonDecode(text);
  return read is Map<String, Object?> &&
      jsonEncode(content(read)) == jsonEncode(content(tournament.json));
}

/// The tournament as `tournament.json` holds it, with its time control in
/// words (`Blitz · 60 s + 0.6 s`) for the tools that list tournaments
/// without the app's code: the app is the one source of that label.
String _encoded(Tournament tournament) =>
    jsonEncode({...tournament.json, _timeLabel: tournament.config.timeLabel});
const _timeLabel = 'timeLabel';
String _reason(Object error) => error is FormatException
    ? 'Unreadable or conflicting tournament data.'
    : '$error';

/// What the JSON file at [path] holds, or null when there is none. A
/// create killed half way leaves the new name linked to its staged copy as
/// well, which a recovery read refuses; the staged name is never the file,
/// so it goes first. The caller holds the directory lock.
Future<String?> _readRecord(String path) async {
  await discardLeftoverStage(path);
  return recoveryText(path);
}

Future<void> _publish(String path, String text) async {
  if (await _readRecord(path) == null) {
    await createFileExclusively(path, utf8.encode(text));
  } else {
    await replaceFile(path, utf8.encode(text));
  }
}

/// A tournament's games, through the document store: before is the PGN the
/// record names by its hash, after the new one. Games once published stay as they are, even when the save is set
/// aside.
final class _Games implements Pivot {
  _Games(this.documents, this.ref, this.record, this._read);
  final PgnDocumentStore documents;
  final DocumentRef ref;
  final Map<String, Object?> record;

  /// The games as last read; a save passes the read it checked.
  DocumentRead? _read;

  String get _after => record['pgnAfter'] as String;

  @override
  Set<String> get paths => {ref.path};

  @override
  Future<Holds> look() async {
    final read = _read ??= await documents.open(ref);
    if (read is Unreadable) {
      return const CannotTell('The tournament PGN could not be read.');
    }
    final text = _text(read);
    if (text == _after) return const HoldsAfter();
    final before =
        (text == null ? null : _sha256(text)) == record['pgnBeforeSha256'];
    return before
        ? const HoldsBefore()
        : const HoldsOther('Tournament recovery found an external edit.');
  }

  @override
  Future<void> apply() async {
    final Object saved = switch (_read) {
      Opened(:final revision) => await documents.save(
        ref,
        _after,
        expected: revision,
        scope: const WholeDocument(),
      ),
      _ => await documents.create(ref, _after),
    };
    switch (saved) {
      case Saved() || Created():
        return;
      case Conflict() || Collision():
        throw const PivotTaken(
          'The tournament PGN changed while it was saved.',
        );
      default:
        throw StateError('The tournament PGN was not saved. Retry to finish.');
    }
  }

  /// The store's save is durable once it answers.
  @override
  Future<void> settle() async {}

  @override
  Future<void> putBack() async {}
}

/// `tournament.json`, exactly as the record has it before and after.
/// [afterPgn] runs before it is written, where a crash between the two
/// files lands.
final class _Metadata implements Pivot {
  _Metadata(this.path, this.record, this.afterPgn);
  final String path;
  final Map<String, Object?> record;
  final Future<void> Function()? afterPgn;

  @override
  Set<String> get paths => {path};

  @override
  Future<Holds> look() async {
    final String? text;
    try {
      text = await recoveryText(path);
    } on RecoveryRequired catch (error) {
      return CannotTell(error.detail);
    } on FileSystemException catch (error) {
      return CannotTell('$error');
    }
    if (text == record['after']) return const HoldsAfter();
    return text == record['before']
        ? const HoldsBefore()
        : const HoldsOther('Tournament recovery found an external edit.');
  }

  @override
  Future<void> apply() async {
    await afterPgn?.call();
    try {
      final text = await recoveryText(path);
      if (text == record['after']) return;
      if (text != record['before']) {
        throw const PivotTaken('Tournament metadata changed during save.');
      }
      await _publish(path, record['after'] as String);
    } on RecoveryRequired catch (error) {
      // Unreadable or linked for now, as look treats it: retry next access.
      throw _Unfinished(error.detail);
    }
  }

  /// The folder is flushed with the record's removal.
  @override
  Future<void> settle() async {}

  @override
  Future<void> putBack() async {
    final before = record['before'];
    if (before is! String || await recoveryText(path) != record['after']) {
      return;
    }
    await _publish(path, before);
  }
}

/// A save that stopped for a passing reason; its record finishes on the
/// next access to the tournament.
final class _Unfinished implements Exception {
  const _Unfinished(this.detail);
  final String detail;

  @override
  String toString() => detail;
}

Future<TournamentResult<T>> _guard<T>(
  String action,
  Future<T> Function() work,
) async {
  try {
    return TournamentSaved(await work());
  } on Object catch (error) {
    log.w(action, _reason(error));
    return TournamentFailed(_reason(error));
  }
}
