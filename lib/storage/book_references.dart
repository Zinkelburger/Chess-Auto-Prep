import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:document_file_io/document_file_io.dart';
import 'package:path/path.dart' as p;

import '../diagnostics/log.dart';
import 'book_list.dart';
import 'operation_participants.dart';
import 'recovery_files.dart';
import 'reference_change.dart';

/// Changes only explicit section selectors in the existing books v1 JSON.
/// Whole-file and folder membership, order, duplicate entries and unknown
/// metadata survive. Validate before returning whenever a change falls under
/// the root, even when no reference matches: an unreadable source must never
/// become permission to publish over it. Changes elsewhere never read it.
/// Books this build cannot read are refused, unless [unreadable] is given,
/// which then works as in [relocateBookReferences].
String? renameBookReferences(
  String? original, {
  required String repertoireRoot,
  required List<SectionRename> changes,
  void Function(FormatException error)? unreadable,
}) {
  final relative = [
    for (final change in changes)
      if (p.isWithin(repertoireRoot, change.path))
        (
          path: _bookPath(repertoireRoot, change.path),
          from: change.from,
          to: change.to,
        ),
  ];
  if (original == null || relative.isEmpty) return original;
  final value = _movable(original, unreadable);
  if (value == null) return original;
  // Entries this build refuses stay exactly as they are ([_moveSelectors]).
  var changed = false;
  for (final book in value['books']! as List<Object?>) {
    final chapters = book is Map<String, Object?> ? book['chapters'] : null;
    if (chapters is! List<Object?>) continue;
    for (final chapter in chapters) {
      if (chapter is! Map<String, Object?> ||
          !isBookSelector(chapter['path'])) {
        continue;
      }
      final before = chapter['section'];
      var section = before;
      for (final change in relative) {
        if (chapter['path'] == change.path && section == change.from) {
          section = change.to;
        }
      }
      if (section != before) {
        chapter['section'] = section;
        changed = true;
      }
    }
  }
  return changed ? _encode(value, like: original) : original;
}

/// The section renames that turn the books [before] into [after], each
/// chapter selector compared in place: absolute paths under
/// [repertoireRoot], as [renameBookReferences] takes them. Null unless a
/// section of a selector is all that changed, each renamed section of a
/// chapter got one new name, every selector of it was renamed, and no
/// section was renamed to one that was renamed too: then the rename cannot
/// be read back without guessing. Entries this build refuses, which a rename
/// leaves as they are, only have to be the same in both.
List<SectionRename>? sectionRenamesBetween(
  String? before,
  String? after, {
  required String repertoireRoot,
}) {
  if (before == after) return const [];
  if (before == null || after == null) return null;
  // The rename that made them logged what it could not read.
  final was = _movable(before, (_) {});
  final now = _movable(after, (_) {});
  if (was == null || now == null) return null;
  final chapters = _chaptersBetween(was, now);
  if (chapters == null) return null;
  final renames = <(String, String), String>{};
  final stayed = <(String, String)>{};
  for (final (path, from, to) in chapters) {
    if (from == to) {
      if (from != null) stayed.add((path, from));
    } else if (from == null ||
        to == null ||
        renames.putIfAbsent((path, from), () => to) != to) {
      return null;
    }
  }
  if (stayed.any(renames.containsKey) ||
      renames.entries.any((e) => renames.containsKey((e.key.$1, e.value)))) {
    return null;
  }
  return [
    for (final MapEntry(key: (path, from), value: to) in renames.entries)
      SectionRename(
        path: p.joinAll([repertoireRoot, ...p.posix.split(path)]),
        from: from,
        to: to,
      ),
  ];
}

