/// Replies as a network gives them on a bad day: a recorded body damaged in
/// one named way, the status and headers it comes with, and a connection
/// that may drop part way.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../props.dart';

/// What a proxy, a login wall or a site being repaired answers in place of
/// the data, often with status 200.
const strangerPages = [
  '<!DOCTYPE html>\n<html><head><title>Just a moment...</title></head>'
      '<body>Checking your browser before accessing the site.</body></html>',
  '<html>\r\n<head><title>502 Bad Gateway</title></head>\r\n<body>'
      '<center><h1>502 Bad Gateway</h1></center></body></html>',
  'Service temporarily unavailable',
  'error code: 1015',
  '{"error":"Too many requests"}',
  '{"code":0,"message":"An internal error has occurred."}',
];

/// Statuses a site or something before it refuses with.
const refusals = [400, 401, 403, 404, 410, 418, 429, 500, 502, 503, 504];

/// `Retry-After` in both its forms, and nonsense.
const retryAfters = [
  '1',
  '120',
  '-5',
  '99999999999999999999',
  'NaN',
  'Wed, 21 Oct 2026 07:28:00 GMT',
  'soon',
  '',
];

/// Numbers as a broken serialiser writes them.
const oddNumbers = <Object?>[
  'NaN',
  'Infinity',
  '12',
  -1,
  1e308,
  0.5,
  9223372036854775807,
  true,
  null,
  <Object?>[],
  <String, Object?>{},
];

/// One reply. [dropsAfter] is how many bytes arrive before the connection
/// is lost; null for a reply that arrives whole, and -1 for no reply.
final class Reply {
  const Reply(
    this.name,
    this.bytes, {
    this.status = 200,
    this.headers = const {},
    this.dropsAfter,
  });

  Reply.text(String name, String text, {int status = 200})
    : this(name, utf8.encode(text), status: status);

  /// What was done to it, so a failure says which.
  final String name;
  final List<int> bytes;
  final int status;
  final Map<String, String> headers;
  final int? dropsAfter;

  bool get arrives => dropsAfter == null;

  http.StreamedResponse get streamed {
    final drops = dropsAfter;
    if (drops == -1) throw http.ClientException('Connection refused');
    return http.StreamedResponse(
      drops == null
          ? Stream.value(bytes)
          : _cut(bytes.sublist(0, drops.clamp(0, bytes.length))),
      status,
      headers: headers,
      contentLength: bytes.length,
    );
  }

  static Stream<List<int>> _cut(List<int> bytes) async* {
    yield bytes;
    throw http.ClientException(
      'Connection closed before full body was received',
    );
  }

  @override
  String toString() {
    final text = utf8.decode(bytes, allowMalformed: true);
    return '$name: HTTP $status $headers drops:$dropsAfter $text';
  }
}

/// A reply that carries none of the data asked for, whatever the client:
/// a page in its place, nothing, a refusal or a lost connection.
Reply noAnswer(Rand rand, String good) => switch (rand.nextInt(8)) {
  0 || 1 => Reply.text('a page', rand.pick(strangerPages)),
  2 => Reply.text('empty', rand.pick(const ['', ' ', '\r\n', '\u0000'])),
  3 || 4 => Reply(
    'refused',
    utf8.encode(rand.pick([...strangerPages, '', good])),
    status: rand.pick(refusals),
    headers: {if (rand.nextBool()) 'retry-after': rand.pick(retryAfters)},
  ),
  5 => const Reply('no connection', [], dropsAfter: -1),
  6 => Reply(
    'dropped',
    utf8.encode(good),
    dropsAfter: rand.nextInt(utf8.encode(good).length),
  ),
  _ => Reply(
    'another encoding',
    rand.pick([
      [
        0xff,
        0xfe,
        for (final c in good.codeUnits) ...[c & 0xff, c >> 8],
      ],
      [for (var i = 0; i < 64; i++) rand.nextInt(256)],
      [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3],
    ]),
  ),
};

/// Content types the same bytes may come with, a broken one among them.
Map<String, String> contentTypes(Rand rand) => rand.pick(const [
  <String, String>{},
  {'content-type': 'application/json'},
  {'content-type': 'application/json; charset=utf-8'},
  {'content-type': 'text/html; charset=nonsense'},
  {'content-type': ';;;'},
]);

/// A client that answers every request with [answer]'s reply and lists what
/// was asked in [asked]. No socket is ever opened.
MockClient replying(
  Reply Function(http.BaseRequest request) answer, {
  List<http.BaseRequest>? asked,
}) => MockClient.streaming((request, _) async {
  asked?.add(request);
  return answer(request).streamed;
});
