import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart' show extractFileToDisk;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../diagnostics/log.dart';

/// One of Hivemind's NVIDIA (TensorRT) bundles as its release publishes
/// it: where it is, its SHA-256 and size, the folder the zip holds and the
/// executable in it to start.
typedef GpuBundle = ({
  String url,
  String sha256,
  int bytes,
  String folder,
  String launcher,
});

/// The release the bundles are pinned to, the same tag as the built-in
/// engine (`tools/fetch_assets.py`).
const _release = 'https://github.com/aminwoo/hivemind/releases/download/v3.0.3';

/// The Linux bundle starts through its `hivemind` script, which finds the
/// driver with `nvidia-smi` and the bundled libraries beside it; the
/// Windows one finds its model and DLLs from `bin\hivemind.exe` itself.
const linuxGpuBundle = (
  url: '$_release/hivemind-v3.0.3-linux-x86_64-tensorrt.zip',
  sha256: 'e41d6a5f8e68d0e91fac2138cb6c61e7de3d2a74e0dea1c3ca304886eeecdd8e',
  bytes: 2021044100,
  folder: 'hivemind-v3.0.3-linux-x86_64-tensorrt',
  launcher: 'hivemind',
);

const windowsGpuBundle = (
  url: '$_release/hivemind-v3.0.3-windows-x86_64-tensorrt.zip',
  sha256: 'a37555db50306f7c627f7b87b762cafbd02652b421c10ec8e004b7d15fdf3155',
  bytes: 1906369380,
  folder: 'hivemind-v3.0.3-windows-x86_64-tensorrt',
  launcher: r'bin\hivemind.exe',
);

/// The bundle for this machine; null on macOS, which has none (its
/// built-in build uses Core ML).
GpuBundle? gpuBundleHere() {
  if (Platform.isLinux) return linuxGpuBundle;
  if (Platform.isWindows) return windowsGpuBundle;
  return null;
}

/// Where the NVIDIA build stands on this machine.
sealed class GpuState {
  const GpuState();
}

/// Not installed; [partial] bytes of an unfinished download are kept for
/// a resume.
final class GpuAbsent extends GpuState {
  const GpuAbsent({this.partial = 0});

  final int partial;
}

final class GpuDownloading extends GpuState {
  const GpuDownloading(this.received, this.total);

  final int received;
  final int total;
}

/// The whole download is checked against its SHA-256.
final class GpuChecking extends GpuState {
  const GpuChecking();
}

final class GpuExtracting extends GpuState {
  const GpuExtracting();
}

final class GpuInstalled extends GpuState {
  const GpuInstalled(this.launcher);

  /// The executable to start, in the folder it runs from.
  final String launcher;
}

/// The last attempt failed; [partial] bytes are kept when a resume can
/// carry on from them.
final class GpuFailed extends GpuState {
  const GpuFailed(this.reason, {this.partial = 0});

  /// A sentence for the user.
  final String reason;
  final int partial;
}

/// Hivemind's NVIDIA build, downloaded only when the user asks: about
/// 2 GB, so never bundled. The download goes to a `.part` file a later
/// attempt resumes with an HTTP range; a server that answers the whole file
/// instead starts it again from nothing. The finished file is checked
/// against the pinned SHA-256 — one that does not match is deleted — then
/// unzipped beside it into a staging folder that is renamed into place, and
/// a marker written last says the install is whole. Removing deletes all of
/// it, the TensorRT plan its first start builds included.
///
/// Everything lives under [root], `<support>/bughouse/gpu`.
final class HivemindGpu extends ChangeNotifier {
  HivemindGpu({
    required this.root,
    required this.bundle,
    HttpClient Function()? client,
    this.progressEvery = const Duration(milliseconds: 200),
  }) : _client = client ?? HttpClient.new;

  final Directory root;
  final GpuBundle bundle;
  final HttpClient Function() _client;

  /// How often download progress is told; every chunk would be thousands
  /// of rebuilds a second.
  final Duration progressEvery;

  GpuState _state = const GpuAbsent();
  GpuState get state => _state;

  bool _cancelled = false;
  HttpClient? _fetching;
  bool _disposed = false;

  bool get busy =>
      _state is GpuDownloading ||
      _state is GpuChecking ||
      _state is GpuExtracting;

  /// The executable to start when the build is installed; null otherwise.
  String? get launcher => switch (_state) {
    GpuInstalled(:final launcher) => launcher,
    _ => null,
  };

