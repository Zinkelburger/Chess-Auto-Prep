import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../diagnostics/log.dart';
import 'moved_documents.dart';

/// The files the PGN Viewer opened last, newest first.
///
/// The preferences are a real boundary, so this is an interface:
/// [PreferencesRecentFiles] in the app, a scripted one in tests.
abstract interface class RecentFiles {
  /// The saved paths, without the ones that are no longer on disk: a file
  /// the user deleted is not something to offer them.
  Future<RecentFilesRead> load();

  /// Whether [paths] were saved. A list that was not saved is still the one
  /// on screen; the caller says so.
  Future<bool> save(List<String> paths);
}

sealed class RecentFilesRead {
  const RecentFilesRead();
}

final class RecentFilesListed extends RecentFilesRead {
  const RecentFilesListed(this.paths);

  final List<String> paths;
}

final class RecentFilesUnreadable extends RecentFilesRead {
  const RecentFilesUnreadable(this.detail);

  /// For the log; the widget writes the sentence.
  final String detail;
}

/// The SharedPreferences key existing profiles keep their recent files
/// under, so files opened before are still offered (one process at a time:
/// see `my_accounts.dart`).
const recentPgnFilesKey = 'pgn_viewer_recent_files';

final class PreferencesRecentFiles implements RecentFiles {
  PreferencesRecentFiles({
    this._preferences = SharedPreferences.getInstance,
    this.documents,
  });

  /// The present Documents folder, where files listed under an earlier one
  /// are looked for.
  final Directory? documents;
  final Future<SharedPreferences> Function() _preferences;

  @override
  Future<RecentFilesRead> load() async {
    final List<String> saved;
    try {
      final prefs = await _preferences();
      final value = prefs.get(recentPgnFilesKey);
      saved = [
        // An entry a path cannot be is only itself lost.
        if (value is List)
          for (final path in value)
            if (path is String && path.isNotEmpty && !path.contains('\x00'))
              path,
      ];
    } on Object catch (error) {
      log.w('read the recent PGN files', error);
      return RecentFilesUnreadable('$error');
    }
    final moved = switch (documents) {
      final documents? => MovedDocuments(documents),
      null => null,
    };
    await moved?.look(saved);
    return RecentFilesListed([
      for (final path in {
        for (final path in saved) moved?.current(path) ?? path,
      })
        if (await File(path).exists()) path,
    ]);
  }

  @override
  Future<bool> save(List<String> paths) async {
    try {
      final prefs = await _preferences();
      if (await prefs.setStringList(recentPgnFilesKey, paths)) return true;
      log.w('save the recent PGN files', 'the preferences refused the write');
      return false;
    } on Object catch (error) {
      log.w('save the recent PGN files', error);
      return false;
    }
  }
}
