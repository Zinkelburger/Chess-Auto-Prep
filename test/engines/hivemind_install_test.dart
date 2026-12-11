// The bundled Hivemind's install into the support folder: checked against
// its manifest before every launch, written again when it does not match,
// what former engines left swept away, and a glibc too old said in words.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chess_auto_prep/engines/hivemind_install.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

final _name = HivemindInstall.installedName;
const _contents = 'the engine, its network and its runtime in one file';

/// A build's bughouse assets: the engine as a few bytes, gzipped, with a
/// manifest of its size and hash.
final class Bundle {
  List<int>? engine = utf8.encode(_contents);
  final reads = <String>[];

  /// What the manifest says of the engine instead of the truth.
  Map<String, Object>? lie;
  bool withManifest = true;

  /// What the manifest asset holds instead of the manifest.
  List<int>? manifestBytes;

  String get manifest =>
      jsonEncode({_name: lie ?? record(engine ?? utf8.encode(_contents))});

  static Map<String, Object> record(List<int> bytes) => {
    'bytes': bytes.length,
    'sha256': sha256.convert(bytes).toString(),
  };

  Future<Uint8List?> read(String asset) async {
    reads.add(asset);
    if (asset == 'assets/bughouse/manifest.json') {
      if (!withManifest) return null;
      return Uint8List.fromList(manifestBytes ?? utf8.encode(manifest));
    }
    final bytes = engine;
    return asset == 'assets/bughouse/$_name.gz' && bytes != null
        ? Uint8List.fromList(gzip.encode(bytes))
        : null;
  }
}

