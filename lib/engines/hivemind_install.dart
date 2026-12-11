import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../diagnostics/log.dart';

/// How to start one Hivemind process: the executable, the folder it runs
/// in, and whether it is a GPU build, whose first start may take minutes.
typedef HivemindLaunch = ({String executable, String directory, bool gpu});

sealed class HivemindLocation {
  const HivemindLocation();
}

final class HivemindReady extends HivemindLocation {
  const HivemindReady(this.launch);

  final HivemindLaunch launch;
}

final class HivemindMissing extends HivemindLocation {
  const HivemindMissing(this.reason);

  /// A sentence for the user.
  final String reason;
}

/// Puts the bundled Hivemind 3, the bughouse engine, where it can run: one
/// executable with its network, ONNX Runtime and licence texts built in,
/// shipped gzipped under `assets/bughouse/` beside a `manifest.json` of the
/// extracted file's size and SHA-256.
///
/// The file is checked against the manifest before every launch, not only
/// the first: a file cut short by a killed install, or damaged on the disk,
/// keeps its name and would otherwise be trusted for ever. A file that does
/// not match is written again from the asset, under a temporary name and
/// checked before it replaces anything.
///
/// The folder held HypeBeast and, before it, the first Hivemind: what they
/// left is removed on install, by exact names.
///
/// Hivemind is MIT; the executable also contains Fairy-Stockfish (GPL-3.0
/// or later) and ONNX Runtime (MIT). The notice is bundled at
/// `assets/licenses/HIVEMIND_LICENSE.txt`.
final class HivemindInstall {
  HivemindInstall({
    required this.supportDirectory,
    required this.readAsset,
    this.glibc = installedGlibc,
  });

  final Directory supportDirectory;

  /// Reads a bundled asset, or null when the build has none by that name.
  final Future<Uint8List?> Function(String asset) readAsset;

  /// The C library's version on Linux, or null where it cannot be told.
  final Future<(int, int)?> Function() glibc;

  /// The oldest glibc the bundled Linux build runs on: it is built against
  /// this version (the fork's portable build, `tools/fetch_assets.py`).
  static const minGlibc = (2, 28);

  /// The name the engine is installed under.
  static String get installedName {
    if (Platform.isWindows) return 'hivemind3-windows.exe';
    if (Platform.isMacOS) return 'hivemind3-macos';
    return 'hivemind3-linux';
  }

  /// What the engines this folder held before left in it: HypeBeast and its
  /// net, and the first Hivemind with its runtime libraries.
  static const formerFiles = {
    'hypebeast-linux',
    'hypebeast-macos',
    'hypebeast-windows.exe',
    'bughouse-cd8cceab93fe.nnue',
    'hivemind-linux',
    'hivemind-macos',
    'hivemind-windows.exe',
    'hivemind.onnx',
    'libonnxruntime.so.1',
    'libonnxruntime.dylib',
    'hivemind_ort.dll',
    'msvcp140.dll',
    'msvcp140_1.dll',
    'msvcp140_2.dll',
    'msvcp140_atomic_wait.dll',
    'msvcp140_codecvt_ids.dll',
    'vcruntime140.dll',
    'vcruntime140_1.dll',
    'concrt140.dll',
  };

  /// The look, and install if needed, in flight for each support folder.
  ///
  /// Every launch makes its own [HivemindInstall], and two launches during
  /// a first install would write one partial file, one renaming it into
  /// place while the other was still writing it. A launch that finds one in
  /// flight shares its answer; another process names its partial files
  /// after its own [pid].
  static final _locating = <String, Future<HivemindLocation>>{};

  Future<HivemindLocation> locate() {
    final key = p.normalize(p.absolute(supportDirectory.path));
    // `remove` hands back this same future, which the callback must not
    // return: `whenComplete` would wait for it and never finish.
    return _locating[key] ??= _locate().whenComplete(
      () => _locating.remove(key)?.ignore(),
    );
  }

  /// Why the built-in build cannot run here, or null; nothing is installed.
  Future<String?> problem() async =>
      await _tooOld() ??
      (await readAsset('$_assets/manifest.json') == null ? _noBuild : null);

  static const _noBuild =
      'This build has no Hivemind. Choose another Hivemind executable in '
      'Settings ▸ Bughouse.';

  Future<HivemindLocation> _locate() async {
    if (await _tooOld() case final problem?) return HivemindMissing(problem);
    final bytes = await readAsset('$_assets/manifest.json');
    if (bytes == null) return const HivemindMissing(_noBuild);
    final want = _readManifest(bytes, installedName);
    if (want == null) {
      log.e('read $_assets/manifest.json', 'no size or SHA-256 for Hivemind');
      return const HivemindMissing(
        'Hivemind’s manifest is damaged; reinstall the app.',
      );
    }
    final folder = Directory(p.join(supportDirectory.path, 'bughouse'));
    try {
      final problem = await _install(folder, want);
      if (problem != null) {
        log.e('install Hivemind', problem);
        return HivemindMissing(problem);
      }
    } on Object catch (error) {
      log.e('install Hivemind', error);
      return const HivemindMissing('Could not install Hivemind.');
    }
    return HivemindReady((
      executable: p.join(folder.path, installedName),
      directory: folder.path,
      gpu: false,
    ));
  }

