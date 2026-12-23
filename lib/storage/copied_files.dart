import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../diagnostics/log.dart';

/// Which copy in `pgn_collections` was made of which file, by what the file
/// held: a download opened again is the copy the user has been writing in,
/// not a bare second one beside it.
///
/// Kept in the preferences as a JSON object, digest to file name, the newest
/// last. It only saves a search: with none, or one that cannot be read, the
/// next opening makes a copy as the first did.
final class CopiedFiles {
  const CopiedFiles({this._preferences = SharedPreferences.getInstance});

  static const key = 'pgn_viewer_copies';

  /// How many copies are remembered; the oldest go first.
  static const limit = 500;

  final Future<SharedPreferences> Function() _preferences;

  /// The name of the copy made of the file whose content is [digest].
  Future<String?> copyOf(String digest) async => (await _read())[digest];

  /// [name] is now the copy of [digest], and of nothing it was before.
  Future<void> remember(String digest, String name) async {
    final copies = await _read()
      ..removeWhere((known, copy) => known == digest || copy == name);
    copies[digest] = name;
    try {
      final prefs = await _preferences();
      await prefs.setString(
        key,
        jsonEncode({
          for (final MapEntry(:key, :value) in copies.entries.skip(
            copies.length > limit ? copies.length - limit : 0,
          ))
            key: value,
        }),
      );
    } on Object catch (error) {
      log.w('remember the copy $name', error);
    }
  }

  Future<Map<String, String>> _read() async {
    try {
      final text = (await _preferences()).get(key);
      final saved = text is String ? jsonDecode(text) : null;
      return {
        if (saved is Map<String, Object?>)
          for (final MapEntry(:key, :value) in saved.entries)
            if (value is String && value.isNotEmpty) key: value,
      };
    } on Object catch (error) {
      log.w('read which files were copied', error);
      return {};
    }
  }
}
