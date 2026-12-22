import 'dart:convert';

import 'package:flutter/services.dart';

/// Loads the app's own fonts, so what fits here is what fits in the app: the
/// test font draws every letter as wide as it is tall.
Future<void> loadAppFonts() async {
  final families =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final family in families.cast<Map<String, Object?>>()) {
    final loader = FontLoader(family['family']! as String);
    for (final font
        in (family['fonts']! as List).cast<Map<String, Object?>>()) {
      loader.addFont(rootBundle.load(font['asset']! as String));
    }
    await loader.load();
  }
}
