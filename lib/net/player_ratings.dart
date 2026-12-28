import 'dart:convert';

import 'package:http/http.dart' as http;

import 'lichess_http.dart';

typedef PlayerRating = ({String name, int? rating});

/// The public US Chess member endpoint. UI receives a result, never a client.
final class PlayerRatings {
  PlayerRatings(this.client);
  final http.Client client;
  DateTime? _last;
  Future<PlayerRating> lookup(String id) async {
    if (!RegExp(r'^\d{7,9}$').hasMatch(id)) {
      throw const FormatException('A US Chess ID is 7 to 9 digits.');
    }
    final last = _last;
    if (last != null) {
      final wait =
          const Duration(milliseconds: 700) - DateTime.now().difference(last);
      if (wait > Duration.zero) await Future<void>.delayed(wait);
    }
    _last = DateTime.now();
    final response = await client
        .get(
          Uri.https('ratings-api.uschess.org', '/api/v1/members/$id'),
          headers: {'User-Agent': appUserAgent},
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode == 404) {
      throw const FormatException('US Chess has no member with that ID.');
    }
    if (response.statusCode != 200) {
      throw StateError(
        'US Chess answered HTTP ${response.statusCode}. Try again later.',
      );
    }
    final read = _read(response.bodyBytes);
    if (read == null) {
      throw StateError('US Chess sent no member. Try again later.');
    }
    return read;
  }

  /// The member in [body], with the regular rating when there is one a
  /// player can have; null when it holds no member.
  static PlayerRating? _read(List<int> body) {
    final Object? data;
    try {
      data = jsonDecode(utf8.decode(body, allowMalformed: true));
    } on FormatException {
      return null;
    }
    if (data is! Map) return null;
    final name = memberName(data);
    return name.isEmpty ? null : (name: name, rating: regularRating(data));
  }
}

/// The name in a US Chess member's [row] as it is written there; empty when
/// it has none.
String memberName(Map row) => [
  for (final key in ['firstName', 'lastName'])
    if (row[key] case final String part when part.trim().isNotEmpty)
      part.trim(),
].join(' ');

/// The regular rating in a US Chess member's [row]; null for somebody
/// without one.
int? regularRating(Map row) => [
  if (row['ratings'] case final List ratings)
    for (final kind in ratings)
      if (kind case {'ratingSystem': 'R', 'rating': final Object rating})
        ?ratingIn(rating),
].firstOrNull;

/// [value] where it is a rating a player can have.
int? ratingIn(Object? value) =>
    value is num && value >= _least && value <= _most ? value.toInt() : null;

const _least = 100;
const _most = 3500;
