import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../chess/players/found_player.dart';
import '../chess/players/player.dart';
import '../diagnostics/log.dart';
import 'lichess_http.dart';
import 'us_chess.dart';

/// Finds a person by name or number in the two registers there are: US Chess
/// members, and FIDE's players as Lichess has them. Neither needs a key, and
/// neither is told anything but the words typed.
final class PlayerSearch {
  PlayerSearch(
    this.client, {
    this.timeout = const Duration(seconds: 15),
    this.grace = const Duration(seconds: 1),
  });

  final http.Client client;

  /// How long either is waited for.
  final Duration timeout;

  /// How long the quicker one's answer is held for the other's, so that the
  /// list seldom changes once it is up.
  final Duration grace;

  /// Asks both at once: the answers of both, after those of the quicker one
  /// alone where the other is slow. One that fails is named in
  /// [PlayersFound.unreached] and never hides the other.
  Stream<PlayersFound> find(String typed) async* {
    final asked = typed.trim();
    List<FoundPlayer>? members, players;
    final unreached = <String>[];
    PlayersFound found() => (
      players: joinFound(asked, members ?? const [], players ?? const []),
      unreached: List.of(unreached),
    );
    Future<List<FoundPlayer>> ask(
      String name,
      Future<List<FoundPlayer>> Function(String asked) source,
    ) async {
      try {
        return await source(asked).timeout(timeout);
      } on Object catch (error) {
        // By its kind alone: an exception may quote the address, and that
        // has the name typed in it.
        log.i('search $name for a player: ${error.runtimeType}');
        unreached.add(name);
        return const [];
      }
    }

    final both = Future.wait([
      ask('US Chess', UsChess(client).find).then((found) => members = found),
      ask('FIDE', _fide).then((found) => players = found),
    ]);
    final done = await Future.any([
      both.then((_) => true),
      Future<bool>.delayed(grace, () => false),
    ]);
    if (!done) {
      final early = found();
      if (early.players.isNotEmpty) yield early;
      await both;
    }
    yield found();
  }

  Future<List<FoundPlayer>> _fide(String asked) async {
    final byId = _digits.hasMatch(asked);
    final read = await _get(
      Uri.https(
        'lichess.org',
        byId ? '/api/fide/player/$asked' : '/api/fide/player',
        byId ? null : {'q': asked},
      ),
    );
    final rows = byId ? [read] : read;
    if (rows is! List) throw const FormatException('Not a list of players.');
    return [for (final row in rows.whereType<Map>()) ?_player(row)];
  }

  FoundPlayer? _player(Map row) {
    final id = fideIdOf(row['id']), name = wordIn(row['name']);
    if (id == null || name == null) return null;
    return FoundPlayer(
      name: registerName(name),
      title: wordIn(row['title']),
      fideRating: ratingIn(row['standard']),
      fideId: id,
      place: wordIn(row['federation']),
    );
  }

  /// The JSON at [address]; an empty row for a number nobody has.
  Future<Object?> _get(Uri address) async {
    final response = await client.get(
      address,
      headers: lichessHeaders(accept: 'application/json'),
    );
    if (response.statusCode == 404) return const <String, Object?>{};
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    return jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
  }

  static final _digits = RegExp(r'^\d+$');
}
