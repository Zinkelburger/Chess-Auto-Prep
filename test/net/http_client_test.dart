import 'dart:async';
import 'dart:io';

import 'package:chess_auto_prep/net/http_client.dart';
import 'package:chess_auto_prep/net/remote_queue.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

/// The app's own client over sockets a test hands out: a network that takes
/// a connection and never says whether it was made.
void main() {
  test('a connection that is never made is given up, and the request behind '
      'it goes out', () {
    final connecting = <String>[];
    IOOverrides.runZoned(
      () => fakeAsync((async) {
        final client = appHttpClient();
        addTearDown(client.close);
        final run = RemoteQueue(client).run();
        String? first = 'pending';
        unawaited(
          run.get(Uri.http('hung.example', '/')).then((b) => first = b),
        );
        unawaited(run.get(Uri.http('next.example', '/')));

        async.elapse(RemoteQueue.wait + const Duration(seconds: 1));
        expect(first, isNull, reason: 'the caller is not kept waiting');
        expect(connecting, ['hung.example']);

        async.elapse(connectTimeout);
        expect(connecting, ['hung.example', 'next.example']);
      }),
      socketStartConnect:
          (host, port, {Object? sourceAddress, int sourcePort = 0}) async {
            connecting.add('$host');
            return ConnectionTask.fromSocket(Completer<Socket>().future, () {});
          },
    );
  });
}