/// Every chapter selector of [was] this build reads with its section there
/// and in [now], or null when anything else of the two books documents
/// differs.
List<(String, String?, String?)>? _chaptersBetween(
  Map<String, Object?> was,
  Map<String, Object?> now,
) {
  const equal = DeepCollectionEquality();
  bool same(Map<String, Object?> a, Map<String, Object?> b, String field) =>
      equal.equals({...a}..remove(field), {...b}..remove(field));
  final books = (
    was['books']! as List<Object?>,
    now['books']! as List<Object?>,
  );
  if (!same(was, now, 'books') || books.$1.length != books.$2.length) {
    return null;
  }
  final chapters = <(String, String?, String?)>[];
  for (final (i, book) in books.$1.indexed) {
    final other = books.$2[i];
    if (equal.equals(book, other) && !_hasChapters(book)) continue;
    if (!_hasChapters(book) || !_hasChapters(other)) return null;
    book as Map<String, Object?>;
    other as Map<String, Object?>;
    final a = book['chapters']! as List<Object?>;
    final b = other['chapters']! as List<Object?>;
    if (!same(book, other, 'chapters') || a.length != b.length) return null;
    for (final (j, entry) in a.indexed) {
      final renamed = b[j];
      if (!_isChapter(entry)) {
        if (!equal.equals(entry, renamed)) return null;
        continue;
      }
      if (!_isChapter(renamed)) return null;
      entry as Map<String, Object?>;
      renamed as Map<String, Object?>;
      if (!same(entry, renamed, 'section')) return null;
      chapters.add((
        entry['path']! as String,
        entry['section'] as String?,
        renamed['section'] as String?,
      ));
    }
  }
  return chapters;
}

bool _hasChapters(Object? book) =>
    book is Map<String, Object?> && book['chapters'] is List<Object?>;

/// Whether [value] is a chapter selector as this build reads one.
bool _isChapter(Object? value) =>
    value is Map<String, Object?> &&
    isBookSelector(value['path']) &&
    value['section'] is String?;

/// Relocates explicit file or folder selections without rebuilding the book
/// model. Quarantined paths remain selectors, ready to follow a later restore.
/// The caller supplies canonical absolute paths; no filesystem reads occur.
/// Books are read only for a move under the root, and books this build cannot
/// read are refused there, unless [unreadable] is given: it is told why, the
/// selectors it can read in a version 1 list still move, and anything else
/// comes back exactly as it is.
String? relocateBookReferences(
  String? original, {
  required String repertoireRoot,
  required String from,
  required String to,
  required bool directory,
  void Function(FormatException error)? unreadable,
}) {
  for (final path in [repertoireRoot, from, to]) {
    if (!p.isAbsolute(path) || p.normalize(path) != path) {
      throw const FormatException(
        'Book relocation requires canonical absolute paths.',
      );
    }
  }
  if (p.equals(from, repertoireRoot) || p.equals(to, repertoireRoot)) {
    throw const FormatException(
      'The repertoire root cannot be a book selector.',
    );
  }
  final fromInside = p.isWithin(repertoireRoot, from);
  final toInside = p.isWithin(repertoireRoot, to);
  if (fromInside != toInside) {
    throw const FormatException(
      'Book selections cannot move outside the repertoire root.',
    );
  }
  if (original == null || !fromInside || p.equals(from, to)) return original;
  final before = _bookPath(repertoireRoot, from);
  final after = _bookPath(repertoireRoot, to);
  if (!isBookSelector(before) || !isBookSelector(after)) {
    throw const FormatException(
      'Book relocation paths must remain valid selectors.',
    );
  }
  final value = _movable(original, unreadable);
  if (value == null) return original;
  String moved(String path) => path == before
      ? after
      : directory && p.posix.isWithin(before, path)
      ? p.posix.join(after, p.posix.relative(path, from: before))
      : path;

  final changed = _moveSelectors(value, moved);
  return changed ? _encode(value, like: original) : original;
}

/// A move's book selectors in books.json at [path]: as planned while it
/// holds what the plan read or wrote, planned again from what it holds now
/// otherwise. Books this build cannot read never stop a move and are never
/// written: a newer build may own them.
final class BookSelectors implements Reference {
  BookSelectors.moved(
    this.path, {
    required this.before,
    required this.after,
    required this.repertoireRoot,
    required this.from,
    required this.to,
    required this.directory,
    this.written,
    this.synchronize = syncDirectory,
  });

  final String path;
  final String? before;
  final String? after;
  final String repertoireRoot;
  final String from;
  final String to;
  final bool directory;

  /// Told once books.json is written.
  final Future<void> Function()? written;
  final Future<void> Function(String) synchronize;

  // Whether books.json was there when last read.
  var _found = false;

  @override
  Future<Holds> look() async => await _read() == before
      ? const HoldsBefore()
      : HoldsOther('$path changed while the move was prepared.');