  File get _part => File(p.join(root.path, 'download.zip.part'));
  File get _zip => File(p.join(root.path, 'download.zip'));
  File get _marker => File(p.join(root.path, 'installed.json'));
  Directory get _staging => Directory(p.join(root.path, 'staging'));
  Directory get _installed => Directory(p.join(root.path, bundle.folder));
  String get _launcherPath =>
      p.joinAll([_installed.path, ...bundle.launcher.split(RegExp(r'[\\/]'))]);

  /// Reads where things stand from the disk: whole install, part of a
  /// download, or nothing.
  Future<void> refresh() async {
    if (busy) return;
    _set(await _onDisk());
  }

  Future<GpuState> _onDisk() async {
    try {
      if (await _marker.exists() && await File(_launcherPath).exists()) {
        final record = jsonDecode(await _marker.readAsString());
        if (record is Map && record['sha256'] == bundle.sha256) {
          return GpuInstalled(_launcherPath);
        }
      }
      return GpuAbsent(partial: await _partial());
    } on Object catch (error) {
      log.w('read the NVIDIA build at ${root.path}', error);
      return const GpuAbsent();
    }
  }

  Future<int> _partial() async {
    if (await _zip.exists()) return bundle.bytes;
    return await _part.exists() ? await _part.length() : 0;
  }

  /// Downloads, resuming a part already there, checks, and installs.
  Future<void> download() async {
    if (busy) return;
    _cancelled = false;
    try {
      await root.create(recursive: true);
      // A checked zip whose unzip was interrupted is checked again.
      if (await _zip.exists()) await _zip.rename(_part.path);
      var have = await _part.exists() ? await _part.length() : 0;
      if (have > bundle.bytes) {
        await _part.delete();
        have = 0;
      }
      _set(GpuDownloading(have, bundle.bytes));
      if (have < bundle.bytes) await _fetch(have);
      if (_cancelled) return _set(GpuAbsent(partial: await _partial()));
      _set(const GpuChecking());
      if (await _sha256Elsewhere(_part.path) != bundle.sha256) {
        await _part.delete();
        log.e('check the NVIDIA build', 'SHA-256 does not match the pin');
        return _set(
          const GpuFailed(
            'The download did not match its published SHA-256 and was '
            'deleted. Download it again.',
          ),
        );
      }
      _set(const GpuExtracting());
      await _install();
      _set(GpuInstalled(_launcherPath));
    } on Object catch (error) {
      final partial = await _partial().catchError((Object _) => 0);
      if (_cancelled) return _set(GpuAbsent(partial: partial));
      log.e('download the NVIDIA build', error);
      _set(GpuFailed(_say(error), partial: partial));
    }
  }

  /// One request from byte [have] on, following redirects by hand so the
  /// range goes to wherever the file is served from.
  Future<void> _fetch(int have) async {
    final client = _fetching = _client();
    try {
      final response = await _get(client, Uri.parse(bundle.url), have);
      final status = response.statusCode;
      if (status == HttpStatus.requestedRangeNotSatisfiable) {
        await response.drain<void>();
        // The part is the whole file already, or something else: start over.
        if (have != bundle.bytes) await _part.delete();
        throw const _Failure('The server refused to resume; try again.');
      }
      final resumes =
          status == HttpStatus.partialContent && _rangeStart(response) == have;
      if (!resumes && status != HttpStatus.ok) {
        await response.drain<void>();
        throw _Failure('The server answered HTTP $status.');
      }
      await _write(response, resumes ? have : 0);
    } finally {
      _fetching = null;
      client.close(force: true);
    }
  }

  Future<HttpClientResponse> _get(HttpClient client, Uri url, int have) async {
    for (var hops = 0; ; hops++) {
      final request = await client.getUrl(url);
      request.followRedirects = false;
      if (have > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
      }
      if (_cancelled) request.abort();
      final response = await request.close();
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (!response.isRedirect || location == null) return response;
      await response.drain<void>();
      if (hops >= 5) throw const _Failure('The download redirected too often.');
      url = url.resolve(location);
    }
  }

  static int? _rangeStart(HttpClientResponse response) {
    final range = response.headers.value(HttpHeaders.contentRangeHeader);
    final match = RegExp(r'bytes (\d+)-').firstMatch(range ?? '');
    return match == null ? null : int.parse(match[1]!);
  }

