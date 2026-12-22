/// Which of several review rows of one line says how it stands.
///
/// A line has more than one when it was trained under two spellings of its
/// chapter's path: Documents was copied elsewhere, trained there and brought
/// back, or two machines write the same files. A rename can then leave two
/// rows of one spelling. Every reader and every write settles here, so a
/// write always replaces the row a read showed.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../chess/training/records.dart';
import '../chess/training/schedule.dart';
import 'csv_records.dart';
import 'training_rows.dart';

/// The place in [rows], one line's, of the one that stands: the one with the
/// latest result, or of equals the first. Callers list those spelled as the
/// chapter is now first.
///
/// A row without a result was marked new at [markedNew], and stands over
/// what was trained before that. When its tallies show it had been trained
/// but nobody wrote down when it was marked, no later row in the list takes
/// its place. Asked for only when two rows differ in it.
int standing(List<Review> rows, DateTime? Function() markedNew) {
  var best = 0;
  for (var at = 1; at < rows.length; at++) {
    if (_isLater(rows[at], rows[best], markedNew)) best = at;
  }
  return best;
}

bool _isLater(Review a, Review b, DateTime? Function() markedNew) {
  if (a.lastReviewed == null && b.lastReviewed == null) return false;
  final before = b.lastReviewed ?? markedNew();
  if (before == null) return b.passes + b.fails == 0;
  final at = a.lastReviewed ?? markedNew();
  return at != null && at.isAfter(before);
}

/// When each line was last marked new, by the history [bytes] and what a
/// change adds to it. Read only when asked, and only for lines asked about;
/// a history that cannot be read as rows says nothing.
final class MarkedNew {
  MarkedNew(this._bytes, {this._added = const []});

  final Uint8List? _bytes;
  final List<List<String>> _added;
  Map<String, List<MarkedAt>>? _byLine;

  /// The last time [line] was marked new under a chapter [owns] claims.
  DateTime? of(String line, bool Function(String source) owns) {
    DateTime? last;
    for (final (:source, :at)
        in (_byLine ??= _read())[line] ?? const <MarkedAt>[]) {
      if ((last == null || at.isAfter(last)) && owns(source)) last = at;
    }
    return last;
  }

  Map<String, List<MarkedAt>> _read() {
    final text = utf8.decode(_bytes ?? Uint8List(0), allowMalformed: true);
    final parsed = readCsvRecords(text);
    final byLine = <String, List<MarkedAt>>{};
    for (final row in [
      if (parsed case CsvParsed(:final records))
        for (final record in records) ?dataCells(record),
      ..._added,
    ]) {
      if (row.length != 6 ||
          row[3].isNotEmpty ||
          row[5] != HistoryKind.marked.name) {
        continue;
      }
      if (DateTime.tryParse(row[2]) case final at?) {
        (byLine[row[1]] ??= []).add((source: row[0], at: at));
      }
    }
    return byLine;
  }
}

/// When a line of the chapter [source] was marked new.
typedef MarkedAt = ({String source, DateTime at});
