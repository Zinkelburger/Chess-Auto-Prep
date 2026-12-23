import 'dart:convert';

import 'moved_documents.dart';
import 'settings.dart';

/// [settings] with every path in them where [moved] finds it now, so the
/// place last worked at, the open tabs, the trainer's repertoire, its pauses and the layouts
/// chosen for a file outlive a Documents folder that moved. A path that is
/// not found again stays as it is.
Settings settingsHere(Settings settings, MovedDocuments moved) {
  final training = settings.training;
  final layouts = settings.workspaceLayouts;
  final path = settings.lastPlace?.path;
  return settings.copyWith(
    lastPlace: path == null
        ? null
        : settings.lastPlace!.at(moved.current(path)),
    openTabs: [
      for (final tab in settings.openTabs)
        if (tab.path case final path?) tab.at(moved.current(path)) else tab,
    ],
    training: training.copyWith(
      repertoirePath: moved.current(training.repertoirePath),
      pausedScopes: Set.unmodifiable({
        for (final scope in training.pausedScopes) _keyHere(scope, moved),
      }),
    ),
    workspaceLayouts: {
      // A layout chosen since the move is the one to keep.
      for (final MapEntry(:key, :value) in layouts.entries)
        if (_keyHere(key, moved) case final now
            when now == key || !layouts.containsKey(now))
          now: value,
    },
  );
}

/// A settings key that is a path, or a JSON list holding one, with the path
/// where it is now.
String _keyHere(String key, MovedDocuments moved) {
  if (!key.startsWith('[')) return moved.current(key);
  try {
    if (jsonDecode(key) case final List<Object?> parts) {
      return jsonEncode([
        for (final part in parts) part is String ? moved.current(part) : part,
      ]);
    }
  } on FormatException {
    // Not a key this app writes: kept as it is.
  }
  return key;
}
