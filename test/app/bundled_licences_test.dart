import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/app/bundled_licences.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers from [texts], and fails for any other asset.
final class _Bundle extends CachingAssetBundle {
  _Bundle(this.texts);

  final Map<String, String> texts;

  @override
  Future<ByteData> load(String key) async {
    final text = texts[key];
    if (text == null) throw FlutterError('no asset $key');
    return ByteData.sublistView(Uint8List.fromList(text.codeUnits));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every bundled licence is a file the release carries', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final (:name, :asset) in bundledLicences) {
      expect(File(asset).existsSync(), isTrue, reason: '$name: $asset');
      final listed =
          pubspec.contains('- $asset\n') ||
          pubspec.contains(
            '- ${asset.substring(0, asset.lastIndexOf('/') + 1)}\n',
          );
      expect(listed, isTrue, reason: '$asset is not a pubspec asset');
    }
  });

  test('the Hivemind notice names the source of each release the app '
      'fetches', () {
    // tools/assets.lock.json pins every bughouse executable to a release:
    // Hivemind's own for Windows and Apple silicon, the fork's portable
    // build for Linux and Intel Macs. The notice must point at the source
    // of each tag, so they move together.
    final lock =
        jsonDecode(File('tools/assets.lock.json').readAsStringSync())
            as Map<String, Object?>;
    final releases = {
      for (final MapEntry(:key, :value) in lock.entries)
        if (key.startsWith('bughouse-') &&
            value is Map<String, Object?> &&
            value['url'] is String)
          ?RegExp(
            r'github\.com/([^/]+/hivemind)/releases/download/([^/]+)/',
          ).firstMatch(value['url']! as String)?.groups([1, 2]).join('@'),
    };
    expect(releases, hasLength(2), reason: 'upstream and the fork: $releases');
    final notice = File(
      'assets/licenses/HIVEMIND_LICENSE.txt',
    ).readAsStringSync();
    final named = {
      for (final match in RegExp(
        r'github\.com/([^/]+/hivemind)/tree/(\S+)',
      ).allMatches(notice))
        '${match[1]}@${match[2]}',
    };
    expect(named, releases);
  });

  test('the Hivemind notice carries every licence its executable is under', () {
    final notice = File(
      'assets/licenses/HIVEMIND_LICENSE.txt',
    ).readAsStringSync();
    for (final part in [
      'Copyright (c) 2026 aminwoo',
      'twin-s-clock',
      'Fairy-Stockfish',
      'GNU GENERAL PUBLIC LICENSE',
      'Version 3, 29 June 2007',
      'Copyright (c) Microsoft Corporation',
      'ONNX Runtime third-party notices',
    ]) {
      expect(notice, contains(part));
    }
  });

  test('the DSC notice gives the attribution its licence asks for, says '
      'what was changed and carries the licence', () {
    final notice = File('assets/licenses/DSC_LICENSE.txt').readAsStringSync();
    for (final part in [
      'Albert W. Hamood / ChessDS',
      'https://chessds.com/',
      'Changes made:',
      '16-bit floats',
      'Creative Commons Attribution 4.0 International',
      'GNU General Public License, version 3 or',
    ]) {
      expect(notice, contains(part));
    }
  });

  test('the engines, the models and the fonts are all on the page', () {
    final names = bundledLicences.map((l) => l.name).join(' ');
    for (final part in [
      'Stockfish',
      'Hivemind 3',
      'Fairy-Stockfish',
      'Maia',
      'DSC',
      'Inter',
      'Source Code Pro',
    ]) {
      expect(names, contains(part));
    }
  });

  test(
    'a licence that cannot be read is left out and the rest still show',
    () async {
      LicenseRegistry.reset();
      addTearDown(LicenseRegistry.reset);
      final texts = {
        for (final (:name, :asset) in bundledLicences) asset: '$name terms',
      }..remove(bundledLicences.first.asset);
      registerBundledLicences(_Bundle(texts));
      final entries = await LicenseRegistry.licenses.toList();
      final packages = entries.expand((e) => e.packages).toList();
      expect(packages, isNot(contains(bundledLicences.first.name)));
      expect(
        packages,
        containsAll(texts.values.map((t) => t.replaceAll(' terms', ''))),
      );
    },
  );
}
