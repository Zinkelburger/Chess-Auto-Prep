import 'dart:io';

import 'package:path/path.dart' as p;

import 'deleted_chapters.dart' show recoveryFolder;

/// The folders under Documents whose files other records name by absolute
/// path, and whether files lie in folders of their own there. A stored path
/// is looked for below one of these, never by its file name alone.
const _libraries = {
  'repertoires': true,
  'pgn_collections': true,
  'studies': false,
  'games_library': false,
  'tactics_sets': false,
};

/// Where in [parts], a path split up, its place below Documents starts: at the
/// outermost library folder that holds files as deep as this one, else at the
/// outermost of any; null without one.
int? _libraryIn(List<String> parts, p.Context style) {
  int? any;
  for (var at = 1; at < parts.length - 1; at++) {
    final name = style == p.windows ? parts[at].toLowerCase() : parts[at];
    final folders = _libraries[name];
    if (folders == null) continue;
    final deep = parts.length - at - 1;
    if (folders || deep == 1 || deep == 2 && parts[at + 1] == recoveryFolder) {
      return at;
    }
    any ??= at;
  }
  return any;
}

/// Finds the files that absolute paths written before Documents moved as a
/// whole still mean: a new computer, a new user name, a restored backup, or
/// a synced folder that another machine writes too.
///
/// A stored path means the file at the same place below the present Documents
/// when nothing is at the stored path itself, or a link there leads to that
/// same file. A path whose own file exists is another folder's and is left
/// alone. The path may be spelled for either kind of system: `C:\Users\…` is
/// read on Linux and `/home/…` on Windows.
///
/// Each answer is remembered, so make one for each pass over a store.
final class MovedDocuments {
  /// [documents] as the app spells it, and the other names it goes by now,
  /// such as its path with links resolved.
  MovedDocuments(Directory documents, {Iterable<String> alsoAt = const []})
    : root = _absolute(documents.path),
      _roots = {
        _absolute(documents.path),
        for (final path in alsoAt) _absolute(path),
      };

  /// The present Documents folder, as the app spells it.
  final String root;
  final Set<String> _roots;
  final _places = <String, StoredPlace?>{};
  final _own = <String, bool>{};

  /// Where [stored] is now, spelled under [root]; null when it names nothing
  /// below the present Documents, or something else that exists.
  String? here(String stored) {
    final place = placeOf(stored);
    return place == null ? null : p.join(root, place.relative);
  }

  /// [stored] where it is now, or as it is when it did not move.
  String current(String stored) => here(stored) ?? stored;

  /// What [stored] names below the present Documents, or null.
  StoredPlace? placeOf(String stored) =>
      _places.putIfAbsent(stored, () => _placeOf(stored));

  /// Looks for the files at [stored] themselves without holding the isolate,
  /// since a path on a network drive that has gone can take seconds.
  Future<void> look(Iterable<String> stored) async {
    for (final path in stored) {
      if (_own.containsKey(path) || !_asked(path)) continue;
      _own[path] =
          await FileSystemEntity.type(path) != FileSystemEntityType.notFound;
    }
  }

  StoredPlace? _placeOf(String stored) {
    for (final known in _roots) {
      if (p.isWithin(known, stored)) {
        return StoredPlace._(known, p.relative(stored, from: known), p.context);
      }
    }
    final style = _styleOf(stored);
    if (style == null) return null;
    final parts = style.split(stored);
    if (parts.skip(1).any(_unusable)) return null;
    // Only the one place: a repertoire may itself be called studies, and its
    // files are not those of the studies folder.
    final at = _libraryIn(parts, style);
    if (at == null) return null;
    final relative = p.joinAll(parts.skip(at));
    final here = p.join(root, relative);
    if (FileSystemEntity.typeSync(here) == FileSystemEntityType.notFound ||
        _taken(stored) && !_sameFile(stored, here)) {
      return null;
    }
    return StoredPlace._(style.joinAll(parts.take(at)), relative, style);
  }

  bool _taken(String stored) => _own.putIfAbsent(
    stored,
    () =>
        _asked(stored) &&
        FileSystemEntity.typeSync(stored) != FileSystemEntityType.notFound,
  );

  /// Whether this system could hold a file named [stored] at all.
  static bool _asked(String stored) =>
      Platform.isWindows || _styleOf(stored) == p.posix;

  static bool _sameFile(String a, String b) {
    try {
      return File(a).resolveSymbolicLinksSync() ==
          File(b).resolveSymbolicLinksSync();
    } on FileSystemException {
      return false;
    }
  }

  static bool _unusable(String name) =>
      name == '.' ||
      name == '..' ||
      name.contains('\u0000') ||
      name.contains(p.separator);

  static String _absolute(String path) => p.normalize(p.absolute(path));
}

/// Where a stored path is below the Documents folder it was written under.
final class StoredPlace {
  const StoredPlace._(this.root, this.relative, this._style);

  /// The Documents folder it was written under, in its own spelling.
  final String root;

  /// The place below it, spelled for this system.
  final String relative;
  final p.Context _style;

  /// [relative], a place spelled for this system, as the folder this path
  /// was written under spells it; null when that spelling could not be read
  /// back as the same place.
  String? spelled(String relative) {
    final parts = p.split(relative);
    if (parts.any((part) => part.contains(_style.separator))) return null;
    return _style.joinAll([root, ...parts]);
  }
}

final _drive = RegExp(r'^[A-Za-z]:[\\/]');

/// How the absolute path [stored] is spelled, or null when it is not one.
p.Context? _styleOf(String stored) {
  if (_drive.hasMatch(stored) || stored.startsWith(r'\\')) return p.windows;
  if (stored.startsWith('/')) return p.posix;
  return null;
}

/// The rules to compare two stored paths by, or null when they are spelled
/// for different systems and so cannot name one place.
p.Context? commonStyle(String a, String b) {
  final style = _styleOf(a);
  final other = _styleOf(b);
  if (style == other) return style ?? p.context;
  // A name of neither kind is compared the way this system compares names.
  return style == null || other == null ? p.context : null;
}

/// The file name [stored] ends in however it is spelled, in lower case: a
/// quick look at whether two paths could name one file at all.
String nameOf(String stored) =>
    stored.substring(stored.lastIndexOf(_separator) + 1).toLowerCase();

final _separator = RegExp(r'[/\\]');
