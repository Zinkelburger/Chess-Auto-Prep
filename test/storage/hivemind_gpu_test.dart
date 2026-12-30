// Hivemind's NVIDIA build as the app downloads it: against a server on this
// machine serving a small zip, so nothing here fetches the real 2 GB. A
// whole download, a wrong checksum, a connection cut and resumed, a cancel,
// a clean restart and a removal.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:chess_auto_prep/storage/hivemind_gpu.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/full_disk.dart';

const _folder = 'hivemind-test-tensorrt';

/// A zip shaped like the release's: one top folder with the launcher, a
/// library folder, and filler so a download has a middle to stop in.
Uint8List bundleZip({bool withLauncher = true, int filler = 200000}) {
  final noise = Uint8List(filler);
  for (var i = 0; i < filler; i++) {
    noise[i] = (i * 7919 + (i >> 8)) & 0xff;
  }
  final archive = Archive()
    ..add(ArchiveFile.noCompress('$_folder/lib/model.bin', filler, noise))
    ..add(ArchiveFile.string('$_folder/LICENSE', 'MIT'));
  if (withLauncher) {
    archive.add(
      ArchiveFile.string('$_folder/hivemind', '#!/bin/sh\necho hi\n'),
    );
  }
  return ZipEncoder().encodeBytes(archive);
}

/// One request the server saw: its path and the byte its range starts at.
typedef Seen = ({String path, int? from});

/// A server on this machine that serves [payload] at `/bundle.zip` the way
/// a release host does, ranges included, and misbehaves as a test asks.
final class FixtureServer {
  FixtureServer._(this._server, this.payload) {
    _server.listen(_serve);
  }

  static Future<FixtureServer> start(Uint8List payload) async =>
      FixtureServer._(
        await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
        payload,
      );

  final ServerSocket _server;
  Uint8List payload;
  final seen = <Seen>[];

  /// Ends the connection after this many bytes of the body, once.
  int? cutAfter;

  /// Sends this many bytes of the body, then waits for [release].
  int? holdAfter;
  var _held = Completer<void>();
  final holding = Completer<void>();

  /// Answers every range request with the whole file, as a host without
  /// range support does.
  bool ignoreRanges = false;

  /// Answers this status with no body instead of the file.
  int? status;

  /// Connections the client closed while the server was holding.
  int dropped = 0;

  String get url => 'http://127.0.0.1:${_server.port}/bundle.zip';
  String get redirecting => 'http://127.0.0.1:${_server.port}/latest';

  void release() => _held.complete();

  Future<void> close() => _server.close();

  Future<void> _serve(Socket socket) async {
    final head = StringBuffer();
    final gotHead = Completer<void>();
    final sub = socket.listen(
      (bytes) {
        head.write(latin1.decode(bytes));
        if ('$head'.contains('\r\n\r\n') && !gotHead.isCompleted) {
          gotHead.complete();
        }
      },
      onError: (Object _) {},
      onDone: () {
        if (!gotHead.isCompleted) gotHead.complete();
        if (!_held.isCompleted && holding.isCompleted) dropped++;
      },
    );
    await gotHead.future;
    final lines = '$head'.split('\r\n');
    final path = lines.first.split(' ').elementAtOrNull(1) ?? '';
    final range = RegExp(
      r'^range: bytes=(\d+)-',
      caseSensitive: false,
      multiLine: true,
    ).firstMatch('$head');
    final from = range == null ? null : int.parse(range[1]!);
    seen.add((path: path, from: from));
    try {
      await _answer(socket, path, from);
      await socket.flush();
    } on Object {
      // The client went first: what a cancel looks like from here.
    }
    await sub.cancel();
    socket.destroy();
  }

