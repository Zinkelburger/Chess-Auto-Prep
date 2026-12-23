import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../chess/pgn/reading_place.dart';
import 'moved_documents.dart';

const _prefix = 'pgn_viewer.session:';

abstract interface class ViewerPlaces {
  Future<ReadingPlace?> load(String path);
  Future<void> save(String path, ReadingPlace place);
}

/// Shares the existing reading-session key and schema. Writes and reads are
/// serialized, and plugin caches are refreshed before reading disk evidence.
final class PreferencesViewerPlaces implements ViewerPlaces {
  PreferencesViewerPlaces({
    this.preferences = SharedPreferences.getInstance,
    this.documents,
  });
  final Future<SharedPreferences> Function() preferences;

  /// The present Documents folder: a place kept for a file while it was
  /// under an earlier one is still that file's.
  final Directory? documents;
  Future<void> _tail = Future.value();
  Future<T> _turn<T>(Future<T> Function(SharedPreferences) action) {
    final result = _tail.then((_) async {
      final prefs = await preferences();
      await prefs.reload();
      return action(prefs);
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<ReadingPlace?> load(String path) => _turn(
    (prefs) async => ReadingPlace.decode(
      prefs.getString('$_prefix$path') ?? await _beforeMove(prefs, path),
    ),
  );

  Future<String?> _beforeMove(SharedPreferences prefs, String path) async {
    final documents = this.documents;
    if (documents == null) return null;
    final moved = MovedDocuments(documents);
    final kept = [
      for (final key in prefs.getKeys())
        if (key.startsWith(_prefix) && nameOf(key) == nameOf(path))
          key.substring(_prefix.length),
    ]..sort();
    await moved.look(kept);
    for (final old in kept) {
      if (moved.here(old) case final here? when p.equals(here, path)) {
        return prefs.getString('$_prefix$old');
      }
    }
    return null;
  }

  @override
  Future<void> save(String path, ReadingPlace place) => _turn((prefs) async {
    if (!await prefs.setString('$_prefix$path', jsonEncode(place.json))) {
      throw StateError('The reading position was not saved.');
    }
  });
}
