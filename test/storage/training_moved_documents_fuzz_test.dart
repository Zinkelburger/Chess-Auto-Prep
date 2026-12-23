// Random histories over several chapters while Documents moves between
// folders and between kinds of system, or is copied elsewhere, trained there
// and brought back, by a clock that jumps, checked against a plain model:
// every answer the user gave stays with its line, once, wherever the chapter
// goes; of two results the later stands; and rows that name nothing here keep
// their bytes.
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/training/records.dart';
import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/storage/csv_records.dart';
import 'package:chess_auto_prep/storage/document_probe.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/pgn_file_store.dart';
import 'package:chess_auto_prep/storage/training_progress.dart';
import 'package:chess_auto_prep/storage/training_rows.dart';
import 'package:chess_auto_prep/storage/training_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/gen/command_gen.dart';
import '../support/props.dart';
import 'store_fixture.dart';

/// One step. [a] and [b] choose among the chapters, lines and names there
/// are by then, so a list stays runnable whatever is left out of it.
typedef _Step = ({_Kind kind, int a, int b});

enum _Kind {
  answer,
  fail,
  markNew,
  clock,
  copyAway,
  comeBack,
  relocate,
  otherSystem,
  rename,
  folder,
  delete,
  restore,
}

const _weights = {
  _Kind.answer: 8,
  _Kind.fail: 3,
  _Kind.markNew: 4,
  _Kind.clock: 2,
  _Kind.copyAway: 3,
  _Kind.comeBack: 2,
  _Kind.relocate: 3,
  _Kind.otherSystem: 3,
  _Kind.rename: 3,
  _Kind.folder: 1,
  _Kind.delete: 2,
  _Kind.restore: 2,
};

final _steps = Generator<_Step>(
  (r) => (
    kind: r.pick([
      for (final MapEntry(:key, :value) in _weights.entries)
        for (var i = 0; i < value; i++) key,
    ]),
    // Mostly one line, so that what happens to it adds up.
    a: r.chance(60) ? 0 : r.nextInt(12),
    b: r.chance(60) ? 0 : r.nextInt(12),
  ),
  shrinker: (step) sync* {
    if (step.a > 0) yield (kind: step.kind, a: 0, b: step.b);
    if (step.b > 0) yield (kind: step.kind, a: step.a, b: 0);
  },
);

/// How a line stands in one copy of Documents.
final class _Side {
  /// Whether it has a row.
  bool held = false;
  int passes = 0;

  /// When it was last rated; null when marked new since.
  DateTime? at;

  /// The streaks its rows may show. A streak says no time, so which of two
  /// rows shows is only certain after a write.
  Set<int> streaks = {};
  final mistakes = <String>[];
}

/// What the user did with one line, at home and in a copy taken away.
final class _Line {
  _Side home = _Side();
  _Side? away;
  DateTime? markedNew;
  final history = <String>[];

  _Side get side => away ?? home;

  /// The copy takes the place of the folder it was made from.
  void merge() {
    final away = this.away!;
    this.away = null;
    final (here, there) = (home.at ?? markedNew, away.at ?? markedNew);
    final later =
        !home.held ||
        (away.held && there != null && (here == null || there.isAfter(here)));
    final mistakes = [...home.mistakes, ...away.mistakes];
    final streaks = {...home.streaks, ...away.streaks};
    home = (later ? away : home)
      ..streaks = streaks
      ..mistakes.clear()
      ..mistakes.addAll(mistakes);
  }
}

final class _Chapter {
  _Chapter(this.place);

  /// Its place below Documents, with `/` between the parts.
  String place;
  bool deleted = false;
  final lines = {for (final id in _lineIds) id: _Line()};
}

const _lineIds = ['line_1', 'line, "2"', 'line_3'];

const _names = ['Main', 'Open, Closed', 'Sicilian – Najdorf', 'My "KID"', 'x'];

const _oldRoots = [
  r'C:\Users\old\Documents',
  r'\\server\share\Documents',
  '/home/somebody else/Documents',
  r'D:\studies\Documents',
  '/home/studies/Documents',
];

/// The real stores over a Documents folder that moves, and the model beside.
final class _World {
  _World._(this.root, this.documents);

