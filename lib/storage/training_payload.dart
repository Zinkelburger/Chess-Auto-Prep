import 'dart:convert';
import 'dart:typed_data';

import 'csv_records.dart';
import 'recovery_files.dart';
import 'training_records.dart';
import 'training_rows.dart';
import 'training_spellings.dart';
import 'training_standing.dart';

/// Frozen row changes prepared from the accepted projection. File snapshots
/// are derived only when this command reaches the head of the durable queue.
final class TrainingPayload {
  TrainingPayload._(this.reviews, this.streaks, this.history, this.attempt);
  final List<({String? before, String after})> reviews;
  final List<({String? before, String after})> streaks;
  final List<List<String>> history;
  final String? attempt;

  factory TrainingPayload.decode(String payload) {
    final value = jsonDecode(payload);
    _safeStrings(value);
    if (value is! List<Object?>) {
      throw const FormatException('Training payload');
    }
    if (value.length == 2 && value[0] == 'attempt' && value[1] is String) {
      final line = value[1]! as String;
      _safeStrings(jsonDecode(line));
      final decoded = decodeAttempt(line);
      if (decoded == null ||
          encodeAttempt(decoded) != line ||
          decoded.ply < 0 ||
          decoded.key.id.isEmpty ||
          line.contains('\n') ||
          line.contains('\r') ||
          decodeAttempt(line) == null) {
        throw const FormatException('Training answer');
      }
      return TrainingPayload._(const [], const [], const [], line);
    }
    if (value.length != 4 ||
        value[0] != 'write' ||
        value[3] is! List<Object?>) {
      throw const FormatException('Training write');
    }
    final history = <List<String>>[];
    for (final row in value[3]! as List<Object?>) {
      if (row is! List<Object?> ||
          row.length != 6 ||
          row.any((cell) => cell is! String)) {
        throw const FormatException('Training history');
      }
      final cells = row.cast<String>();
      if (cells[1].isEmpty ||
          DateTime.tryParse(cells[2]) == null ||
          !const {'0', '1'}.contains(cells[4]) ||
          !const {'trainer', 'marked'}.contains(cells[5])) {
        throw const FormatException('Training history values');
      }
      history.add(List.unmodifiable(cells));
    }
    return TrainingPayload._(
      _changes(value[1], reviewsFile),
      _changes(value[2], streaksFile),
      List.unmodifiable(history),
      null,
    );
  }

  Set<String> get sources => {
    for (final change in [...reviews, ...streaks]) _cells(change.after).first,
    for (final row in history) row.first,
    if (attempt != null) decodeAttempt(attempt!)!.key.source,
  };

  /// This change as a payload again, with every row that named a key of
  /// [moved] naming its value instead, as a chapter move repoints the rows
  /// already on disk.
  String relocated(Map<String, String> moved) {
    if (attempt case final line?) {
      final source = decodeAttempt(line)!.key.source;
      final to = moved[source];
      return jsonEncode([
        'attempt',
        to == null ? line : movedAttempt(line, source, to),
      ]);
    }
    String row(String row) {
      final cells = _cells(row);
      final to = moved[cells.first];
      return to == null ? row : encodeCsvRecord([to, ...cells.skip(1)]);
    }

    List<List<String?>> changes(List<({String? before, String after})> of) => [
      for (final change in of)
        [change.before == null ? null : row(change.before!), row(change.after)],
    ];
    return jsonEncode([
      'write',
      changes(reviews),
      changes(streaks),
      [
        for (final cells in history)
          [moved[cells.first] ?? cells.first, ...cells.skip(1)],
      ],
    ]);
  }

