import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../chess/pgn/chapter.dart' show readOffThreadFrom;
import '../chess/pgn/game_text.dart';
import '../chess/pgn/games_written.dart';
import '../chess/tactics/game_headers.dart';
import '../chess/tactics/game_ids.dart';
import '../chess/tactics/time_class.dart';
import '../diagnostics/log.dart';
import 'atomic_write.dart';
import 'disk_usage.dart' show deleteDerivedFile;
import 'document_ref.dart';
import 'edit_scope.dart';
import 'file_lock.dart';
import 'my_games_notes.dart';
import 'pgn_document_store.dart';
import 'recovery_files.dart';

/// The files the review of the user's games reads and writes.

/// How many of an account's newest saved games the book check reads, and
/// how many a download asks for while fewer than that are saved.
const bookCheckWindow = 200;

/// A saved game and where it is in its file, counting from zero.
typedef CachedGame = ({int index, String text});

/// A corpus read and the exact file version it came from. An absent
/// file is a successful empty input whose absence must still be validated.
sealed class CachedGamesRead {
  const CachedGamesRead();
}

final class CachedGamesSnapshot extends CachedGamesRead {
  CachedGamesSnapshot({
    required this.ref,
    required this.revision,
    required List<CachedGame> games,
    this.left = 0,
  }) : games = List.unmodifiable(games);
  final DocumentRef ref;
  final Revision? revision;
  final List<CachedGame> games;

  /// How many more games were as asked for, past the newest [games].
  final int left;
}

final class CachedGamesUnavailable extends CachedGamesRead {
  const CachedGamesUnavailable(this.detail);
  final String detail;
}

/// The corpus and its fetched note have both been acknowledged.
sealed class GamesKeep {
  const GamesKeep();
}

final class GamesKept extends GamesKeep {
  const GamesKept({this.added = const []});

  /// The games the file did not have before.
  final List<String> added;
}

final class GamesNotKept extends GamesKeep {
  const GamesNotKept(this.detail);
  final String detail;
}

sealed class GamesDiscard {
  const GamesDiscard();
}

final class GamesDiscarded extends GamesDiscard {
  const GamesDiscarded(this.recoveredTo);

  /// Where the file went, or null when there was none.
  final String? recoveredTo;
}

final class GamesNotDiscarded extends GamesDiscard {
  const GamesNotDiscarded(this.detail);
  final String detail;
}

/// The ids of the games one saved file holds and the version of the file
/// they were read from: what a caller keeps so the next [GamesCache.lookUp]
/// of a game the file did not hold answers without parsing it again.
typedef SavedIds = ({Revision revision, Set<String> ids});

sealed class GameLookup {
  const GameLookup();
}

final class SavedGameFound extends GameLookup {
  const SavedGameFound(this.text, this.ids, {required this.index});
  final String text;

  /// The game's place in the file.
  final int index;
  final SavedIds ids;
}

/// The file does not hold the game; [ids] is null when there is no file.
final class SavedGameMissing extends GameLookup {
  const SavedGameMissing(this.ids);
  final SavedIds? ids;
}

final class SavedGameUnreadable extends GameLookup {
  const SavedGameUnreadable(this.detail);
  final String detail;
}

/// The user's downloaded games, one PGN per site and username under
/// `Documents/games_library/` — `lichess_bob.pgn`, `chesscom_bob.pgn` —
/// with a `.fetched` file beside it saying when they came down. The old
/// app's cache, read by its PGN Viewer and Players; a download that
/// does not happen is answered from it however old it is.
final class GamesCache {
  GamesCache(this._store, {required this.folder, MyGamesNotesStore? notes})
    : notes = notes ?? MemoryMyGamesNotes();

  final PgnDocumentStore _store;

  /// Up to when each file has every game, beside the files.
  final MyGamesNotesStore notes;

  /// `Documents/games_library`.
  final String folder;

  /// The file of [username]'s games from [site]. The games out of the user's
  /// own PGN files are in one file whatever names they go by there.
  DocumentRef refFor(GameSite site, String username) {
    if (site == GameSite.pgn) {
      return DocumentRef(p.join(folder, 'pgn_games.pgn'));
    }
    final key = username.trim().toLowerCase().replaceAll(
      RegExp('[^a-z0-9_-]'),
      '_',
    );
    return DocumentRef(p.join(folder, '${site.name}_$key.pgn'));
  }

  /// Reads a frozen corpus input without conflating unavailable and absent:
  /// the newest [max] games, of the time controls [speeds] lets through
  /// when it is given, leaving out those whose id is in [except]. Those in
  /// [first] come before every other.
  Future<CachedGamesRead> snapshotNewest(
    GameSite site,
    String username, {
    required int max,
    Set<GameSpeed>? speeds,
    Set<String> except = const {},
    Set<String> first = const {},
  }) => _snapshot(
    site,
    username,
    max: max,
    speeds: speeds,
    except: except,
    first: first,
  );