  /// Why the bundled Linux build cannot run here, or null: a glibc older
  /// than it was built against, said in words before a start fails with a
  /// loader message.
  Future<String?> _tooOld() async {
    if (!Platform.isLinux) return null;
    final found = await glibc();
    if (found == null) return null;
    final (major, minor) = found;
    final (needMajor, needMinor) = minGlibc;
    if (major > needMajor || major == needMajor && minor >= needMinor) {
      return null;
    }
    return 'The built-in Hivemind needs glibc $needMajor.$needMinor or newer; '
        'this system has $major.$minor. Choose another Hivemind executable '
        'in Settings ▸ Bughouse.';
  }

  /// The engine in [folder] as [want] promises it; answers the problem, or
  /// null.
  Future<String?> _install(Directory folder, _Integrity want) async {
    await folder.create(recursive: true);
    await _sweep(folder);
    final target = p.join(folder.path, installedName);
    if (!await _matches(File(target), want)) {
      final asset = await readAsset('$_assets/$installedName.gz');
      if (asset == null) return 'This build is missing $installedName.';
      log.i('install $installedName into ${folder.path}');
      final problem = await _unpackElsewhere(asset, want, target);
      if (problem != null) return problem;
    }
    if (Platform.isWindows) return null;
    final chmod = await Process.run('chmod', ['+x', target]);
    if (chmod.exitCode != 0) {
      return 'Could not make $target runnable: ${chmod.stderr}';
    }
    return null;
  }

  /// Removes what former engines left ([formerFiles]) and a half-written
  /// `.part` an install that was killed left behind: one an hour old is no
  /// install still running. A sweep that fails never fails the install.
  Future<void> _sweep(Directory folder) async {
    final stale = DateTime.now().subtract(const Duration(hours: 1));
    try {
      await for (final entry in folder.list()) {
        if (entry is! File) continue;
        final name = p.basename(entry.path);
        if (formerFiles.contains(name.toLowerCase())) {
          await _remove(entry);
        } else if (name.endsWith('.part')) {
          await removeStaleLeftover(entry, stale);
        }
      }
    } on FileSystemException catch (error) {
      log.w('sweep ${folder.path}', error);
    }
  }
}

/// This system's glibc version from `getconf GNU_LIBC_VERSION`
/// (`glibc 2.39`); null off Linux, on another C library, or when it cannot
/// be asked.
Future<(int, int)?> installedGlibc() async {
  if (!Platform.isLinux) return null;
  try {
    final result = await Process.run('getconf', ['GNU_LIBC_VERSION']);
    if (result.exitCode != 0) return null;
    return parseGlibcVersion('${result.stdout}');
  } on Object catch (error) {
    log.w('ask the glibc version', error);
    return null;
  }
}

/// `glibc 2.39` as (2, 39); null when [text] is not that.
(int, int)? parseGlibcVersion(String text) {
  final match = RegExp(r'glibc\s+(\d+)\.(\d+)').firstMatch(text);
  if (match == null) return null;
  return (int.parse(match[1]!), int.parse(match[2]!));
}

Future<void> _remove(File file) async {
  try {
    await file.delete();
    log.i('remove ${file.path}, left by a former bughouse engine');
  } on FileSystemException catch (error) {
    log.w('remove ${file.path}', error);
  }
}

/// Whether [file] is there with the size and hash promised. Hashed on its
/// own isolate and read in chunks: this runs before every launch.
Future<bool> _matches(File file, _Integrity want) {
  final path = file.path;
  return Isolate.run(() async {
    final found = File(path);
    if (!found.existsSync() || found.lengthSync() != want.bytes) return false;
    final digest = await sha256.bind(found.openRead()).first;
    return digest.toString() == want.sha256;
  });
}

/// [_unpack] on another isolate. Top level, so the closure sent carries
/// only these values, never the installer.
Future<String?> _unpackElsewhere(
  Uint8List compressed,
  _Integrity want,
  String target,
) => Isolate.run(() => _unpack(compressed, want, target));

/// Inflates [compressed] and checks it before it replaces [target].
/// Answers the problem, or null. Named after this process, so two apps
/// installing at once never rename each other's half-written file into
/// place.
String? _unpack(Uint8List compressed, _Integrity want, String target) {
  final payload = gzip.decode(compressed);
  final digest = sha256.convert(payload).toString();
  if (payload.length != want.bytes || digest != want.sha256) {
    return 'The bundled ${p.basename(target)} does not match its manifest.';
  }
  final partial = File('$target.$pid.part');
  try {
    partial.writeAsBytesSync(payload, flush: true);
    partial.renameSync(target);
  } finally {
    if (partial.existsSync()) partial.deleteSync();
  }
  return null;
}

typedef _Integrity = ({int bytes, String sha256});

/// The record for [name] in the manifest [bytes], or null when it is
/// missing or malformed.
_Integrity? _readManifest(Uint8List bytes, String name) {
  final Object? raw;
  try {
    raw = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    return null;
  }
  if (raw is! Map<String, Object?>) return null;
  final record = raw[name];
  if (record is! Map<String, Object?>) return null;
  final (size, sha) = (record['bytes'], record['sha256']);
  if (size is! int || size <= 0 || sha is! String) return null;
  if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha)) return null;
  return (bytes: size, sha256: sha.toLowerCase());
}

const _assets = 'assets/bughouse';

/// Deletes [entry] when it was last written before [stale]. Another copy
/// of the app may rename its own `.part` into place at any moment, so a
/// file gone before it is looked at is skipped, not an error.
Future<void> removeStaleLeftover(File entry, DateTime stale) async {
  try {
    if ((await entry.lastModified()).isAfter(stale)) return;
    await entry.delete();
  } on FileSystemException catch (error) {
    log.w('remove ${entry.path}', error);
  }
}