  Future<void> _answer(Socket socket, String path, int? from) async {
    void headers(int code, String reason, Map<String, Object> fields) {
      socket.write('HTTP/1.1 $code $reason\r\n');
      for (final MapEntry(:key, :value) in fields.entries) {
        socket.write('$key: $value\r\n');
      }
      socket.write('Connection: close\r\n\r\n');
    }

    if (path == '/latest') {
      return headers(302, 'Found', {
        'Location': '/bundle.zip',
        'Content-Length': 0,
      });
    }
    if (status case final code?) {
      return headers(code, 'No', {'Content-Length': 0});
    }
    final total = payload.length;
    var start = 0;
    if (from != null && !ignoreRanges) {
      if (from >= total) {
        return headers(416, 'Range Not Satisfiable', {
          'Content-Range': 'bytes */$total',
          'Content-Length': 0,
        });
      }
      start = from;
      headers(206, 'Partial Content', {
        'Content-Range': 'bytes $start-${total - 1}/$total',
        'Content-Length': total - start,
      });
    } else {
      headers(200, 'OK', {'Content-Length': total});
    }
    var end = total;
    if (cutAfter case final cut?) {
      cutAfter = null;
      end = (start + cut).clamp(start, total);
    }
    if (holdAfter case final hold?) {
      holdAfter = null;
      final pause = (start + hold).clamp(start, end);
      socket.add(Uint8List.sublistView(payload, start, pause));
      await socket.flush();
      if (!holding.isCompleted) holding.complete();
      await _held.future;
      _held = Completer<void>();
      start = pause;
    }
    socket.add(Uint8List.sublistView(payload, start, end));
  }
}

