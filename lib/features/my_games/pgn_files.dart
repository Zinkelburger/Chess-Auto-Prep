import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../chess/pgn/chapter.dart' show readOffThreadFrom;
import '../../chess/tactics/game_ids.dart';
import '../../chess/tactics/own_games.dart';
import '../../diagnostics/log.dart';
import '../../net/recent_games.dart';
import '../../storage/my_games_notes.dart';
import '../../storage/pgn_file_import.dart';
import '../../storage/pgn_file_picker.dart';

/// What a PGN file the user picked holds: its players, those in the most
/// games first, or why it could not be read.
typedef PgnLook = ({Map<String, int> players, String? problem});

/// The user's own PGN files, over-the-board games above all, as one more
/// place their games come from. Each is read again whenever games are got,
/// so one kept up to date after every tournament is added once.
final class PgnFiles implements RecentGames {
  PgnFiles({required this._picker, required this._files, required this._notes});

  final PgnFilePicker _picker;
  final PgnFileImport _files;
  final MyGamesNotesStore _notes;

  @override
  GameSite get site => GameSite.pgn;

  Future<String?> pick() => _picker.pickPgn();

  /// The files added, by path.
  Future<List<String>> paths() async => [...(await _notes.read()).files.keys];

  Future<PgnLook> look(String path) async => switch (await _files.read(path)) {
    PickedText(:final text) => (
      players: await _offThread(text, () => playersIn(text)),
      problem: null,
    ),
    PickedUnread(:final detail) => (
      players: const <String, int>{},
      problem: detail,
    ),
  };

  /// Adds the file at [path]; whether that was kept.
  Future<bool> add(String path) async =>
      await _notes.update(
        (notes) => notes.copyWith(
          files: {...notes.files, path: notes.files[path] ?? const {}},
        ),
      ) !=
      null;

  /// Takes the files at [paths] off the list. Answers the ids of the games
  /// that came from no other.
  Future<Set<String>> remove(Set<String> paths) async {
    var gone = const <String>{};
    await _notes.update((notes) {
      final kept = {
        for (final MapEntry(:key, :value) in notes.files.entries)
          if (!paths.contains(key)) key: value,
      };
      gone = {
        for (final path in paths) ...?notes.files[path],
      }.difference({for (final ids in kept.values) ...ids});
      return notes.copyWith(files: kept);
    });
    return gone;
  }

  /// The games [username], the names the user goes by, played in the files.
  /// They are read whole, whatever is asked for. A file that is gone, as
  /// from a disk not plugged in, has nothing new; its games are saved.
  @override
  Future<GamesFetch> recent(
    String username, {
    int? max,
    DateTime? since,
    Set<GameSpeed>? speeds,
    void Function(String)? progress,
  }) async {
    final games = <String>[];
    final unread = <String>[];
    final ids = <String, Set<String>>{};
    for (final path in await paths()) {
      switch (await _files.read(path)) {
        case PickedText(:final text):
          final own = await _offThread(text, () => ownGamesIn(text, username));
          games.addAll(own);
          ids[path] = {for (final game in own) gameIdIn(game)};
        case PickedUnread():
          File(path).existsSync()
              ? unread.add(p.basename(path))
              : log.w('read your PGN file', '$path is not there');
      }
    }
    if (ids.isNotEmpty) {
      await _notes.update(
        (notes) => notes.copyWith(
          files: {
            for (final MapEntry(:key, :value) in notes.files.entries)
              key: ids[key] ?? value,
          },
        ),
      );
    }
    return GamesFetched(games, unread: unread);
  }

  static Future<T> _offThread<T>(String text, T Function() work) =>
      text.length < readOffThreadFrom
      ? Future.value(work())
      : Isolate.run(work);
}