  @override
  Future<void> follow() async {
    final looked = _found;
    final books = await _read();
    if (looked && !_found) {
      // Here when looked at a moment ago: it is gone only for now, and
      // leaving it would keep selectors naming the old path.
      throw FileSystemException('books.json is missing for now', path);
    }
    await publishText(
      path,
      books == before || books == after
          ? after
          : moveBookSelectors(
              books,
              path: path,
              repertoireRoot: repertoireRoot,
              from: from,
              to: to,
              directory: directory,
            ),
      synchronize: synchronize,
    );
    await written?.call();
  }

  /// [readBooksText], noting whether the file was there.
  Future<String?> _read() async {
    try {
      final books = await recoveryText(path);
      _found = books != null;
      return books;
    } on FormatException catch (error) {
      _found = true;
      log.w('leave the unreadable $path as it is', error);
      return null;
    }
  }
}

/// A section rename's book selectors in books.json at [path]: exactly as
/// recorded while books.json holds what the rename planned from or wrote,
/// renamed again in what it holds now otherwise, by the renames the
/// record's snapshots show ([sectionRenamesBetween]). Books that are not a
/// books document, or a rename the snapshots do not show, are left as they
/// are ([NotFollowed]).
final class RenamedSections implements Reference {
  RenamedSections(
    this.path, {
    required this.before,
    required this.after,
    required this.repertoireRoot,
    this.written,
    this.synchronize = syncDirectory,
  });

  final String path;
  final String? before;
  final String? after;
  final String repertoireRoot;

  /// Told once books.json has followed.
  final Future<void> Function()? written;
  final Future<void> Function(String) synchronize;

  // Whether [look] last found books.json there.
  var _looked = false;

  /// Whether the rename was planned with no books: none were there, or what
  /// was there is not text ([readBooksText]) and stays as it is.
  bool get _noPart => before == null && after == null;

  @override
  Future<Holds> look() async {
    try {
      final books = await recoveryText(path);
      _looked = books != null;
      if (books == before) return const HoldsBefore();
      if (books == after) return const HoldsAfter();
      return HoldsOther('$path changed since the rename was planned.');
    } on FormatException {
      if (_noPart) return const HoldsBefore();
      return HoldsOther('$path is not UTF-8 text.');
    } on FileSystemException catch (error) {
      return CannotTell('$error');
    } on Object catch (error) {
      return HoldsOther(describeFailure(error));
    }
  }

  @override
  Future<void> follow() async {
    final String? books;
    try {
      books = await recoveryText(path);
    } on FormatException {
      if (!_noPart) throw NotFollowed('$path is not UTF-8 text.');
      await written?.call();
      return;
    } on RecoveryRequired catch (error) {
      throw NotFollowed(error.detail);
    }
    if (books == before || books == after) {
      await publishExactText(
        path,
        current: books,
        after: after,
        synchronize: synchronize,
      );
    } else if (books == null && _looked) {
      // Here a moment ago: it is gone only for now.
      throw FileSystemException('books.json is missing for now', path);
    } else {
      await publishText(path, _renamed(books), synchronize: synchronize);
    }
    await written?.call();
  }

  String _renamed(String? books) {
    final changes = sectionRenamesBetween(
      before,
      after,
      repertoireRoot: repertoireRoot,
    );
    if (changes == null) {
      throw NotFollowed('The renamed sections cannot be read back for $path.');
    }
    if (books == null) throw NotFollowed('$path is gone.');
    // One with entries this build refuses still follows; one that is no
    // list of books cannot.
    if (changes.isNotEmpty) {
      FormatException? refused;
      if (_movable(books, (error) => refused = error) == null) {
        throw NotFollowed('$path is not a books document: ${refused?.message}');
      }
    }
    return renameBookReferences(
      books,
      repertoireRoot: repertoireRoot,
      changes: changes,
      unreadable: (error) =>
          log.w('leave the unreadable $path as it is', error),
    )!;
  }
}

/// The books.json at [path] as text. Bytes that are not UTF-8 take no part
/// in a move, like a missing file: they read as null and are never written.
Future<String?> readBooksText(String path) async {
  try {
    return await recoveryText(path);
  } on FormatException catch (error) {
    log.w('leave the unreadable $path as it is', error);
    return null;
  }
}