  static Future<_World> create() async {
    final root = await Directory.systemTemp.createTemp('moved-training-');
    final world = _World._(root, Directory(p.join(root.path, 'Documents 0')));
    await world.documents.create();
    await Directory(p.join(root.path, 'Support')).create();
    for (final place in [
      'repertoires/KID/Main.pgn',
      'repertoires/KID/Benko.pgn',
      'repertoires/White/Main.pgn',
      'studies/Main.pgn',
    ]) {
      final file = File(world.at(place));
      await file.create(recursive: true);
      await file.writeAsString(oneGame('1. e4 {$place}'));
      world.chapters.add(_Chapter(place));
    }
    // Another Documents, still in place, holding the same names.
    final other = File(p.join(root.path, 'Other', 'repertoires/KID/Main.pgn'));
    await other.create(recursive: true);
    world._writeForeign(other.path);
    world.open();
    return world;
  }

  final Directory root;
  Directory documents;
  final chapters = <_Chapter>[];
  late PgnFileStore store;
  late TrainingStore training;
  var clock = 0;
  var offset = Duration.zero;
  var moves = 0;

  /// Where Documents was copied from, while the copy is in use.
  Directory? home;

  /// The rows of lines there are in the reviews and the streaks.
  final rows = {reviewsFile: 0, streaksFile: 0};

  /// By the computer's clock, never the same twice.
  DateTime now() => DateTime.utc(2026).add(offset + Duration(minutes: ++clock));

  /// Rows that belong to nothing here, by file: kept byte for byte.
  final foreign = <String, List<String>>{};

  Directory get support => Directory(p.join(root.path, 'Support'));

  String at(String place) =>
      p.joinAll([documents.path, ...p.posix.split(place)]);

  File file(String name) => File(p.join(documents.path, name));

  void open() {
    store = PgnFileStore(documents: documents, support: support);
    training = TrainingStore(
      documents,
      support: support,
      recovery: store.recovery,
    );
  }

  void _writeForeign(String other) {
    foreign
      ..[reviewsFile] = [
        '"$other","line_1",Main,2.5,1,,good,2027-01-01T00:00:00Z,77,0,false',
        '/home/x/Documents/repertoires/Gone/Main.pgn,line_1,Main,2.5,1,,good,,7,0,false',
        'torn,row',
      ]
      ..[streaksFile] = [
        '$other,line_1,4,77,1',
        r'"C:\x\repertoires\Gone\Main.pgn",line_1,4,7,1',
      ]
      ..[historyFile] = [
        '$other,line_1,2020-01-01T00:00:00.000Z,good,0,trainer',
        'not,a,row',
      ]
      ..[attemptsFile] = [
        '{ "repertoireId": ${jsonEncode(other)}, "future": 1 }',
        'torn',
      ];
    for (final MapEntry(key: name, value: rows) in foreign.entries) {
      file(name).writeAsStringSync(
        [if (name != attemptsFile) headerOf(name), ...rows, ''].join('\n'),
      );
    }
  }

  Future<void> run(_Step step) async {
    if (!const {
      _Kind.answer,
      _Kind.fail,
      _Kind.markNew,
      _Kind.clock,
    }.contains(step.kind)) {
      await _comeBack();
    }
    switch (step.kind) {
      case _Kind.markNew:
        await _markNew(step);
      case _Kind.clock:
        offset += Duration(days: const [400, -400, 30, -30][step.a % 4]);
      case _Kind.copyAway:
        await _copyAway();
      case _Kind.comeBack:
        break;
      case _Kind.answer:
        await _answer(step, wrong: false);
      case _Kind.fail:
        await _answer(step, wrong: true);
      case _Kind.relocate:
        final to = Directory(p.join(root.path, 'Documents ${++moves}'));
        documents = await documents.rename(to.path);
        open();
      case _Kind.otherSystem:
        _respell(_oldRoots[step.a % _oldRoots.length]);
        open();
      case _Kind.rename:
        await _rename(step);
      case _Kind.folder:
        await _moveFolder(step);
      case _Kind.delete:
        await _delete(step);
      case _Kind.restore:
        await _restore(step);
    }
  }

