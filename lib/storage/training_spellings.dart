/// Which chapter a training row belongs to once Documents has moved.
///
/// Every row names its chapter by absolute path, and Documents moves as a
/// whole: a new computer, a new user name, a restored backup, one synced
/// folder two machines write in turn. The rows came along, still naming
/// where the chapter was.
///
/// A row whose own file is gone belongs to the chapter at the same place
/// below the present Documents ([MovedDocuments]). A row under the present
/// spelling always comes first; where several older spellings claim one
/// line, [laterReview] picks a review and the last row in the file a streak,
/// so every reader and writer settles on the same row. The rows not picked
/// stay in the file as they are.
///
/// Reading rewrites nothing. A row is spelled anew only when a write changes
/// it, and a chapter's move carries each spelling along as it is ([movesOf]),
/// so another machine still finds its own.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../chess/training/schedule.dart';
import 'csv_records.dart';
import 'moved_documents.dart';
import 'training_rows.dart';

/// Chapter paths as rows spell them: where a chapter was, and where to.
typedef SpelledMove = (String from, String to);

/// What the ids of training rows mean under one Documents folder. Make one
/// for each pass over the files: what it finds on disk is remembered.
final class ChapterSpellings {
  ChapterSpellings(Directory documents, {String? alsoAt})
    : _moved = MovedDocuments(documents, alsoAt: [?alsoAt]);

  final MovedDocuments _moved;

  /// Looks on disk for what [ids] name, for those that may name one of
  /// [sources], so [sourceOf] need not.
  Future<void> look(Iterable<String> ids, Set<String> sources) => _moved.look({
    for (final id in ids)
      if (!sources.contains(id) && sources.any((s) => _sameName(id, s))) id,
  });

  /// The one of [sources] that a row naming [id] under another spelling
  /// belongs to, or null when it is none of theirs.
  String? sourceOf(String id, Set<String> sources) {
    for (final source in sources) {
      if (id == source || !_sameName(id, source)) continue;
      final place = _moved.placeOf(id);
      final own = _moved.placeOf(source);
      if (place != null &&
          own != null &&
          p.equals(place.relative, own.relative)) {
        return source;
      }
    }
    return null;
  }

  /// How a move of the chapter or folder at [from] to [to] reads in the
  /// other spellings that [texts], the training files by name, hold: rows
  /// follow in the spelling they were written in. Where that spelling's own
  /// destination exists it means something else, so the rows take [to].
  ///
  /// Call it while the chapter is still at [from].
  Future<List<SpelledMove>> movesOf(
    Map<String, String?> texts,
    String from,
    String to,
  ) async {
    final root = _moved.root;
    final gone = p.relative(from, from: root);
    final ids = {
      for (final MapEntry(key: name, value: text) in texts.entries)
        if (text != null) ..._idsIn(name, text),
    }..removeWhere((id) => p.isWithin(root, id));
    await _moved.look(ids);
    final moves = <String, SpelledMove>{};
    for (final id in ids) {
      final place = _moved.placeOf(id);
      if (place == null ||
          !(p.equals(place.relative, gone) ||
              p.isWithin(gone, place.relative))) {
        continue;
      }
      final was = place.spelled(gone);
      if (was == null || moves.containsKey(was)) continue;
      final next = place.spelled(p.relative(to, from: root));
      final taken =
          next == null ||
          (commonStyle(next, root) != null &&
              await FileSystemEntity.type(next) !=
                  FileSystemEntityType.notFound);
      moves[was] = (was, taken ? to : next);
    }
    return List.unmodifiable(moves.values);
  }

  static bool _sameName(String id, String source) =>
      nameOf(id) == nameOf(source);
}

/// Whether [a] is the review to show rather than [b], read earlier in the
/// file, when both claim one line under older spellings: the one reviewed
/// last, or else the later row.
bool laterReview(Review a, Review b) {
  final (at, before) = (a.lastReviewed, b.lastReviewed);
  if (before == null) return true;
  return at != null && !at.isBefore(before);
}

/// The chapter ids the training file [name] names. One that cannot be read
/// as rows names none here; what needs its rows says so.
Iterable<String> _idsIn(String name, String text) {
  final body = text.startsWith('\ufeff') ? text.substring(1) : text;
  if (name == attemptsFile) {
    return {
      for (final match in _attemptId.allMatches(body)) ?_jsonString(match[1]!),
    };
  }
  return switch (readCsvRecords(body)) {
    CsvParsed(:final records) => {
      for (final record in records) ?dataCells(record)?.first,
    },
    CsvUnreadable() => const {},
  };
}

/// Cheaper than decoding every answer of a long log for a few distinct ids.
final _attemptId = RegExp(r'"repertoireId"\s*:\s*("(?:[^"\\]|\\.)*")');

String? _jsonString(String quoted) {
  try {
    return jsonDecode(quoted) as String;
  } on FormatException {
    return null;
  }
}
