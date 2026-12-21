// Training history when Documents moves as a whole: a new user name, another
// computer, a restored backup, one folder two machines write in turn. The
// four files come along still naming where the chapters were.
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/games_written.dart';
import 'package:chess_auto_prep/chess/training/records.dart';
import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:chess_auto_prep/storage/file_relocation.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/pgn_file_store.dart';
import 'package:chess_auto_prep/storage/training_progress.dart';
import 'package:chess_auto_prep/storage/training_rows.dart';
import 'package:chess_auto_prep/storage/training_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'store_fixture.dart';

const _windows = r'C:\Users\old\Documents\repertoires\KID\Main.pgn';
const _posix = '/home/old/Documents/repertoires/KID/Main.pgn';

String _review(
  String source, {
  String line = 'line',
  int passes = 3,
  String last = '2026-09-14T00:00:00.000Z',
}) => encodeReview(
  Review(
    key: (source: source, id: line),
    lineName: 'Mainline',
    intervalDays: 6,
    due: DateTime.utc(2026, 9, 20),
    lastRating: 'good',
    lastReviewed: DateTime.parse(last),
    passes: passes,
  ),
).join(',');

Attempt _wrong(String source, {String line = 'line'}) => Attempt(
  key: (source: source, id: line),
  ply: 2,
  fen: Fen.initial,
  played: 'd4',
  expected: 'e4',
  correct: false,
  phase: AttemptPhase.drilling,
  at: DateTime.utc(2026, 9, 14),
);