  /// Documents copied to another place, the first one still there, and the
  /// app opened on the copy. Rows naming the first are that one's.
  Future<void> _copyAway() async {
    final from = documents;
    final roots = [
      ..._oldRoots,
      for (var i = 0; i <= moves; i++) p.join(root.path, 'Documents $i'),
    ];
    // Everything written here by now, so the copy's rows all name the first.
    _spell((id) {
      for (final old in roots) {
        final style = old.contains(r'\') ? p.windows : p.posix;
        if (!style.isWithin(old, id)) continue;
        return p.joinAll([
          from.path,
          ...style.split(style.relative(id, from: old)),
        ]);
      }
      return null;
    });
    final to = Directory(p.join(root.path, 'Documents ${++moves}'));
    await _copy(from, to);
    home = from;
    documents = to;
    for (final chapter in chapters) {
      for (final line in chapter.lines.values) {
        line.away = _Side();
      }
    }
    open();
  }

  static Future<void> _copy(Directory from, Directory to) async {
    await to.create();
    await for (final entry in from.list()) {
      final at = p.join(to.path, p.basename(entry.path));
      if (entry is Directory) await _copy(entry, Directory(at));
      if (entry is File) await entry.copy(at);
    }
  }

  Future<void> _comeBack() async {
    final to = home;
    if (to == null) return;
    home = null;
    await to.delete(recursive: true);
    documents = await documents.rename(to.path);
    for (final chapter in chapters) {
      for (final line in chapter.lines.values) {
        line.merge();
      }
    }
    open();
  }

  List<_Chapter> get live => [
    for (final chapter in chapters)
      if (!chapter.deleted) chapter,
  ];

  _Chapter? _pick(List<_Chapter> from, int at) =>
      from.isEmpty ? null : from[at % from.length];

  /// A rating, or a wrong answer, given through the store as the trainer
  /// gives it: read, then written against what was read.
  Future<void> _answer(_Step step, {required bool wrong}) async {
    final chapter = _pick(live, step.a);
    if (chapter == null) return;
    final id = _lineIds[step.b % _lineIds.length];
    final line = chapter.lines[id]!;
    final source = at(chapter.place);
    final key = (source: source, id: id);
    final loaded = await training.read({source}) as ProgressLoaded;
    final now = this.now();
    final operation = ProgressOperation(sources: loaded.sources);
    if (wrong) {
      final result = await training.logAttempt(
        Attempt(
          key: key,
          ply: 2,
          fen: Fen.initial,
          played: 'a$clock',
          expected: 'e4',
          correct: false,
          phase: AttemptPhase.drilling,
          at: now,
        ),
        operation: operation,
      );
      expect(result, isA<ProgressWritten>());
      line.side.mistakes.add('a$clock');
      return;
    }
    _addRow(line.side);
    line.side
      ..passes += 1
      ..at = now
      ..streaks.add(clock);
    line.history.add(now.toIso8601String());
    final before = loaded.reviews[key];
    final streak = loaded.streaks[(line: key, ply: 4)];
    final result = await training.write(
      reviews: [
        (
          before: before,
          after: asWritten(
            (before ?? Review(key: key, lineName: id)).copyWith(
              passes: line.side.passes,
              lastRating: 'good',
              lastReviewed: now,
            ),
          ),
        ),
      ],
      streaks: [
        (
          before: streak,
          after: MoveStreak(key: key, ply: 4, streak: clock, learned: true),
        ),
      ],
      history: [
        HistoryRow(
          key: key,
          at: now,
          rating: 'good',
          mistake: false,
          kind: HistoryKind.trainer,
        ),
      ],
      operation: operation,
    );
    expect(result, isA<ProgressWritten>());
    final written = await training.read({source}) as ProgressLoaded;
    expect(written.streaks[(line: key, ply: 4)]?.streak, clock);
  }

  void _addRow(_Side side) {
    if (side.held) return;
    side.held = true;
    rows.updateAll((_, count) => count + 1);
  }

  /// A trained line marked new, as the trainer writes it.
  Future<void> _markNew(_Step step) async {
    final chapter = _pick(live, step.a);
    if (chapter == null) return;
    final id = _lineIds[step.b % _lineIds.length];
    final line = chapter.lines[id]!;
    if (line.side.at == null) return;
    final source = at(chapter.place);
    final loaded = await training.read({source}) as ProgressLoaded;
    final before = loaded.reviews[(source: source, id: id)]!;
    final now = this.now();
    final result = await training.write(
      reviews: [(before: before, after: asWritten(markedUnknown(before)))],
      history: [
        HistoryRow(
          key: before.key,
          at: now,
          rating: '',
          mistake: false,
          kind: HistoryKind.marked,
        ),
      ],
      operation: ProgressOperation(sources: loaded.sources),
    );
    expect(result, isA<ProgressWritten>());
    line.side.at = null;
    if (line.markedNew?.isBefore(now) ?? true) line.markedNew = now;
    line.history.add(now.toIso8601String());
  }

  /// The files as another machine sharing this folder would have left them:
  /// what it wrote names its own Documents, [as].
  void _respell(String as) {
    final windows = as.contains(r'\');
    String? there(String id) {
      if (!p.isWithin(documents.path, id)) return null;
      final parts = p.split(p.relative(id, from: documents.path));
      return (windows ? p.windows : p.posix).joinAll([as, ...parts]);
    }

    _spell(there);
  }

  /// Rewrites the chapter of every row that [there] has another for.
  void _spell(String? Function(String id) there) {
    for (final name in trainingParticipants) {
      final text = file(name).readAsStringSync();
      if (name == attemptsFile) {
        file(name).writeAsStringSync(
          [
            for (final line in text.split('\n'))
              if (decodeAttempt(line) case final attempt?
                  when there(attempt.key.source) != null)
                encodeAttempt(attemptUnder(attempt, there(attempt.key.source)!))
              else
                line,
          ].join('\n'),
        );
        continue;
      }
      final out = StringBuffer();
      for (final record in (readCsvRecords(text) as CsvParsed).records) {
        final id = dataCells(record)?.first;
        final next = id == null ? null : there(id);
        out
          ..write(
            next == null
                ? record.source
                : encodeCsvRecord([next, ...record.fields.skip(1)]),
          )
          ..write(record.terminator);
      }
      file(name).writeAsStringSync('$out');
    }
  }

  Future<Revision> _revision(String place) async =>
      (await probeDocument(at(place)) as FileFound).revision;

  Future<void> _rename(_Step step) async {
    final chapter = _pick(live, step.a);
    if (chapter == null) return;
    final to =
        '${p.posix.dirname(chapter.place)}/${_names[step.b % _names.length]}'
        '.pgn';
    if (File(at(to)).existsSync()) return;
    final result = await store.move(
      DocumentRef(at(chapter.place)),
      DocumentRef(at(to)),
      expected: await _revision(chapter.place),
    );
    expect(result, isA<Moved>());
    chapter.place = to;
  }

  Future<void> _moveFolder(_Step step) async {
    final chapter = _pick(live, step.a);
    if (chapter == null || !chapter.place.startsWith('repertoires/')) return;
    final from = p.posix.dirname(chapter.place);
    final to = 'repertoires/${_names[step.b % _names.length]}';
    if (Directory(at(to)).existsSync()) return;
    expect(await store.moveFolder(at(from), at(to)), isA<FolderMoved>());
    for (final other in chapters) {
      if (p.posix.isWithin(from, other.place)) {
        other.place = '$to/${p.posix.relative(other.place, from: from)}';
      }
    }
  }

  Future<void> _delete(_Step step) async {
    final chapter = _pick(live, step.a);
    if (chapter == null) return;
    final result = await store.delete(
      DocumentRef(at(chapter.place)),
      expected: await _revision(chapter.place),
    );
    chapter
      ..place = p
          .split(
            p.relative((result as Deleted).recoveredTo, from: documents.path),
          )
          .join('/')
      ..deleted = true;
  }

  Future<void> _restore(_Step step) async {
    final chapter = _pick([
      for (final chapter in chapters)
        if (chapter.deleted) chapter,
    ], step.a);
    if (chapter == null) return;
    final to =
        '${p.posix.dirname(p.posix.dirname(chapter.place))}/'
        'Restored ${step.b}.pgn';
    if (File(at(to)).existsSync()) return;
    final result = await store.move(
      DocumentRef(at(chapter.place)),
      DocumentRef(at(to)),
      expected: await _revision(chapter.place),
    );
    expect(result, isA<Moved>());
    chapter
      ..place = to
      ..deleted = false;
  }

  /// The laws, after every step.
  Future<void> check() async {
    // A deleted chapter's rows wait beside it, so it is asked for as well.
    final sources = {for (final chapter in chapters) at(chapter.place)};
    final loaded = await training.read(sources) as ProgressLoaded;
    final reviews = <LineKey, ({int passes, DateTime? at})>{};
    var streaks = 0;
    final history = <String, String>{};
    for (final chapter in chapters) {
      for (final MapEntry(key: id, value: line) in chapter.lines.entries) {
        final key = (source: at(chapter.place), id: id);
        final side = line.side;
        if (side.held) {
          reviews[key] = (passes: side.passes, at: side.at);
          final shown = loaded.streaks[(line: key, ply: 4)]?.streak;
          expect(side.streaks, contains(shown), reason: 'streak of $key');
          streaks++;
        }
        for (final time in line.history) {
          history[time] = '${chapter.place} $id';
        }
        expect(
          [
            for (final attempt in loaded.mistakes)
              if (attempt.key == key) attempt.played,
          ],
          side.mistakes,
          reason: 'mistakes of $key',
        );
      }
    }
    expect(
      {
        for (final r in loaded.reviews.values)
          r.key: (passes: r.passes, at: r.lastReviewed),
      },
      reviews,
      reason: 'reviews',
    );
    expect(loaded.streaks, hasLength(streaks), reason: 'streaks');
    _checkHistory(history);
    for (final MapEntry(key: name, value: count) in rows.entries) {
      _checkRows(name, count);
    }
  }

  List<CsvRecord> _records(String name) =>
      (readCsvRecords(file(name).readAsStringSync()) as CsvParsed).records;

  /// The history is only ever read by people, so its rows are looked at as
  /// they stand: each once, naming its chapter's present place in some
  /// spelling.
  void _checkHistory(Map<String, String> wanted) {
    final seen = <String, String>{};
    for (final record in _records(historyFile)) {
      final cells = dataCells(record);
      if (cells == null || foreign[historyFile]!.contains(record.source)) {
        continue;
      }
      expect(seen, isNot(contains(cells[2])), reason: 'a history row twice');
      final id = cells.first.replaceAll(r'\', '/');
      final chapter = chapters
          .where((c) => id.endsWith('/${c.place}'))
          .map((c) => c.place)
          .fold('', (a, b) => a.length > b.length ? a : b);
      seen[cells[2]] = '$chapter ${cells[1]}';
    }
    expect(seen, wanted, reason: 'history');
  }

  /// As many rows as lines were given one, beside the rows that belong to nothing here.
  void _checkRows(String name, int lines) {
    final text = file(name).readAsStringSync();
    expect(
      _records(name).where((record) => !record.isBlank).length,
      1 + foreign[name]!.length + lines,
      reason: 'rows in $name:\n$text',
    );
    for (final name in trainingParticipants) {
      final all = file(name).readAsStringSync().split('\n');
      for (final row in foreign[name]!) {
        expect(all.where((line) => line == row), hasLength(1), reason: row);
      }
    }
  }

  Future<void> dispose() => root.delete(recursive: true);
}

void main() {
  forAllAsync<List<_Step>>(
    'answers stay with their lines wherever Documents and its chapters go',
    commandLists(_steps, max: 14),
    (steps) async {
      final world = await _World.create();
      try {
        for (final step in steps) {
          await world.run(step);
          await world.check();
        }
      } finally {
        await world.dispose();
      }
    },
    runs: 40,
    // A line marked new, and one trained by a clock since set back, in a copy
    // that came back.
    regressionSeeds: const [806574, 806817],
    timeout: const Timeout(Duration(minutes: 30)),
  );
}