  /// The files as this change leaves them. [spellings] finds the rows of a
  /// line written before Documents moved; without it only rows spelled as this
  /// change spells them count.
  Map<String, Uint8List?> plan(
    Map<String, Uint8List?> original, {
    ChapterSpellings? spellings,
  }) {
    final next = Map<String, Uint8List?>.of(original);
    final markedNew = (
      before: MarkedNew(original[historyFile]),
      after: MarkedNew(original[historyFile], added: history),
    );
    if (reviews.isNotEmpty) {
      next[reviewsFile] = _merged(
        original[reviewsFile],
        reviewsFile,
        reviews,
        spellings,
        markedNew,
      );
    }
    if (streaks.isNotEmpty) {
      next[streaksFile] = _merged(
        original[streaksFile],
        streaksFile,
        streaks,
        spellings,
        markedNew,
      );
    }
    if (history.isNotEmpty) {
      // Appended to the bytes as they are, like the answer log: a history
      // row nobody reads back is no reason to refuse a rating.
      final was = original[historyFile];
      final rows = history.map((r) => '${encodeCsvRecord(r)}\n').join();
      next[historyFile] = was == null || _blank(was)
          ? Uint8List.fromList(
              utf8.encode(
                '${_marked(was) ? '\ufeff' : ''}$historyHeader\n$rows',
              ),
            )
          : _appended(was, rows);
    }
    if (attempt case final line?) {
      next[attemptsFile] = _appended(
        original[attemptsFile] ?? Uint8List(0),
        '$line\n',
      );
    }
    return next;
  }
}

List<({String? before, String after})> _changes(Object? value, String name) {
  if (value is! List<Object?>) throw const FormatException('Training changes');
  final result = <({String? before, String after})>[];
  final keys = <String>{};
  for (final change in value) {
    if (change is! List<Object?> ||
        change.length != 2 ||
        (change[0] != null && change[0] is! String) ||
        change[1] is! String) {
      throw const FormatException('Training change');
    }
    final before = change[0] as String?;
    final after = change[1]! as String;
    final key = _key(_validCells(after, name), name);
    if (!keys.add(key) ||
        (before != null && _key(_validCells(before, name), name) != key)) {
      throw const FormatException('Duplicate or mismatched training change');
    }
    result.add((before: before, after: after));
  }
  return List.unmodifiable(result);
}

List<String> _cells(String row) {
  final parsed = readCsvRecords(row);
  if (parsed is! CsvParsed || parsed.records.length != 1) {
    throw const FormatException('Training row');
  }
  return parsed.records.single.fields;
}

List<String> _validCells(String row, String name) {
  final cells = _cells(row);
  if (cells.length != (name == reviewsFile ? 11 : 5) ||
      (name == reviewsFile ? decodeReview(cells) : decodeStreak(cells)) ==
          null) {
    throw const FormatException('Invalid training row');
  }
  if (_canonical(cells, name) != row) {
    throw const FormatException('Noncanonical training row');
  }
  return cells;
}

String _key(List<String> row, String name) =>
    jsonEncode(row.take(_keyWidth(name)).toList());

int _keyWidth(String name) => name == streaksFile ? 3 : 2;

String _canonical(List<String> cells, String name) => encodeCsvRecord(
  name == reviewsFile
      ? encodeReview(decodeReview(cells)!)
      : encodeStreak(decodeStreak(cells)!),
);

