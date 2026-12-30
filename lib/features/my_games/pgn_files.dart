import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../chess/pgn/chapter.dart' show readOffThreadFrom;
import '../../chess/tactics/game_ids.dart';
import '../../chess/tactics/own_games.dart';
import '../../chess/tactics/time_class.dart';
import '../../net/recent_games.dart';
import '../../storage/my_games_files.dart';
import '../../storage/my_games_notes.dart';
import '../../storage/pgn_file_import.dart';
import '../../storage/pgn_file_picker.dart';

/// What a PGN file the user picked holds: its players, those in the most
/// games first, or why it could not be read.
typedef PgnLook = ({Map<String, int> players, int games, String? problem});

/// The user's own PGN files, over-the-board games above all, as one more
/// place their games come from. Each is read again whenever games are got,
/// so one kept up to date after every tournament is added once.
final class PgnFiles implements RecentGames {
  PgnFiles({required this._picker, required this._files, required this._cache});

  final PgnFilePicker _picker;
  final PgnFileImport _files;
  final GamesCache _cache;
  MyGamesNotesStore get _notes => _cache.notes;

  @override
  GameSite get site => GameSite.pgn;

  Future<String?> pick() => _picker.pickPgn();

  /// The files added, by path.
  Future<List<String>> paths() async => [...(await _notes.read()).files.keys];

  Future<PgnLook> look(String path) async => switch (await _files.read(path)) {
    PickedText(:final text) => await _offThread(text.length, () {
      final (:players, :games) = playersIn(text);
      return (players: players, games: games, problem: null);
    }),
    PickedUnread(:final detail) => (
      players: const <String, int>{},
      games: 0,
      problem: detail,
    ),
  };

  /// Every player of the files that can be read now.
  Future<Set<String>> players() async => {
    for (final path in await paths()) ...(await look(path)).players.keys,
  };

  /// Adds the file at [path]; whether that was kept.
  Future<bool> add(String path) async =>
      await _notes.update(
        (notes) => notes.copyWith(
          files: {...notes.files, path: notes.files[path] ?? const {}},
        ),
      ) !=
      null;

  /// Takes the files at [paths] off the list, and the games that came from
  /// no other out of the user's. Answers the ids of those games; null when
  /// that could not be saved, and the files are then still on the list.
  Future<Set<String>?> remove(Set<String> paths) async {
    var gone = const <String>{};
    var taken = const <String, Set<String>>{};
    final kept = await _notes.update((notes) {
      taken = {for (final path in paths) path: ?notes.files[path]};
      final kept = {
        for (final MapEntry(:key, :value) in notes.files.entries)
          if (!paths.contains(key)) key: value,
      };
      gone = {
        for (final path in paths) ...?notes.files[path],
      }.difference({for (final ids in kept.values) ...ids});
      return notes.copyWith(files: kept);
    });
    if (kept == null) return null;
    if (await _cache.revise(site, '', gone: gone)) return gone;
    // Their games are still there, and only a file on the list can take
    // them away the next time.
    await _notes.update(
      (notes) => notes.copyWith(files: {...notes.files, ...taken}),
    );
    return null;
  }

  /// The games [username], the names the user goes by, played in the files.
  /// They are read whole, whatever is asked for. A file that is gone, as
  /// from a disk not plugged in, has nothing new; its games are saved. So
  /// are those of one that all at once has none of the user's: a name
  /// mistyped takes nothing away.
  @override
  Future<GamesFetch> recent(
    String username, {
    int? max,
    DateTime? since,
    Set<GameSpeed>? speeds,
    void Function(String)? progress,
  }) async {
    final unread = <String>[];
    final read = <String, Map<String, String>>{};
    final before = (await _notes.read()).files;
    for (final MapEntry(key: path, value: ids) in before.entries) {
      switch (await _files.read(path)) {
        case PickedText(:final text):
          final own = await _offThread(
            text.length,
            () => ownGamesIn(text, username),
          );
          if (own.isEmpty && ids.isNotEmpty) continue;
          read[path] = {for (final game in own) gameIdIn(game): game};
        case PickedUnread(:final missing):
          if (!missing) unread.add(p.basename(path));
      }
    }
    if (read.isEmpty) return GamesFetched(const [], unread: unread);
    return _settled(before, read, unread);
  }

  /// Brings the saved games in line with the files just [read], each game by
  /// its id: one corrected in its file is the game it was, and one no file
  /// has any more goes. [before] are the ids each file had.
  Future<GamesFetched> _settled(
    Map<String, Set<String>> before,
    Map<String, Map<String, String>> read,
    List<String> unread,
  ) async {
    final now = {for (final games in read.values) ...games};
    final elsewhere = {
      for (final MapEntry(key: path, value: ids) in before.entries)
        if (!read.containsKey(path)) ...ids,
    };
    final lost = {
      for (final path in read.keys) ...?before[path],
    }.difference({...now.keys, ...elsewhere});
    final corrected = lost.isEmpty
        ? const <String, CorrectedGame>{}
        : await _corrected(lost, now);
    String idOf(String id) => corrected[id]?.id ?? id;
    final kept = {for (final id in now.keys) idOf(id)};
    final landed = await _cache.revise(
      GameSite.pgn,
      '',
      gone: lost.difference(kept),
      changed: {for (final game in corrected.values) game.id: ?game.text},
    );
    if (landed) {
      await _notes.update(
        (notes) => notes.copyWith(
          files: {
            for (final MapEntry(:key, :value) in notes.files.entries)
              key: read[key]?.keys.map(idOf).toSet() ?? value,
          },
        ),
      );
    }
    return GamesFetched(
      [
        for (final MapEntry(key: id, value: text) in now.entries)
          if (!corrected.containsKey(id)) text,
      ],
      unread: unread,
      replayed: {
        for (final game in corrected.values)
          if (landed && game.replayed) game.id,
      },
    );
  }

  Future<Map<String, CorrectedGame>> _corrected(
    Set<String> lost,
    Map<String, String> now,
  ) async {
    final saved = await _cache.all(GameSite.pgn, '') ?? const [];
    final ids = {for (final game in saved) gameIdIn(game)};
    final was = [
      for (final game in saved)
        if (lost.contains(gameIdIn(game))) game,
    ];
    final found = [
      for (final MapEntry(key: id, value: text) in now.entries)
        if (!ids.contains(id)) text,
    ];
    return _compared(was, found);
  }

  static Future<Map<String, CorrectedGame>> _compared(
    List<String> was,
    List<String> found,
  ) => _offThread(
    [...was, ...found].fold(0, (size, game) => size + game.length),
    () => correctedGames(was, found),
  );

  static Future<T> _offThread<T>(int size, T Function() work) =>
      size < readOffThreadFrom ? Future.value(work()) : Isolate.run(work);
}