  /// Every saved game, in file order, with the same exact native proof used
  /// by the bounded book check. Absence remains distinct from an unreadable file.
  Future<CachedGamesRead> snapshotAll(GameSite site, String username) =>
      _snapshot(site, username);

  Future<CachedGamesRead> _snapshot(
    GameSite site,
    String username, {
    int? max,
    Set<GameSpeed>? speeds,
    Set<String> except = const {},
    Set<String> first = const {},
  }) async {
    final ref = refFor(site, username);
    try {
      switch (await _store.open(ref)) {
        case Opened(:final text, :final revision):
          final (games, left) = max == null
              ? (
                  [
                    for (final (index, game) in (await _gamesOf(text)).indexed)
                      (index: index, text: game),
                  ],
                  0,
                )
              : await _newestOf(text, max, speeds, except, first);
          return CachedGamesSnapshot(
            ref: ref,
            revision: revision,
            games: games,
            left: left,
          );
        case Absent():
          return CachedGamesSnapshot(ref: ref, revision: null, games: const []);
        case Unreadable(:final detail):
          return CachedGamesUnavailable(detail);
      }
    } on Object catch (error) {
      return CachedGamesUnavailable('$error');
    }
  }

  /// The newest [max] games saved for [username], newest first, or null
  /// when there are none or the file cannot be read.
  Future<List<String>?> read(
    GameSite site,
    String username, {
    required int max,
  }) async {
    final games = await newest(site, username, max: max);
    return games == null ? null : [for (final game in games) game.text];
  }

  /// The same games with where each is in the file, counting from zero, so
  /// one can be opened there.
  Future<List<CachedGame>?> newest(
    GameSite site,
    String username, {
    required int max,
  }) async {
    final text = await _textOf(site, username);
    if (text == null) return null;
    final (games, _) = await _newestOf(text, max);
    return games.isEmpty ? null : games;
  }

  /// The saved game of [username] whose id ([gameIdIn]) is [id]. [known]
  /// is what an earlier lookup of this file answered: while the file is
  /// still that version, a game it did not hold is missing without the file
  /// being parsed again.
  Future<GameLookup> lookUp(
    GameSite site,
    String username,
    String id, {
    SavedIds? known,
  }) async {
    try {
      switch (await _store.open(refFor(site, username))) {
        case Absent():
          return const SavedGameMissing(null);
        case Unreadable(:final detail):
          return SavedGameUnreadable(detail);
        case Opened(:final text, :final revision):
          if (known != null &&
              known.revision == revision &&
              !known.ids.contains(id)) {
            return SavedGameMissing(known);
          }
          final (ids, found) = await _offThread(text, () => _findIn(text, id));
          final read = (revision: revision, ids: ids);
          return found == null
              ? SavedGameMissing(read)
              : SavedGameFound(found.text, read, index: found.index);
      }
    } on Object catch (error) {
      return SavedGameUnreadable('$error');
    }
  }

  /// Every game saved for [username], in the order the file has them, or
  /// null when there is no file or it cannot be read.
  Future<List<String>?> all(GameSite site, String username) async {
    final text = await _textOf(site, username);
    return text == null ? null : _gamesOf(text);
  }

  Future<String?> _textOf(GameSite site, String username) async {
    final read = await _store.open(refFor(site, username));
    if (read is Unreadable) {
      log.w('read the ${site.label} games', read.detail);
    }
    return read is Opened ? read.text : null;
  }

  /// Publishes deduplicated games before their freshness note. Failures keep
  /// the downloaded input with the caller for exact retry, including lost acks.
  /// Another download of the same account landing first is merged with, up
  /// to [_keepAttempts] times: the merge skips games the file has, so doing
  /// it again adds nothing twice. A download that is only part of what was
  /// asked for is kept without the note: it is not the time they came down.
  Future<GamesKeep> keep(
    GameSite site,
    String username,
    List<String> downloaded,
    DateTime when, {
    bool complete = true,
  }) async {
    final frozen = List<String>.unmodifiable(downloaded);
    final ref = refFor(site, username);
    try {
      var added = const <String>[];
      for (var attempt = 1; ; attempt++) {
        final read = await _store.open(ref);
        final _Attempt outcome = switch (read) {
          Absent() => await _newFile(ref, frozen),
          Opened(readOnly: null, :final text, :final revision) =>
            await _appended(ref, text, revision, frozen),
          Opened(:final readOnly?) => _failed(readOnly),
          Unreadable(:final detail) => _failed(detail),
        };
        if (outcome.raced && attempt < _keepAttempts) continue;
        if (outcome.failure case final failure?) return GamesNotKept(failure);
        added = outcome.added;
        break;
      }
      if (complete) await _stamp(ref, when);
      return GamesKept(added: added);
    } on Object catch (error) {
      log.w('keep the ${site.label} games', error);
      return GamesNotKept('$error');
    }
  }