/// [relocateBookReferences] for the books.json at [path], leaving books this
/// build cannot read exactly as they are.
String? moveBookSelectors(
  String? books, {
  required String path,
  required String repertoireRoot,
  required String from,
  required String to,
  required bool directory,
}) => relocateBookReferences(
  books,
  repertoireRoot: repertoireRoot,
  from: from,
  to: to,
  directory: directory,
  unreadable: (error) => log.w('leave the unreadable $path as it is', error),
);

/// Passes every selector in [value] through [moved]; whether any changed.
bool _moveSelectors(
  Map<String, Object?> value,
  String Function(String path) moved,
) {
  // Entries this build refuses are never selectors under [before], so they
  // stay exactly as they are while the others follow the move.
  var changed = false;
  for (final book in value['books']! as List<Object?>) {
    if (book is! Map<String, Object?>) continue;
    // Standalone course PGNs can also be selected as a whole repertoire.
    final folders = book['repertoires'];
    if (folders is List<Object?>) {
      for (var i = 0; i < folders.length; i++) {
        final path = folders[i];
        if (!isBookSelector(path)) continue;
        final next = moved(path! as String);
        if (next != path) {
          folders[i] = next;
          changed = true;
        }
      }
    }
    final chapters = book['chapters'];
    if (chapters is List<Object?>) {
      for (final chapter in chapters) {
        if (chapter is! Map<String, Object?>) continue;
        final path = chapter['path'];
        if (!isBookSelector(path)) continue;
        final next = moved(path! as String);
        if (next != path) {
          chapter['path'] = next;
          changed = true;
        }
      }
    }
  }
  return changed;
}

/// The books [original] holds, read strictly unless [unreadable] is given:
/// then a version 1 list with entries this build refuses is still read, and
/// anything else, told to [unreadable], is null.
Map<String, Object?>? _movable(
  String original,
  void Function(FormatException error)? unreadable,
) {
  try {
    return readBookDocument(original);
  } on FormatException catch (error) {
    if (unreadable == null) rethrow;
    unreadable(error);
  }
  try {
    final value = jsonDecode(unmarked(original));
    if (value is Map<String, Object?> &&
        value['version'] == 1 &&
        value['books'] is List<Object?>) {
      return value;
    }
  } on FormatException {
    // Not JSON at all: left as it is.
  }
  return null;
}

/// [text] without the byte-order mark some editors save books.json after.
String unmarked(String text) =>
    text.startsWith('\ufeff') ? text.substring(1) : text;

/// [value] encoded after the byte-order mark [like] starts with, if any.
String _encode(Map<String, Object?> value, {required String like}) =>
    '${like.startsWith('\ufeff') ? '\ufeff' : ''}${jsonEncode(value)}';

String _bookPath(String root, String path) =>
    p.posix.joinAll(p.split(p.relative(path, from: root)));

/// Validates the complete known books schema without changing any bytes.
/// Reference transforms and read-only integrity checks share this decoder.
Map<String, Object?>? readBookDocument(String? original) {
  if (original == null) return null;
  final value = jsonDecode(unmarked(original));
  if (value is! Map<String, Object?> ||
      value['version'] != 1 ||
      value['books'] is! List<Object?> ||
      (value['active'] != null && value['active'] is! String)) {
    throw const FormatException('Unsupported books metadata.');
  }
  for (final book in value['books']! as List<Object?>) {
    if (book is! Map<String, Object?> ||
        book['id'] is! String ||
        book['name'] is! String) {
      throw const FormatException('Invalid book metadata.');
    }
    for (final folder in _entries(book, 'repertoires')) {
      if (!isBookSelector(folder)) {
        throw const FormatException('Invalid book repertoire path.');
      }
    }
    for (final entry in _entries(book, 'chapters')) {
      _chapter(entry);
    }
  }
  return value;
}

List<Object?> _entries(Map<String, Object?> book, String field) {
  if (!book.containsKey(field)) return const [];
  final entries = book[field];
  if (entries is! List<Object?>) throw FormatException('Invalid book $field.');
  return entries;
}

Map<String, Object?> _chapter(Object? value) {
  if (!_isChapter(value)) {
    throw const FormatException('Invalid book chapter selector.');
  }
  return value! as Map<String, Object?>;
}