void main() {
  late Directory support;
  late Bundle bundle;
  late HivemindInstall install;

  HivemindInstall installer({
    Directory? into,
    Future<(int, int)?> Function()? glibc,
  }) => HivemindInstall(
    supportDirectory: into ?? support,
    readAsset: bundle.read,
    glibc: glibc ?? () async => (2, 39),
  );

  setUp(() async {
    support = await Directory.systemTemp.createTemp('hivemind-install-');
    bundle = Bundle();
    install = installer();
  });

  tearDown(() => support.delete(recursive: true));

  File installed([String? name]) =>
      File(p.join(support.path, 'bughouse', name ?? _name));

  test(
    'installs the one file into bughouse/ and says how to start it',
    () async {
      final located = await install.locate() as HivemindReady;
      expect(located.launch.directory, p.join(support.path, 'bughouse'));
      expect(located.launch.executable, installed().path);
      expect(located.launch.gpu, isFalse);
      expect(await installed().readAsString(), _contents);
    },
  );

  test('two launches during the first install share one install', () async {
    final both = await Future.wait([install.locate(), installer().locate()]);
    expect(both, everyElement(isA<HivemindReady>()));
    expect(
      bundle.reads.where((asset) => asset.endsWith('.gz')),
      hasLength(1),
      reason: 'unpacked once',
    );
    final left = await Directory(
      p.join(support.path, 'bughouse'),
    ).list().map((entry) => p.basename(entry.path)).toList();
    expect(left, [_name]);
  });

  test('a sound install is checked, not written again', () async {
    await install.locate();
    bundle.reads.clear();
    expect(await install.locate(), isA<HivemindReady>());
    expect(bundle.reads, ['assets/bughouse/manifest.json']);
  });

  test('a damaged file of the same size is found and replaced', () async {
    await install.locate();
    await installed().writeAsBytes(List.filled(_contents.length, 0));
    expect(await install.locate(), isA<HivemindReady>());
    expect(await installed().readAsString(), _contents);
  });

  test('a file cut short is replaced', () async {
    await install.locate();
    await installed().writeAsString(_contents.substring(0, 10));
    expect(await install.locate(), isA<HivemindReady>());
    expect(await installed().readAsString(), _contents);
  });

  test('an asset that does not match its manifest replaces nothing', () async {
    bundle.lie = Bundle.record(utf8.encode('what the manifest promised'));
    final located = await install.locate() as HivemindMissing;
    expect(located.reason, 'The bundled $_name does not match its manifest.');
    expect(await installed().exists(), isFalse);
    final left = await Directory(
      p.join(support.path, 'bughouse'),
    ).list().toList();
    expect(left, isEmpty, reason: 'no half-written file either');
  });

  test(
    'a build without the engine says so, and where to choose another',
    () async {
      bundle.withManifest = false;
      const reason =
          'This build has no Hivemind. Choose another Hivemind executable in '
          'Settings ▸ Bughouse.';
      expect((await install.locate() as HivemindMissing).reason, reason);
      expect(await install.problem(), reason);
      expect(await installed().exists(), isFalse);
    },
  );

  test('a damaged manifest is said, not trusted', () async {
    for (final lie in <Map<String, Object>>[
      {'bytes': -1, 'sha256': 'nope'},
      {'bytes': 0, 'sha256': 'a' * 64},
      {'bytes': 5, 'sha256': 'a' * 63},
      {'bytes': '5', 'sha256': 'a' * 64},
    ]) {
      bundle.lie = lie;
      expect(
        (await install.locate() as HivemindMissing).reason,
        'Hivemind’s manifest is damaged; reinstall the app.',
        reason: '$lie',
      );
    }
    bundle
      ..lie = null
      ..manifestBytes = [0x7b, 0xff, 0xfe, 0x7d];
    expect(
      (await install.locate() as HivemindMissing).reason,
      contains('manifest is damaged'),
    );
    bundle.manifestBytes = utf8.encode('[]');
    expect(
      (await install.locate() as HivemindMissing).reason,
      contains('manifest is damaged'),
    );
  });

  test('a one-byte file is a file', () async {
    bundle.engine = [7];
    expect(await install.locate(), isA<HivemindReady>());
  });

  test(
    'a manifest with the engine but a build without its file names it',
    () async {
      bundle
        ..lie = Bundle.record(utf8.encode(_contents))
        ..engine = null;
      expect(
        (await install.locate() as HivemindMissing).reason,
        'This build is missing $_name.',
      );
    },
  );

  test('an hour-old install is kept; only a half-written copy left an hour '
      'ago is cleared', () async {
    await install.locate();
    final old = DateTime.now().subtract(const Duration(hours: 2));
    await installed().setLastModified(old);
    final stale = File('${installed().path}.123.part')
      ..writeAsStringSync('half');
    await stale.setLastModified(old);
    final fresh = installed('other.part')..writeAsStringSync('still going');
    bundle.reads.clear();
    expect(await install.locate(), isA<HivemindReady>());
    expect(bundle.reads, ['assets/bughouse/manifest.json']);
    expect(await installed().lastModified(), old);
    expect(await stale.exists(), isFalse);
    expect(await fresh.exists(), isTrue);
  });

  test(
    'what HypeBeast and the first Hivemind left is removed, by name alone',
    () async {
      final folder = Directory(p.join(support.path, 'bughouse'))
        ..createSync(recursive: true);
      final former = [
        'hypebeast-linux',
        'hypebeast-windows.exe',
        'bughouse-cd8cceab93fe.nnue',
        'hivemind-linux',
        'hivemind.onnx',
        'libonnxruntime.so.1',
        'hivemind_ort.dll',
        'MSVCP140.dll',
      ];
      for (final name in former) {
        File(p.join(folder.path, name)).writeAsStringSync('old');
      }
      final kept = File(p.join(folder.path, 'notes.txt'))
        ..writeAsStringSync('the user\'s');
      expect(await install.locate(), isA<HivemindReady>());
      for (final name in former) {
        expect(installed(name).existsSync(), isFalse, reason: name);
      }
      expect(kept.existsSync(), isTrue);
      expect(HivemindInstall.formerFiles, isNot(contains(_name)));
    },
  );

  test('the engine is made runnable off Windows', () async {
    final located = await install.locate() as HivemindReady;
    if (Platform.isWindows) return;
    final mode = (await File(located.launch.executable).stat()).mode;
    expect(mode & 0x40, isNot(0), reason: 'owner may execute');
  });

  test('installs into a support folder that is not there yet', () async {
    final deeper = installer(
      into: Directory(p.join(support.path, 'new', 'deeper')),
    );
    expect(await deeper.locate(), isA<HivemindReady>());
  });

  group('glibc', () {
    test('older than the build needs is said in words, and nothing is '
        'installed', () async {
      final old = installer(glibc: () async => (2, 27));
      const reason =
          'The built-in Hivemind needs glibc 2.28 or newer; this system has '
          '2.27. Choose another Hivemind executable in Settings ▸ Bughouse.';
      expect((await old.locate() as HivemindMissing).reason, reason);
      expect(await old.problem(), reason);
      expect(bundle.reads, isEmpty);
      expect(await installed().exists(), isFalse);
    }, skip: !Platform.isLinux);

    test('the oldest it runs on, a newer one, and one that cannot be told '
        'all install', () async {
      for (final found in <(int, int)?>[(2, 28), (2, 39), (3, 0), null]) {
        final here = installer(glibc: () async => found);
        expect(await here.locate(), isA<HivemindReady>(), reason: '$found');
        expect(await here.problem(), isNull, reason: '$found');
      }
    });

    test('its version is read from what getconf prints', () {
      expect(parseGlibcVersion('glibc 2.39\n'), (2, 39));
      expect(parseGlibcVersion('glibc 2.4'), (2, 4));
      expect(parseGlibcVersion('musl 1.2.4'), isNull);
      expect(parseGlibcVersion(''), isNull);
    });

    test('this system answers, or cannot be told', () async {
      final found = await installedGlibc();
      if (!Platform.isLinux) {
        expect(found, isNull);
      } else if (found != null) {
        expect(found.$1, greaterThanOrEqualTo(2));
      }
    });
  });

  test('a leftover another copy of the app renamed away is skipped', () async {
    final gone = File(p.join(support.path, '$_name.123.part'));
    await expectLater(removeStaleLeftover(gone, DateTime.now()), completes);
    final old = File(p.join(support.path, '$_name.456.part'));
    await old.writeAsString('half');
    await old.setLastModified(DateTime(2020));
    await removeStaleLeftover(old, DateTime.now());
    expect(await old.exists(), isFalse);
  });
}