  static const _keepAttempts = 3;

  /// Takes the games whose ids are [gone] out of the file and writes the
  /// ones in [changed], by id, as they read there; every other game stays as
  /// it is, and the version before is kept with its backups. Whether that
  /// landed.
  Future<bool> revise(
    GameSite site,
    String username, {
    Set<String> gone = const {},
    Map<String, String> changed = const {},
  }) async {
    if (gone.isEmpty && changed.isEmpty) return true;
    final ref = refFor(site, username);
    try {
      for (var attempt = 1; attempt <= _keepAttempts; attempt++) {
        final read = await _store.open(ref);
        if (read is Absent) return true;
        if (read is! Opened || read.readOnly != null) return false;
        final games = await _gamesOf(read.text);
        final ids = [for (final game in games) gameIdIn(game)];
        final kept = [
          for (final (index, id) in ids.indexed)
            if (!gone.contains(id)) index,
        ];
        final texts = [
          for (final index in kept) changed[ids[index]] ?? games[index],
        ];
        final rewritten = {
          for (final (at, index) in kept.indexed)
            if (texts[at] != games[index]) index,
        };
        if (kept.length == games.length && rewritten.isEmpty) return true;
        if (kept.isEmpty) {
          return await discard(site, username) is GamesDiscarded;
        }
        final saved = await _store.save(
          ref,
          '${texts.join('\n\n')}\n',
          expected: read.revision,
          scope: GamesRearranged(
            GamesArranged(
              order: kept,
              before: games.length,
              rewritten: rewritten,
            ),
          ),
        );
        if (saved is Saved) return true;
        if (saved is! Conflict) return false;
      }
    } on Object catch (error) {
      log.w('bring the ${site.label} games up to date', error);
    }
    return false;
  }

  Future<_Attempt> _appended(
    DocumentRef ref,
    String text,
    Revision revision,
    List<String> downloaded,
  ) async {
    final fresh = await freshGamesOf(text, downloaded);
    if (fresh.isEmpty) return _kept(fresh);
    var separator = '';
    if (text.isNotEmpty && !text.endsWith('\n\n')) {
      separator = text.endsWith('\n') ? '\n' : '\n\n';
    }
    final joined = fresh.join('\n\n');
    final saved = await _store.save(
      ref,
      '$text$separator$joined\n',
      expected: revision,
      scope: GamesEdited(GamesWritten(appended: fresh.length)),
    );
    return switch (saved) {
      Saved() => _kept(fresh),
      Conflict() => _failed('the file changed while it was read', raced: true),
      SaveDidNotLand(:final detail) => _failed(detail),
    };
  }

  Future<_Attempt> _newFile(DocumentRef ref, List<String> downloaded) async {
    final games = await freshGamesOf('', downloaded);
    return switch (await _store.create(ref, '${games.join('\n\n')}\n')) {
      Created() => _kept(games),
      Collision() => _failed(
        'the file appeared while it was read',
        raced: true,
      ),
      IoFailure(:final detail) => _failed(detail),
    };
  }

  /// When [username]'s games last came down, from the `.fetched` note, or
  /// null when there is none or it cannot be read: freshness is a hint.
  Future<DateTime?> fetchedAt(GameSite site, String username) async {
    final file = File('${refFor(site, username).path}.fetched');
    try {
      if (!await file.exists()) return null;
      final ms = int.tryParse((await file.readAsString()).trim());
      return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    } on Object catch (error) {
      log.w('read when the ${site.label} games came down', error);
      return null;
    }
  }

  /// Moves [username]'s downloaded games into the recovery folder, where a
  /// deleted chapter goes, and drops their `.fetched` note. The next
  /// download starts a new file. Nothing to delete is a success.
  Future<GamesDiscard> discard(GameSite site, String username) async {
    final ref = refFor(site, username);
    try {
      final String? recoveredTo;
      switch (await _store.open(ref)) {
        case Absent():
          recoveredTo = null;
        case Opened(:final revision):
          switch (await _store.delete(ref, expected: revision)) {
            case Deleted(recoveredTo: final path):
              recoveredTo = path;
            case Conflict():
              return const GamesNotDiscarded('the file changed while deleting');
            case IoFailure(:final detail):
              return GamesNotDiscarded(detail);
          }
        case Unreadable(:final detail):
          return GamesNotDiscarded(detail);
      }
      final note = '${ref.path}.fetched';
      if (await File(note).exists()) {
        final problem = await withDirectoryLock(
          Directory(p.dirname(ref.path)),
          () => deleteDerivedFile(note),
        );
        if (problem != null) return GamesNotDiscarded(problem);
      }
      // The next file starts with none of these games.
      final name = p.basename(ref.path);
      if ((await notes.read()).complete.containsKey(name)) {
        await notes.update(
          (now) => now.copyWith(complete: {...now.complete}..remove(name)),
        );
      }
      return GamesDiscarded(recoveredTo);
    } on Object catch (error) {
      log.w('delete the ${site.label} games', error);
      return GamesNotDiscarded('$error');
    }
  }

