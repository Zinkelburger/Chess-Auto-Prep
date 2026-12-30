import 'dart:convert';

import 'package:http/http.dart' as http;

import '../chess/players/found_player.dart';
import '../chess/players/player.dart';
import 'lichess_http.dart';

typedef PlayerRating = ({String name, int? rating});

/// The public register of US Chess members, asked by number or by name. It
/// needs no key, and is told nothing but the words typed.
final class UsChess {
  UsChess(this.client);

  final http.Client client;

  static const _members = '/api/v1/members';

  /// When [rating] last asked: a whole list is looked up one member after
  /// another, so those are kept [_apart].
  DateTime? _last;
  static const _apart = Duration(milliseconds: 700);

  /// Member [id]'s name, and their regular rating if they have one. Throws in
  /// words where there is no such member or no answer.
  Future<PlayerRating> rating(String id) async {
    if (!RegExp(r'^\d{7,9}$').hasMatch(id)) {
      throw const FormatException('A US Chess ID is 7 to 9 digits.');
    }
    if (_last case final last?) {
      final wait = _apart - DateTime.now().difference(last);
      if (wait > Duration.zero) await Future<void>.delayed(wait);
    }
    _last = DateTime.now();
    final row = await _get(
      '$_members/$id',
    ).timeout(const Duration(seconds: 20));
    if (row == null) {
      throw const FormatException('US Chess has no member with that ID.');
    }
    final name = row is Map ? _name(row) : '';
    if (row is! Map || name.isEmpty) {
      throw const FormatException('US Chess sent no member.');
    }
    return (name: name, rating: _regular(row));
  }

  /// The members [asked] may be: the one with that number, where it is one of
  /// eight digits, or the ten highest rated of a name like it.
  Future<List<FoundPlayer>> find(String asked) async {
    final byId = _digits.hasMatch(asked);
    if (byId && asked.length != 8) return const [];
    final read = byId
        ? await _get('$_members/$asked')
        : await _get(_members, {
            'Fuzzy': asked,
            'Offset': '0',
            'Size': '10',
            // Ten of a common name are the ten likeliest to be prepared
            // for, not the first ten by the alphabet.
            'SortBy': 'rating',
            'Dir': 'desc',
          });
    final rows = byId ? [read] : (read is Map ? read['items'] : null);
    if (rows is! List) throw const FormatException('Not a list of members.');
    return [for (final row in rows.whereType<Map>()) ?_member(row)];
  }

  static FoundPlayer? _member(Map row) {
    final id = row['id'], name = _name(row);
    if (id is! String || !_digits.hasMatch(id) || name.isEmpty) return null;
    return FoundPlayer(
      name: registerName(name),
      title: titleOfCode(row['fideTitle']),
      usChessRating: _regular(row),
      usChessId: id,
      fideId: fideIdOf(row['fideId']),
      place: wordIn(row['stateRep']),
    );
  }

  /// The JSON at [path]; null for a number nobody has.
  Future<Object?> _get(String path, [Map<String, String>? query]) async {
    final response = await client.get(
      Uri.https('ratings-api.uschess.org', path, query),
      headers: const {'User-Agent': appUserAgent, 'Accept': 'application/json'},
    );
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw http.ClientException(
        'US Chess answered HTTP ${response.statusCode}',
      );
    }
    try {
      return jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    } on FormatException {
      // Its own words would quote the answer into the log.
      throw const FormatException('US Chess sent no data.');
    }
  }

  /// The name in a member's [row] as it is written there; empty when it has
  /// none.
  static String _name(Map row) =>
      [?wordIn(row['firstName']), ?wordIn(row['lastName'])].join(' ');

  /// The regular rating in a member's [row]; null for somebody without one.
  static int? _regular(Map row) => [
    if (row['ratings'] case final List ratings)
      for (final kind in ratings)
        if (kind case {'ratingSystem': 'R', 'rating': final Object rating})
          ?ratingIn(rating),
  ].firstOrNull;

  static final _digits = RegExp(r'^\d+$');
}
