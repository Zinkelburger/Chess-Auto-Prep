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
    final name = [
      for (final key in ['firstName', 'lastName'])
        if (data[key] case final String part when part.isNotEmpty) part,
    ].join(' ');
    if (name.isEmpty) return null;
    final ratings = data['ratings'];
    final regular = [
      if (ratings is List)
        for (final row in ratings)
          if (row case {
            'ratingSystem': 'R',
            'rating': final num rating,
          } when rating >= _least && rating <= _most)
            rating.toInt(),
    ];
    return (name: name, rating: regular.firstOrNull);
  }

  static const _least = 100;
  static const _most = 3500;
}