  /// [response]'s body onto the part from byte [from]: appended, or the
  /// part written afresh when [from] is 0.
  Future<void> _write(HttpClientResponse response, int from) async {
    final sink = _part.openWrite(
      mode: from > 0 ? FileMode.append : FileMode.write,
    );
    var received = from;
    final told = Stopwatch()..start();
    try {
      await for (final chunk in response) {
        received += chunk.length;
        if (received > bundle.bytes) {
          throw const _Failure('The download is larger than published.');
        }
        sink.add(chunk);
        if (told.elapsed >= progressEvery) {
          told.reset();
          _set(GpuDownloading(received, bundle.bytes));
        }
      }
    } finally {
      await sink.flush();
      await sink.close();
    }
    if (_cancelled) return;
    _set(GpuDownloading(received, bundle.bytes));
    if (received < bundle.bytes) {
      throw _Failure(
        'The download stopped at ${gigabytes(received)} of '
        '${gigabytes(bundle.bytes)}.',
      );
    }
  }

  /// The checked zip unzipped into staging, renamed into place, then the
  /// marker. A failure puts the zip back as the part, to be checked and
  /// unzipped again without downloading.
  Future<void> _install() async {
    await _part.rename(_zip.path);
    try {
      if (await _staging.exists()) await _staging.delete(recursive: true);
      await _unzipElsewhere(_zip.path, _staging.path);
      final top = Directory(p.join(_staging.path, bundle.folder));
      final launcher = p.joinAll([
        top.path,
        ...bundle.launcher.split(RegExp(r'[\\/]')),
      ]);
      if (!await File(launcher).exists()) {
        throw _Failure('The download does not hold ${bundle.launcher}.');
      }
      if (await _installed.exists()) await _installed.delete(recursive: true);
      await top.rename(_installed.path);
      await _staging.delete(recursive: true);
      if (!Platform.isWindows) {
        await Process.run('chmod', ['+x', _launcherPath]);
      }
      await _marker.writeAsString(
        jsonEncode({'sha256': bundle.sha256, 'url': bundle.url}),
        flush: true,
      );
      await _zip.delete();
    } on Object {
      if (await _staging.exists()) await _staging.delete(recursive: true);
      if (await _zip.exists()) await _zip.rename(_part.path);
      rethrow;
    }
  }

  /// Stops a download; what came is kept for a resume. Closing the client
  /// ends the request wherever it is: connecting, waiting for an answer, or
  /// part-way through the body, where aborting the request no longer does
  /// anything.
  void cancel() {
    if (_state is! GpuDownloading) return;
    _cancelled = true;
    _fetching?.close(force: true);
  }

  /// Deletes an unfinished download, so the next starts clean.
  Future<void> discard() async {
    if (busy) return;
    for (final file in [_part, _zip]) {
      if (await file.exists()) await file.delete();
    }
    _set(const GpuAbsent());
  }

  /// Deletes the build, its TensorRT plan and any unfinished download.
  Future<void> remove() async {
    if (busy) return;
    try {
      if (await root.exists()) await root.delete(recursive: true);
      _set(const GpuAbsent());
    } on FileSystemException catch (error) {
      log.e('remove the NVIDIA build', error);
      _set(GpuFailed('Could not remove ${root.path}: ${error.message}'));
    }
  }

  void _set(GpuState state) {
    if (_disposed) return;
    _state = state;
    notifyListeners();
  }

  static String _say(Object error) => switch (error) {
    _Failure(:final reason) => reason,
    SocketException() ||
    HttpException() ||
    TlsException() => 'The download was interrupted. Resume to carry on.',
    FileSystemException(:final message, :final path) =>
      'Could not write ${path ?? 'the download'}: $message.',
    _ => 'The download failed: $error',
  };

  @override
  void dispose() {
    _disposed = true;
    _cancelled = true;
    _fetching?.close(force: true);
    super.dispose();
  }
}

final class _Failure implements Exception {
  const _Failure(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

/// `1.9 GB`, `512 MB`: a size as the settings show it.
String gigabytes(int bytes) => bytes >= 1000000000
    ? '${(bytes / 1e9).toStringAsFixed(1)} GB'
    : '${(bytes / 1e6).round()} MB';

/// The SHA-256 of the file at [path], read in chunks on another isolate.
Future<String> _sha256Elsewhere(String path) => Isolate.run(
  () async => (await sha256.bind(File(path).openRead()).first).toString(),
);

/// Unzips [zip] into [folder] on another isolate: the unzip is synchronous
/// inside and runs for a minute over 2 GB. Symbolic links in the zip are
/// kept, and none may lead outside [folder].
Future<void> _unzipElsewhere(String zip, String folder) => Isolate.run(
  () => extractFileToDisk(zip, folder, maxSize: 8 * 1000 * 1000 * 1000),
);