Uint8List _merged(
  Uint8List? bytes,
  String name,
  List<({String? before, String after})> changes,
  ChapterSpellings? spellings,
  _Marked markedNew,
) {
  final text = _text(name, bytes);
  final marked = _marked(bytes);
  // A file emptied to blank lines, or to rows of empty cells, has no header
  // to keep; it gets one, and the empty-cell rows stay after it.
  final parsed = readCsvRecords(
    text == null || text.trim().isEmpty ? '' : text,
  );
  if (parsed is CsvUnreadable) {
    throw TrainingUnreadable(name, parsed.line, wholeFile: true);
  }
  final records = (parsed as CsvParsed).records;
  final header = headerOf(name);
  final wanted = {
    for (final change in changes) _key(_cells(change.after), name): change,
  };
  final out = StringBuffer(
    '${marked ? '\ufeff' : ''}'
    '${records.every((r) => r.isBlank) ? '$header\n' : ''}',
  );
  final held = name == reviewsFile
      ? _heldReviews(records, wanted, spellings, markedNew)
      : _heldStreaks(records, wanted.keys.toSet(), spellings);
  final unread = wanted.keys.toSet();
  for (final (at, record) in records.indexed) {
    final cells = dataCells(record);
    // A row that is not one keeps its bytes; only a change to its own key
    // is refused, since it cannot say what that row held.
    if (cells != null && cells.length >= _keyWidth(name)) {
      if (_isRow(cells, name)) {
        unread.remove(_key(cells, name));
      } else if (unread.contains(_key(cells, name))) {
        throw TrainingUnreadable(name, record.line);
      }
    }
    String replacement;
    if (cells == null) {
      replacement = record.isBlank ? record.source : header;
    } else {
      replacement = record.source;
      if (held[at] case (:final key, :final was, :final spelled)) {
        if (spelled == null) {
          final change = wanted.remove(key)!;
          final current = _canonical(was, name);
          if (current != change.after && current != change.before) {
            throw TrainingChanged(name);
          }
          replacement = change.after;
        } else {
          replacement = spelled;
        }
      }
    }
    out
      ..write(replacement)
      ..write(record.terminator);
  }
  for (final change in wanted.values) {
    if (change.before != null) throw TrainingChanged(name);
    if (out.isNotEmpty && !out.toString().endsWith('\n')) out.write('\n');
    out.writeln(change.after);
  }
  return Uint8List.fromList(utf8.encode(out.toString()));
}

bool _isRow(List<String> cells, String name) =>
    (name == reviewsFile ? decodeReview(cells) : decodeStreak(cells)) != null;

/// When each line was marked new, as a change finds it and as it leaves it.
typedef _Marked = ({MarkedNew before, MarkedNew after});

/// What a change does to one record: takes the place of [was], the row that
/// says how the line [key] stands, spelled as its chapter is now; or, where
/// [spelled] is given, puts that there.
typedef _Held = ({String key, List<String> was, String? spelled});

/// The records that [wanted] changes to reviews go into, by their place in
/// [records]. The row that stands ([standing]) is the one a change is
/// checked against. The change goes there, or where that names an older
/// spelling into the row of the present one if there is any; the older row
/// then stays as it is, unless it would still stand over the change, as after
/// a clock set back: then it takes the same values. A line this change marks
/// new was not yet when the row that stood was read.
Map<int, _Held> _heldReviews(
  List<CsvRecord> records,
  Map<String, ({String? before, String after})> wanted,
  ChapterSpellings? spellings,
  _Marked markedNew,
) {
  final rows = _rowsOf(records, reviewsFile, wanted.keys.toSet(), spellings);
  final held = <int, _Held>{};
  for (final MapEntry(:key, value: of) in rows.entries) {
    final line = decodeReview(of.first.cells)!.key;
    DateTime? Function() marked(MarkedNew at) =>
        () => at.of(
          line.id,
          (source) =>
              source == line.source ||
              spellings?.sourceOf(source, {line.source}) != null,
        );
    final reviews = [for (final row in of) decodeReview(row.cells)!];
    final stands = of[standing(reviews, marked(markedNew.before))];
    final into = stands.older ? of.first : stands;
    held[into.at] = (key: key, was: stands.cells, spelled: null);
    final after = _cells(wanted[key]!.after);
    for (final (at, row) in of.indexed) {
      if (row.at == into.at ||
          standing([
                decodeReview(after)!,
                reviews[at],
              ], marked(markedNew.after)) ==
              0) {
        continue;
      }
      held[row.at] = (
        key: key,
        was: row.cells,
        spelled: encodeCsvRecord([row.source, ...after.skip(1)]),
      );
    }
  }
  return held;
}