void main() {
  // Under `flutter test` every HTTP request is answered 400 without leaving
  // the process; these go to the server on this machine.
  HttpOverrides.global = null;

  late Directory temp;
  late Directory root;
  late Uint8List zip;
  late FixtureServer server;
  final owners = <HivemindGpu>[];

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('hivemind-gpu-');
    root = Directory(p.join(temp.path, 'bughouse', 'gpu'));
    zip = bundleZip();
    server = await FixtureServer.start(zip);
  });

  tearDown(() async {
    for (final owner in owners) {
      owner.dispose();
    }
    owners.clear();
    await server.close();
    await temp.delete(recursive: true);
  });

  HivemindGpu gpu({String? url, String? sha, int? bytes}) {
    final owner = HivemindGpu(
      root: root,
      bundle: (
        url: url ?? server.url,
        sha256: sha ?? sha256.convert(zip).toString(),
        bytes: bytes ?? zip.length,
        folder: _folder,
        launcher: 'hivemind',
      ),
      progressEvery: Duration.zero,
    );
    owners.add(owner);
    return owner;
  }

  File part() => File(p.join(root.path, 'download.zip.part'));
  String launcher() => p.join(root.path, _folder, 'hivemind');

  /// The kinds of state [owner] passes through from here on.
  List<Type> watch(HivemindGpu owner) {
    final states = <Type>[];
    owner.addListener(() {
      final kind = owner.state.runtimeType;
      if (states.lastOrNull != kind) states.add(kind);
    });
    return states;
  }

  test('nothing is there until it is asked for', () async {
    final owner = gpu();
    await owner.refresh();
    expect(owner.state, isA<GpuAbsent>());
    expect((owner.state as GpuAbsent).partial, 0);
    expect(owner.launcher, isNull);
    expect(server.seen, isEmpty);
    expect(await root.exists(), isFalse);
  });

  test('a download is fetched, checked, unzipped and installed', () async {
    final owner = gpu();
    final states = watch(owner);
    await owner.download();
    expect(states, [GpuDownloading, GpuChecking, GpuExtracting, GpuInstalled]);
    expect(owner.launcher, launcher());
    expect(owner.busy, isFalse);
    expect(await File(launcher()).readAsString(), startsWith('#!/bin/sh'));
    expect(
      await File(p.join(root.path, _folder, 'lib', 'model.bin')).length(),
      200000,
    );
    if (!Platform.isWindows) {
      final mode = (await File(launcher()).stat()).mode;
      expect(mode & 0x40, isNot(0), reason: 'the launcher may run');
    }
    // Only the build and its marker are left: no zip, no staging folder.
    final left = [await for (final entry in root.list()) p.basename(entry.path)]
      ..sort();
    expect(left, [_folder, 'installed.json']);
    expect(server.seen, [(path: '/bundle.zip', from: null)]);
  });

  test('an install is found again from the disk, by another owner', () async {
    await gpu().download();
    final later = gpu();
    expect(later.launcher, isNull);
    await later.refresh();
    expect((later.state as GpuInstalled).launcher, launcher());
    expect(server.seen, hasLength(1));
  });

  test('an install of another pinned build is not this one', () async {
    await gpu().download();
    final newer = gpu(sha: 'f' * 64);
    await newer.refresh();
    expect(newer.state, isA<GpuAbsent>());
  });

  test('progress is told as the bytes come', () async {
    final owner = gpu();
    final seen = <int>[];
    owner.addListener(() {
      if (owner.state case GpuDownloading(:final received, :final total)) {
        expect(total, zip.length);
        if (received > 0) seen.add(received);
      }
    });
    await owner.download();
    expect(seen, isNotEmpty);
    expect(seen.last, zip.length);
    expect([...seen]..sort(), seen, reason: 'never goes back');
  });

  test(
    'a download that does not match its SHA-256 is deleted and said',
    () async {
      final owner = gpu(sha: 'a' * 64);
      final states = watch(owner);
      await owner.download();
      expect(states, [GpuDownloading, GpuChecking, GpuFailed]);
      final failed = owner.state as GpuFailed;
      expect(
        failed.reason,
        'The download did not match its published SHA-256 and was deleted. '
        'Download it again.',
      );
      expect(failed.partial, 0);
      expect(await part().exists(), isFalse);
      expect(await Directory(p.join(root.path, _folder)).exists(), isFalse);
      expect(owner.launcher, isNull);
      await owner.refresh();
      expect((owner.state as GpuAbsent).partial, 0);
    },
  );

  test('a connection cut mid-way keeps what came, and a second try resumes '
      'from there', () async {
    server.cutAfter = 60000;
    final owner = gpu();
    await owner.download();
    final failed = owner.state as GpuFailed;
    expect(failed.reason, 'The download was interrupted. Resume to carry on.');
    expect(failed.partial, 60000);
    expect(await part().length(), 60000);
    expect(owner.launcher, isNull);

    // What a restart of the app sees.
    final later = gpu();
    await later.refresh();
    expect((later.state as GpuAbsent).partial, 60000);
    final states = watch(later);
    await later.download();
    expect(states.last, GpuInstalled);
    expect(server.seen, [
      (path: '/bundle.zip', from: null),
      (path: '/bundle.zip', from: 60000),
    ]);
    expect(await File(launcher()).exists(), isTrue);
  });

  test('a disk that fills up stops the download and says so, and a try with '
      'room again resumes from what is there', () async {
    // The rest is still to come when the disk fills up.
    server.holdAfter = 120000;
    final disk = FullDisk(50000);
    final owner = gpu();
    final done = disk.run(owner.download);
    await server.holding.future;
    while (disk.room > 0 || disk.open > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    server.release();
    await done.timeout(
      const Duration(seconds: 10),
      onTimeout: () => fail('still ${owner.state}'),
    );
    final failed = owner.state as GpuFailed;
    expect(failed.reason, contains('full'));
    expect(failed.partial, 50000);
    expect(await part().length(), 50000);
    expect(disk.open, 0, reason: 'the file is closed');
    expect(owner.busy, isFalse);

    disk.room = 1 << 30;
    await disk.run(owner.download);
    expect(owner.state, isA<GpuInstalled>());
    expect(server.seen.last, (path: '/bundle.zip', from: 50000));
  });

  test('a server that answers a resume with the whole file starts the file '
      'again, not a mix of both', () async {
    server.cutAfter = 60000;
    final owner = gpu();
    await owner.download();
    expect(owner.state, isA<GpuFailed>());
    server.ignoreRanges = true;
    await owner.download();
    expect(owner.state, isA<GpuInstalled>());
    expect(server.seen.last, (path: '/bundle.zip', from: 60000));
  });

  test('cancel stops the download at once and keeps what came', () async {
    server.holdAfter = 80000;
    final owner = gpu();
    final done = owner.download();
    await server.holding.future;
    // Wait for the bytes sent so far to be on the disk side of the client.
    while (owner.state is! GpuDownloading ||
        (owner.state as GpuDownloading).received < 80000) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(owner.busy, isTrue);
    owner.cancel();
    await done.timeout(const Duration(seconds: 10));
    final state = owner.state as GpuAbsent;
    expect(state.partial, 80000);
    expect(owner.busy, isFalse);
    server.release();

    // Resume carries on from the byte it stopped at.
    await owner.download();
    expect(owner.state, isA<GpuInstalled>());
    expect(server.seen.last, (path: '/bundle.zip', from: 80000));
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('cancel does nothing when no download runs', () async {
    final owner = gpu();
    owner.cancel();
    await owner.download();
    expect(owner.state, isA<GpuInstalled>());
  });

  test(
    'discarding an unfinished download starts the next from nothing',
    () async {
      server.cutAfter = 60000;
      final owner = gpu();
      await owner.download();
      expect(await part().exists(), isTrue);
      await owner.discard();
      expect((owner.state as GpuAbsent).partial, 0);
      expect(await part().exists(), isFalse);
      await owner.download();
      expect(owner.state, isA<GpuInstalled>());
      expect(server.seen.last, (path: '/bundle.zip', from: null));
    },
  );

  test('removing deletes the build and everything beside it', () async {
    final owner = gpu();
    await owner.download();
    // What a first start leaves next to the build.
    File(p.join(root.path, _folder, 'model.plan')).writeAsStringSync('plan');
    await owner.remove();
    expect((owner.state as GpuAbsent).partial, 0);
    expect(owner.launcher, isNull);
    expect(await root.exists(), isFalse);
    await owner.refresh();
    expect(owner.state, isA<GpuAbsent>());
    // Removing what is not there is nothing.
    await owner.remove();
    expect(owner.state, isA<GpuAbsent>());
  });

  test('a server that says no is said with its status', () async {
    server.status = 404;
    final owner = gpu();
    await owner.download();
    expect((owner.state as GpuFailed).reason, 'The server answered HTTP 404.');
    expect(owner.launcher, isNull);
  });

  test('a server that is not there is an interrupted download', () async {
    final url = server.url;
    await server.close();
    final owner = gpu(url: url);
    await owner.download();
    expect(
      (owner.state as GpuFailed).reason,
      'The download was interrupted. Resume to carry on.',
    );
  });

  test(
    'a redirect is followed, and a resume\'s range goes where it leads',
    () async {
      server.cutAfter = 60000;
      final owner = gpu(url: server.redirecting);
      await owner.download();
      expect(owner.state, isA<GpuFailed>());
      await owner.download();
      expect(owner.state, isA<GpuInstalled>());
      expect(server.seen, [
        (path: '/latest', from: null),
        (path: '/bundle.zip', from: null),
        (path: '/latest', from: 60000),
        (path: '/bundle.zip', from: 60000),
      ]);
    },
  );

  test('more bytes than published is refused', () async {
    final owner = gpu(bytes: zip.length - 10);
    await owner.download();
    expect(
      (owner.state as GpuFailed).reason,
      'The download is larger than published.',
    );
    expect(owner.launcher, isNull);
  });

  test('fewer bytes than published says where it stopped', () async {
    final owner = gpu(bytes: zip.length + 1000000);
    await owner.download();
    expect(
      (owner.state as GpuFailed).reason,
      startsWith('The download stopped at 0 MB of 1 MB'),
    );
  });

  test('a part longer than the file is thrown away, not resumed', () async {
    await root.create(recursive: true);
    await part().writeAsBytes(Uint8List(zip.length + 5));
    final owner = gpu();
    await owner.download();
    expect(owner.state, isA<GpuInstalled>());
    expect(server.seen.single.from, isNull);
  });

  test(
    'a whole part that was never checked is checked, not fetched again',
    () async {
      await root.create(recursive: true);
      await part().writeAsBytes(zip);
      final owner = gpu();
      await owner.download();
      expect(owner.state, isA<GpuInstalled>());
      expect(server.seen, isEmpty);
    },
  );

  test('a zip without the launcher installs nothing and says what is '
      'missing', () async {
    zip = bundleZip(withLauncher: false);
    server.payload = zip;
    final owner = gpu();
    await owner.download();
    expect(
      (owner.state as GpuFailed).reason,
      'The download does not hold hivemind.',
    );
    expect(await Directory(p.join(root.path, _folder)).exists(), isFalse);
    expect(await Directory(p.join(root.path, 'staging')).exists(), isFalse);
    expect(owner.launcher, isNull);
  });

  test('a size is said in the unit that fits', () {
    expect(gigabytes(2021044100), '2.0 GB');
    expect(gigabytes(1906369380), '1.9 GB');
    expect(gigabytes(512000000), '512 MB');
  });

  test('the bundles are the release\'s own, pinned by SHA-256 and size', () {
    for (final bundle in [linuxGpuBundle, windowsGpuBundle]) {
      expect(
        bundle.url,
        startsWith(
          'https://github.com/aminwoo/hivemind/releases/download/v3.0.3/',
        ),
      );
      expect(bundle.url, endsWith('${bundle.folder}.zip'));
      expect(bundle.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(bundle.bytes, greaterThan(1500000000));
    }
    expect(linuxGpuBundle.launcher, 'hivemind');
    expect(windowsGpuBundle.launcher, r'bin\hivemind.exe');
  });
}