void main() {
  late StoreFixture disk;
  late DocumentRef kid;
  late Revision revision;
  late TrainingStore store;

  setUp(() async {
    disk = await StoreFixture.create();
    kid = disk.ref('repertoires/KID/Main.pgn');
    revision = await disk.put(kid, oneGame('1. d4'));
    store = TrainingStore(
      disk.documents,
      support: disk.support,
      recovery: disk.store.recovery,
    );
  });
  tearDown(() => disk.dispose());

  File file(String name) => File(p.join(disk.documents.path, name));

  void write({
    List<String> reviews = const [],
    List<String> streaks = const [],
    List<String> history = const [],
    List<String> attempts = const [],
  }) {
    String rows(String header, List<String> rows) =>
        [header, ...rows, ''].join('\n');
    file(reviewsFile).writeAsStringSync(rows(reviewsHeader, reviews));
    file(streaksFile).writeAsStringSync(rows(streaksHeader, streaks));
    file(historyFile).writeAsStringSync(rows(historyHeader, history));
    file(attemptsFile).writeAsStringSync([...attempts, ''].join('\n'));
  }

  Future<ProgressLoaded> read([DocumentRef? ref]) async =>
      await store.read({(ref ?? kid).path}) as ProgressLoaded;

  Future<ProgressWrite> rate(Review before, {DocumentRef? ref}) async {
    final loaded = await read(ref);
    return store.write(
      reviews: [
        (before: before, after: before.copyWith(passes: before.passes + 1)),
      ],
      operation: ProgressOperation(sources: loaded.sources),
    );
  }

  for (final (name, old) in [('Linux', _posix), ('Windows', _windows)]) {
    test('rows written under a $name Documents folder are read for the '
        'chapter at the same place', () async {
      write(
        reviews: [_review(old)],
        streaks: ['$old,line,4,2,1'],
        attempts: [encodeAttempt(_wrong(old))],
      );
      final loaded = await read();
      final key = (source: kid.path, id: 'line');
      expect(loaded.reviews[key]?.passes, 3);
      expect(loaded.streaks[(line: key, ply: 4)]?.learned, isTrue);
      expect(loaded.mistakes.single.key, key);
      expect(
        file(reviewsFile).readAsStringSync(),
        contains(old),
        reason: 'a read rewrites nothing',
      );
    });

    test('a write replaces the $name row and no other byte', () async {
      const other = '/home/old/Documents/repertoires/Gone/Main.pgn';
      write(
        reviews: [
          '"$other",line,"Quoted",2.5,6,,good,,3,1,false',
          _review(old),
        ],
      );
      final before = (await read()).reviews.values.single;
      expect(await rate(before), isA<ProgressWritten>());
      expect(
        file(reviewsFile).readAsStringSync(),
        [
          reviewsHeader,
          '"$other",line,"Quoted",2.5,6,,good,,3,1,false',
          _review(kid.path, passes: 4),
          '',
        ].join('\n'),
      );
    });

    test('a rename, a delete and a restore carry $name rows along in their '
        'own spelling', () async {
      write(
        reviews: [_review(old)],
        streaks: ['$old,line,4,2,1'],
        history: ['$old,line,2026-09-14T00:00:00.000Z,good,0,trainer'],
        attempts: [encodeAttempt(_wrong(old))],
      );
      final named = disk.ref('repertoires/KID/Classical.pgn');
      final moved =
          await disk.store.rename(kid, 'Classical.pgn', expected: revision)
              as Moved;
      expect((await read(named)).reviews.values.single.passes, 3);
      final renamed = old.replaceAll('Main.pgn', 'Classical.pgn');
      for (final name in trainingParticipants) {
        final text = file(name).readAsStringSync();
        final spelled = name == attemptsFile
            ? jsonEncode(renamed)
            : '$renamed,';
        expect(text, contains(spelled), reason: name);
        expect(text, isNot(contains('Main.pgn')), reason: name);
      }
      final deleted =
          await disk.store.delete(named, expected: moved.revision) as Deleted;
      final gone = DocumentRef(deleted.recoveredTo);
      expect(
        await disk.store.move(gone, kid, expected: await disk.revisionOf(gone)),
        isA<Moved>(),
      );
      final back = await read();
      expect(back.reviews.values.single.passes, 3);
      expect(back.streaks, hasLength(1));
      expect(back.mistakes, hasLength(1));
      expect(
        file(historyFile).readAsStringSync(),
        contains('$old,line,2026-09-14'),
      );
    });

    test('a folder moved carries the $name rows of its chapters', () async {
      write(reviews: [_review(old)]);
      expect(
        await disk.store.moveFolder(
          p.dirname(kid.path),
          p.join(disk.documents.path, 'repertoires', 'Indian'),
        ),
        isA<FolderMoved>(),
      );
      final moved = disk.ref('repertoires/Indian/Main.pgn');
      expect((await read(moved)).reviews.values.single.passes, 3);
    });

    test('a line moved to another chapter keeps its $name rows', () async {
      final benko = disk.ref('repertoires/Benko/Main.pgn');
      final target = await disk.put(benko, oneGame('1. d4 Nf6'));
      write(
        reviews: [
          _review(old),
          _review(old, line: 'stays'),
        ],
        streaks: ['$old,line,4,2,1'],
      );
      final result = await disk.store.savePair(
        DocumentEdit(
          ref: kid,
          text: oneGame('1. e4'),
          expected: revision,
          scope: GamesEdited(GamesWritten(rewritten: const {0})),
          movedLines: const {'line': 'line-2'},
        ),
        DocumentEdit(
          ref: benko,
          text: oneGame('1. d4 Nf6 2. c4'),
          expected: target,
          scope: GamesEdited(GamesWritten(rewritten: const {0})),
        ),
        operationId: 'pair-1',
      );
      expect(result, isA<Saved>());
      final there = await read(benko);
      expect(there.reviews.keys.single.id, 'line-2');
      expect(there.streaks.keys.single.line.id, 'line-2');
      expect((await read()).reviews.keys.single.id, 'stays');
    });
  }

  test('a row under the present spelling comes before older ones', () async {
    write(
      reviews: [
        _review(_posix, passes: 9, last: '2026-12-01T00:00:00.000Z'),
        _review(kid.path, passes: 1),
      ],
      streaks: ['$_posix,line,4,9,1', '${kid.path},line,4,1,0'],
    );
    final loaded = await read();
    expect(loaded.reviews.values.single.passes, 1);
    expect(loaded.streaks.values.single.streak, 1);
    expect(await rate(loaded.reviews.values.single), isA<ProgressWritten>());
    expect(
      file(reviewsFile).readAsStringSync(),
      contains(_review(_posix, passes: 9, last: '2026-12-01T00:00:00.000Z')),
      reason: 'the older row is kept as it is',
    );
  });

  test('of two older spellings the one reviewed last is read, written over '
      'and the other kept', () async {
    final stale = _review(_posix, passes: 1, last: '2026-09-01T00:00:00.000Z');
    write(
      reviews: [
        _review(_windows, passes: 5, last: '2026-10-01T00:00:00.000Z'),
        stale,
      ],
    );
    final before = (await read()).reviews.values.single;
    expect(before.passes, 5);
    expect(await rate(before), isA<ProgressWritten>());
    expect((await read()).reviews.values.single.passes, 6);
    expect(
      file(reviewsFile).readAsLinesSync(),
      containsAllInOrder([contains(kid.path), stale]),
    );
  });

  test('rows of a folder that is still there, or under no library, are left '
      'alone', () async {
    final copy = File(
      p.join(disk.root.path, 'Copy', 'repertoires', 'KID', 'Main.pgn'),
    )..createSync(recursive: true);
    write(
      reviews: [
        _review(copy.path),
        _review('/home/old/Downloads/KID/Main.pgn'),
        _review('repertoires/KID/Main.pgn'),
      ],
    );
    expect((await read()).reviews, isEmpty);
    final before = file(reviewsFile).readAsStringSync();
    await disk.store.rename(kid, 'Other.pgn', expected: revision);
    expect(file(reviewsFile).readAsStringSync(), before);
  });

  test('an old Documents path that now links to the new one is the same '
      'chapter', () async {
    final link = p.join(disk.root.path, 'Old');
    Link(link).createSync(disk.documents.path);
    write(reviews: [_review(p.join(link, 'repertoires', 'KID', 'Main.pgn'))]);
    expect((await read()).reviews.values.single.passes, 3);
  }, testOn: '!windows');

  test('a rename leaves rows for a spelling whose own new name is taken '
      'under the present one', () async {
    final gone = p.join(disk.root.path, 'Gone', 'repertoires', 'KID');
    File(p.join(gone, 'Other.pgn')).createSync(recursive: true);
    write(reviews: [_review(p.join(gone, 'Main.pgn'))]);
    await disk.store.rename(kid, 'Other.pgn', expected: revision);
    final other = disk.ref('repertoires/KID/Other.pgn');
    expect((await read(other)).reviews.values.single.passes, 3);
  });

  test('a move stopped before its training files finishes them for older '
      'spellings too', () async {
    write(reviews: [_review(_windows)]);
    final stopping = PgnFileStore(
      documents: disk.documents,
      support: disk.support,
      relocationHook: stopOnceAt(FileRelocationStep.document.name),
    );
    await stopping.rename(kid, 'Other.pgn', expected: revision);
    expect(file(reviewsFile).readAsStringSync(), contains(_windows));
    final other = disk.ref('repertoires/KID/Other.pgn');
    expect((await read(other)).reviews.values.single.passes, 3);
    expect(disk.unfinishedMoves(), isEmpty);
    expect(disk.quarantined(), isEmpty);
  });
}