  /// The `.fetched` note beside a games file: milliseconds since the epoch.
  Future<void> _stamp(DocumentRef ref, DateTime when) =>
      withDirectoryLock(Directory(p.dirname(ref.path)), () async {
        final path = '${ref.path}.fetched';
        await discardLeftoverStage(path);
        await replaceFile(path, utf8.encode('${when.millisecondsSinceEpoch}'));
      });
}

/// One try at publishing downloaded games: [failure] is null when they
/// landed, [added] are the ones the file did not have, and [raced] says
/// another writer changed the file in between.
typedef _Attempt = ({bool raced, String? failure, List<String> added});

_Attempt _kept(List<String> added) =>
    (raced: false, failure: null, added: added);

_Attempt _failed(String detail, {bool raced = false}) =>
    (raced: raced, failure: detail, added: const []);

// What reads every game of a saved file. The file grows with every
// download, to megabytes the window would wait for; so from
// [readOffThreadFrom] characters on, the work goes to another isolate, with
// nothing but the text in hand.

Future<List<String>> _gamesOf(String text) =>
    _offThread(text, () => _gamesIn(text));

Future<(List<CachedGame>, int)> _newestOf(
  String text,
  int max, [
  Set<GameSpeed>? speeds,
  Set<String> except = const {},
  Set<String> first = const {},
]) => _offThread(text, () => _newestIn(text, max, speeds, except, first));

/// The games of [downloaded] that [text] does not have yet, each once, by
/// site id or else exact text; worked out off the UI isolate for big files.
Future<List<String>> freshGamesOf(String text, List<String> downloaded) {
  List<String> fresh() => _freshIn(text, downloaded);
  final size = downloaded.fold(text.length, (n, game) => n + game.length);
  return size < readOffThreadFrom ? Future.value(fresh()) : Isolate.run(fresh);
}

Future<T> _offThread<T>(String text, T Function() work) =>
    text.length < readOffThreadFrom ? Future.value(work()) : Isolate.run(work);

List<String> _gamesIn(String text) => [
  for (final game in splitChapterText(text).games) game.text,
];

/// The ids of the games of [text], and the game whose id is [id].
(Set<String>, CachedGame?) _findIn(String text, String id) {
  final ids = <String>{};
  CachedGame? found;
  for (final (index, game) in _gamesIn(text).indexed) {
    final gameId = gameIdIn(game);
    if (gameId.isEmpty) continue;
    ids.add(gameId);
    if (gameId == id) found ??= (index: index, text: game);
  }
  return (ids, found);
}

/// The newest [max] games of [text] that [speeds] lets through (all of
/// them when null) and [except] does not name, those of [first] and then the
/// others, each newest first, and how many more there were. Stable, so games that do not say when they were played
/// keep the order the file has them in.
(List<CachedGame>, int) _newestIn(
  String text,
  int max,
  Set<GameSpeed>? speeds,
  Set<String> except,
  Set<String> first,
) {
  final games = _gamesIn(text);
  final order =
      [
        for (final (i, g) in games.indexed)
          if ((speeds == null || keepsSpeed(speeds, g)) &&
              (except.isEmpty || !except.contains(gameIdIn(g))))
            (i, '${first.contains(gameIdIn(g)) ? 1 : 0} ${playedAt(g)}'),
      ]..sort((a, b) {
        final byTime = b.$2.compareTo(a.$2);
        return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
      });
  final newest = [
    for (final (i, _) in order.take(max)) (index: i, text: games[i]),
  ];
  return (newest, order.length - newest.length);
}

/// The games of [downloaded] that [text] does not have yet, each once.
List<String> _freshIn(String text, List<String> downloaded) {
  final have = {for (final game in _gamesIn(text)) _identityOf(game)};
  return [
    for (final game in downloaded)
      if (have.add(_identityOf(game))) game,
  ];
}

// Missing metadata must not collapse unrelated downloaded games into one.
(String, String) _identityOf(String game) {
  final id = gameIdIn(game);
  return id.isEmpty ? ('text', game.trim()) : ('id', id);
}
