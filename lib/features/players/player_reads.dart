import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../chess/pgn/chapter.dart' show readOffThreadFrom;
import '../../chess/pgn/game_text.dart';
import '../../chess/players/player.dart';
import '../../diagnostics/log.dart';
import '../../storage/document_ref.dart';
import '../../storage/my_games_files.dart';
import '../../storage/pgn_document_store.dart';
import 'player_games.dart';

/// A person's saved games as their files had them: the corpus, the version
/// of each file it is from, and what could not be read.
final class PlayerRead {
  const PlayerRead(this.corpus, this.revisions, this.notes);

  final PlayerCorpus corpus;
  final Map<DocumentRef, Revision> revisions;
  final List<String> notes;
}

/// Reads people's saved games, and keeps those of the last few, so that
/// going back to one of a tournament's players, or on to the one read
/// ahead, waits for nothing. What is kept is used only while its files are
/// as they were read. Two are read at once, whoever steps through a group
/// however quickly: a very large collection takes seconds and memory, and
/// the ones only stepped past are never read.
final class PlayerReads {
  PlayerReads(this._documents, this._cache);

  final PgnDocumentStore _documents;
  final GamesCache _cache;

  /// The person open, the one before and the one after.
  static const _most = 3;

  /// By [readBy], the one asked for last at the end.
  final _kept = <String, PlayerRead>{};

  /// Who was read ahead last, and that read.
  String? _aheadKey;
  Future<void>? _ahead;
  bool _disposed = false;

  static const _atOnce = 2;
  int _under = 0;
  final _waiting = Queue<Completer<void>>();

  /// What of a record decides which games are read and whose they are.
  static String readBy(Player player) => jsonEncode([
    player.names,
    [for (final a in player.accounts) '${a.site.name} ${a.username}'],
    player.files,
    '${player.fields['fide_id']}',
    player.fields['master_games'],
  ]);

  /// The games of [player] as their files are now; [readAhead] of them is
  /// waited for first. [counted] hears how many there are before the openings
  /// are built from them. One no longer [wanted] when its turn comes throws.
  Future<PlayerRead> read(
    Player player, {
    void Function(int)? counted,
    bool Function()? wanted,
  }) async {
    final key = readBy(player);
    if (key == _aheadKey) await _ahead;
    if (_kept.remove(key) case final known?) {
      _kept[key] = known;
      if (await current(known.revisions)) return known;
      _kept.remove(key);
    }
    return _inTurn(wanted, () => _read(player, counted));
  }

  Future<PlayerRead> _inTurn(
    bool Function()? wanted,
    Future<PlayerRead> Function() read,
  ) async {
    if (_under < _atOnce) {
      _under++;
    } else {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    try {
      if (_disposed || wanted?.call() == false) {
        throw StateError('Another player was opened.');
      }
      return await read();
    } finally {
      if (_waiting.isEmpty) {
        _under--;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }

  /// Reads [player]'s games now, for when they are opened next. One who was
  /// asked for last is not read again.
  Future<void> readAhead(Player player) async {
    final key = readBy(player);
    if (_disposed || key == _aheadKey) return _ahead;
    _aheadKey = key;
    _ahead = null;
    if (_kept.containsKey(key)) return;
    return _ahead = _inTurn(() => key == _aheadKey, () => _read(player, null))
        .then(
          (_) {},
          // It is read again, and said, when they are opened.
          onError: (Object error) => log.i('players: not read ahead: $error'),
        );
  }

  /// Whether every file of [revisions] is as it was then.
  Future<bool> current(Map<DocumentRef, Revision> revisions) async {
    for (final MapEntry(key: ref, value: revision) in Map.of(
      revisions,
    ).entries) {
      final now = await _documents.open(ref);
      if (now is! Opened || now.revision != revision) return false;
    }
    return true;
  }

  Future<PlayerRead> _read(Player player, void Function(int)? counted) async {
    final paths = {
      ...player.files,
      for (final account in player.accounts)
        _cache.refFor(account.site, account.username).path,
    };
    final games = <PlayerGame>[];
    final revisions = <DocumentRef, Revision>{};
    final notes = <String>[];
    for (final path in paths) {
      final ref = DocumentRef(path);
      switch (await _documents.open(ref)) {
        case Opened(:final text, :final revision):
          revisions[ref] = revision;
          for (final (i, game) in (await _gameTexts(text)).indexed) {
            games.add(PlayerGame(file: ref, index: i, text: game));
          }
        case Unreadable(:final detail):
          notes.add('${p.basename(path)}: $detail');
        case Absent():
          if (player.files.contains(path)) {
            notes.add('${p.basename(path)} is missing. Link the file again.');
          }
      }
    }
    if (paths.isNotEmpty && revisions.isEmpty && notes.isNotEmpty) {
      throw StateError(notes.join('\n'));
    }
    counted?.call(games.length);
    final read = PlayerRead(
      await analyzePlayerGames(player, games),
      revisions,
      notes,
    );
    if (!await current(revisions)) {
      throw StateError('Games changed while being read. Reload this player.');
    }
    // One with a file not there yet is read again: it may come.
    if (!_disposed && revisions.length == paths.length) {
      _kept[readBy(player)] = read;
      if (_kept.length > _most) _kept.remove(_kept.keys.first);
    }
    return read;
  }

  void dispose() {
    _disposed = true;
    _kept.clear();
  }
}

/// The games of [text], split off the UI isolate once the file is large, as
/// the saved-games count does. Top-level, so the closure sends only the text.
Future<List<String>> _gameTexts(String text) {
  List<String> split() => [
    for (final game in splitChapterText(text).games) game.text,
  ];
  return text.length < readOffThreadFrom
      ? Future.value(split())
      : Isolate.run(split);
}