/// [_heldReviews] for streaks, which say no time: the first row under the
/// present spelling, or else the last under an older one.
Map<int, _Held> _heldStreaks(
  List<CsvRecord> records,
  Set<String> wanted,
  ChapterSpellings? spellings,
) => {
  for (final MapEntry(:key, value: of) in _rowsOf(
    records,
    streaksFile,
    wanted,
    spellings,
  ).entries)
    if (of.first.older ? of.last : of.first case final row)
      row.at: (key: key, was: row.cells, spelled: null),
};

typedef _Row = ({int at, String source, List<String> cells, bool older});

/// The rows that hold each line [wanted] names: those spelled as its chapter
/// is now and then those under an older spelling, each in file order and
/// with the chapter as it is now in their cells.
Map<String, List<_Row>> _rowsOf(
  List<CsvRecord> records,
  String name,
  Set<String> wanted,
  ChapterSpellings? spellings,
) {
  final width = _keyWidth(name);
  final lines = <String, Set<String>>{};
  for (final key in wanted) {
    final parts = (jsonDecode(key) as List).cast<String>();
    (lines[jsonEncode(parts.sublist(1))] ??= {}).add(parts.first);
  }
  final present = <String, List<_Row>>{};
  final older = <String, List<_Row>>{};
  for (final (at, record) in records.indexed) {
    final cells = dataCells(record);
    if (cells == null || !_isRow(cells, name)) continue;
    final sources = lines[jsonEncode(cells.sublist(1, width))];
    if (sources == null) continue;
    final own = sources.contains(cells.first);
    final source = own
        ? cells.first
        : spellings?.sourceOf(cells.first, sources);
    if (source == null) continue;
    final here = [source, ...cells.skip(1)];
    ((own ? present : older)[_key(here, name)] ??= []).add((
      at: at,
      source: cells.first,
      cells: here,
      older: !own,
    ));
  }
  return {
    for (final key in {...present.keys, ...older.keys})
      key: [...?present[key], ...?older[key]],
  };
}

String? _text(String name, Uint8List? bytes) {
  if (bytes == null) return null;
  try {
    return utf8.decode(bytes);
  } on FormatException catch (error) {
    final end = error.offset?.clamp(0, bytes.length) ?? 0;
    throw TrainingUnreadable(
      name,
      1 + bytes.take(end).where((b) => b == 10).length,
      wholeFile: true,
    );
  }
}

final class TrainingChanged implements Exception {
  const TrainingChanged(this.detail);
  final String detail;
}

/// A training file [file] is unreadable at [line]: the whole file when its
/// bytes are not text or its rows cannot be told apart ([wholeFile]),
/// otherwise the one row a change would replace.
final class TrainingUnreadable implements Exception {
  const TrainingUnreadable(this.file, this.line, {this.wholeFile = false});
  final String file;
  final int line;
  final bool wholeFile;
}

bool _marked(Uint8List? bytes) => bytes != null && hasByteOrderMark(bytes);

/// Whether [bytes] hold nothing but a byte-order mark and blank lines.
bool _blank(Uint8List bytes) => bytes
    .skip(_marked(bytes) ? 3 : 0)
    .every((b) => b == 0x20 || b == 0x09 || b == 0x0d || b == 0x0a);

/// [text] after [was]'s bytes, on a line of its own.
Uint8List _appended(Uint8List was, String text) =>
    (BytesBuilder(copy: false)
          ..add(was)
          ..add(
            utf8.encode('${was.isEmpty || was.last == 10 ? '' : '\n'}$text'),
          ))
        .takeBytes();

void _safeStrings(Object? value) {
  if (value is String) {
    if (value.contains('\u0000') || utf8.decode(utf8.encode(value)) != value) {
      throw const FormatException('Invalid training text');
    }
  } else if (value is List<Object?>) {
    for (final item in value) {
      _safeStrings(item);
    }
  } else if (value is Map<String, Object?>) {
    for (final entry in value.entries) {
      _safeStrings(entry.key);
      _safeStrings(entry.value);
    }
  }
}
