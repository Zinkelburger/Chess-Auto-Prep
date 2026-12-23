import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/file_relocation.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/recovery_ledger.dart';
import 'package:chess_auto_prep/storage/recovery_quarantine.dart';
import 'package:chess_auto_prep/storage/training_records.dart' as training;
import 'package:chess_auto_prep/storage/training_rows.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/faulty_disk/fault_plan.dart';
import '../support/faulty_disk/faulty_disk.dart';
import '../support/faulty_disk/io_trace.dart';
import 'store_fixture.dart';

void main() {
  late StoreFixture fixture;
  late DocumentRef from;
  late DocumentRef to;
  late Revision revision;
  late Map<String, String?> before;
  late training.TrainingRepointPlan plan;
  late String booksBefore;
  const id = 'file-move-1';
  final documentText = oneGame('1. e4');

  File participant(String name) => File(p.join(fixture.documents.path, name));
  File books() => File(p.join(fixture.support.path, 'books.json'));
  File note() =>
      File(p.join(fixture.support.path, 'relocation-writes', '$id.json'));
  FileRelocations engine({FileRelocationStep? interrupt}) {
    var interrupted = false;
    return FileRelocations(
      documents: fixture.documents,
      support: fixture.support,
      testHook: interrupt == null
          ? null
          : (step) async {
              if (step == interrupt && !interrupted) {
                interrupted = true;
                throw StateError('interrupted at ${step.name}');
              }
            },
    );
  }

  List<File> quarantined() {
    final folder = Directory(
      p.join(fixture.support.path, 'recovery-quarantine'),
    );
    if (!folder.existsSync()) return const [];
    return folder.listSync(recursive: true).whereType<File>().toList();
  }

  Future<MoveResult> move(FileRelocations owner) =>
      owner.move(from, to, expected: revision, operationId: id);

  setUp(() async {
    fixture = await StoreFixture.create();
    from = fixture.ref('repertoires/Course/Before.pgn');
    to = fixture.ref('repertoires/Course/After.pgn');
    revision = await fixture.put(from, documentText);
    before = {
      reviewsFile:
          '\ufeffrepertoire_id,line_id,line_name,difficulty,interval_days,due_utc,last_rating,last_reviewed_utc,pass_count,fail_count,excluded\r\n'
          '${from.path},line,Mainline,2.5,1,2026-09-01T00:00:00Z,good,2026-08-31T00:00:00Z,2,0,false\r\n',
      streaksFile:
          'repertoire_id,line_id,move_index,correct_streak,learned\n${from.path},line,1,2,true\n',
      historyFile:
          'repertoire_id,line_id,timestamp_utc,rating,had_mistake,session_type\n${from.path},line,2026-08-31T00:00:00Z,good,false,trainer\n',
      attemptsFile:
          '${_attemptWithUnknownFields(from.path)}\n'
          '{ "repertoireId": "/unrelated.pgn", "unknown": 17 }\n',
    };
    for (final entry in before.entries) {
      await participant(entry.key).writeAsString(entry.value!);
    }
    plan = await training.TrainingRecords(fixture.documents).plan(from, to);
    booksBefore = _bookSnapshot();
    await books().writeAsString(booksBefore);
  });
  tearDown(() => fixture.dispose());

  Future<void> expectState({required bool moved}) async {
    expect(await File(from.path).exists(), !moved);
    expect(await File(to.path).exists(), moved);
    expect(
      await File(moved ? to.path : from.path).readAsString(),
      documentText,
    );
    for (final file in plan.files) {
      expect(
        await participant(file.name).readAsBytes(),
        utf8.encode((moved ? file.after : file.before)!),
      );
    }
    expect(
      await books().readAsString(),
      moved
          ? booksBefore.replaceFirst('Course/Before.pgn', 'Course/After.pgn')
          : booksBefore,
    );
  }

  Future<void> expectKeptTraining() async {
    for (final file in plan.files) {
      final backup = File(
        p.join(fixture.documents.path, '.cap-reference-history', id, file.name),
      );
      expect(await backup.readAsBytes(), utf8.encode(file.before!));
    }
  }

  for (final step in FileRelocationStep.values) {
    // The journal is written after `prepared`; a stop before it leaves
    // nothing to finish, and nothing moved.
    final recorded = step != FileRelocationStep.prepared;

    test(
      'interruption at ${step.name} finishes on the next start, once',
      () async {
        expect(await move(engine(interrupt: step)), isA<IoFailure>());
        await engine().recover();
        await expectState(moved: recorded);
        expect(await note().exists(), isFalse);
        await engine().recover();
        await expectState(moved: recorded);
        if (recorded) await expectKeptTraining();
      },
      skip: !Platform.isLinux,
    );

    test(
      'interruption at ${step.name} is finished by retrying the same move',
      () async {
        final owner = engine(interrupt: step);
        expect(await move(owner), isA<IoFailure>());
        expect(await move(owner), isA<Moved>());
        await expectState(moved: true);
        expect(await note().exists(), isFalse);
        // A second retry in the same process answers without writing.
        await participant(historyFile).writeAsString('later history');
        expect(await move(owner), isA<Moved>());
        expect(await participant(historyFile).readAsString(), 'later history');
        await expectKeptTraining();
      },
      skip: !Platform.isLinux,
    );
  }

  for (final unreadable in ['destination PGN', 'training file']) {
    test(
      'an unreadable $unreadable leaves a landed move for a later try',
      () async {
        expect(
          await move(engine(interrupt: FileRelocationStep.document)),
          isA<IoFailure>(),
        );
        final held = unreadable == 'destination PGN'
            ? to.path
            : participant(historyFile).path;
        await Process.run('chmod', ['000', held]);
        try {
          await engine().recover();
        } finally {
          await Process.run('chmod', ['644', held]);
        }
        expect(await note().exists(), isTrue);
        expect(quarantined(), isEmpty);
        for (final file in plan.files) {
          expect(
            await participant(file.name).readAsBytes(),
            utf8.encode(file.before!),
          );
        }
        await engine().recover();
        await expectState(moved: true);
        expect(await note().exists(), isFalse);
        expect(quarantined(), isEmpty);
        await expectKeptTraining();
      },
      skip: !Platform.isLinux || Platform.environment['USER'] == 'root'
          ? 'requires Linux permissions without root'
          : false,
    );
  }

  test(
    'an unreadable training file stops a recorded move before it lands, '
    'and it finishes once readable',
    () async {
      expect(
        await move(engine(interrupt: FileRelocationStep.intent)),
        isA<IoFailure>(),
      );
      final held = participant(reviewsFile).path;
      await Process.run('chmod', ['000', held]);
      try {
        await engine().recover();
      } finally {
        await Process.run('chmod', ['644', held]);
      }
      // Nothing moved while part of the move could not be read.
      await expectState(moved: false);
      expect(await note().exists(), isTrue);
      expect(quarantined(), isEmpty);
      await engine().recover();
      await expectState(moved: true);
      expect(await note().exists(), isFalse);
      expect(quarantined(), isEmpty);
    },
    skip: !Platform.isLinux || Platform.environment['USER'] == 'root'
        ? 'requires Linux permissions without root'
        : false,
  );

  test(
    'training trained between the plan and a restart is repointed as it is now',
    () async {
      expect(
        await move(engine(interrupt: FileRelocationStep.intent)),
        isA<IoFailure>(),
      );
      // Another copy of the app records a review of the chapter before this
      // one restarts.
      await participant(historyFile).writeAsString(
        '${before[historyFile]}'
        '${from.path},line,2026-09-01T00:00:00Z,good,false,trainer\n',
      );
      await engine().recover();
      expect(await File(from.path).exists(), isFalse);
      expect(await File(to.path).readAsString(), documentText);
      final history = await participant(historyFile).readAsLines();
      expect(history, hasLength(3));
      expect(history.skip(1), everyElement(startsWith('${to.path},')));
      expect(await note().exists(), isFalse);
      expect(quarantined(), isEmpty);
    },
    skip: !Platform.isLinux,
  );

  test('a move that stopped guarding and could not be moved aside never moves '
      'after a restart', () async {
    expect(
      await move(engine(interrupt: FileRelocationStep.intent)),
      isA<IoFailure>(),
    );
    final run = await FaultyDisk(fixture.root).run(
      lastingFault(
        (op) =>
            op.kind == IoKind.rename &&
            (op.to ?? '').contains(quarantineFolder),
        IoError.eacces,
      ),
      () => engine().stopGuarding(id),
    );
    expect(run.end, isA<Returned<void>>());
    expect(await note().exists(), isTrue);
    expect(await File(p.setExtension(note().path, '.aside')).exists(), isTrue);
    final ledger = RecoveryLedger.of(fixture.support);
    expect(ledger.owing(FileRelocations.journal, id)?.paths, isEmpty);

    // A restart, with nothing in the way now.
    await engine().recover();
    await expectState(moved: false);
    expect(await note().exists(), isFalse);
    expect(quarantined(), hasLength(1));
    expect(ledger.owing(FileRelocations.journal, id), isNull);
    await engine().recover();
    await expectState(moved: false);
  }, skip: !Platform.isLinux);

  test('books changed after the plan are repointed as they are now', () async {
    expect(
      await move(engine(interrupt: FileRelocationStep.intent)),
      isA<IoFailure>(),
    );
    final changed = booksBefore.replaceFirst('"Book"', '"Renamed book"');
    await books().writeAsString(changed);
    await engine().recover();
    expect(
      await books().readAsString(),
      changed.replaceFirst('Course/Before.pgn', 'Course/After.pgn'),
    );
  }, skip: !Platform.isLinux);

  for (final field in ['after', 'rowsChanged', 'extra', 'json']) {
    test(
      'an altered $field record is set aside and moves still work',
      () async {
        expect(
          await move(engine(interrupt: FileRelocationStep.intent)),
          isA<IoFailure>(),
        );
        final metadata =
            jsonDecode(await note().readAsString()) as Map<String, Object?>;
        switch (field) {
          case 'after':
            final files = metadata['training']! as List<Object?>;
            (files.first! as Map<String, Object?>)['after'] = 'forged';
          case 'rowsChanged':
            metadata['rowsChanged'] = 500;
          case 'extra':
            metadata['future'] = true;
        }
        final altered = field == 'json' ? '{not json' : jsonEncode(metadata);
        await note().writeAsString(altered);
        await engine().recover();
        await expectState(moved: false);
        expect(await note().exists(), isFalse);
        expect(await quarantined().single.readAsString(), altered);
        expect(await move(engine()), isA<Moved>());
        await expectState(moved: true);
      },
      skip: !Platform.isLinux,
    );
  }

  test(
    'a replaced source is not moved by a stale record, which is set aside',
    () async {
      expect(
        await move(engine(interrupt: FileRelocationStep.intent)),
        isA<IoFailure>(),
      );
      await File(from.path).rename('${from.path}.original');
      await File(from.path).writeAsString(documentText);
      await engine().recover();
      await expectState(moved: false);
      expect(await File('${from.path}.original').readAsString(), documentText);
      expect(await note().exists(), isFalse);
      expect(quarantined(), hasLength(1));
    },
    skip: !Platform.isLinux,
  );

  test(
    'a record made through a retargeted alias is set aside, not followed',
    () async {
      final alias = Link(p.join(fixture.root.path, 'Documents-alias'));
      await alias.create(fixture.documents.path);
      final aliasFrom = DocumentRef(
        p.join(alias.path, p.relative(from.path, from: fixture.documents.path)),
      );
      final aliasTo = DocumentRef(
        p.join(alias.path, p.relative(to.path, from: fixture.documents.path)),
      );
      final owner = FileRelocations(
        documents: Directory(alias.path),
        support: fixture.support,
        testHook: (step) async {
          if (step == FileRelocationStep.intent) {
            throw StateError('interrupted');
          }
        },
      );
      expect(
        await owner.move(
          aliasFrom,
          aliasTo,
          expected: revision,
          operationId: id,
        ),
        isA<IoFailure>(),
      );
      final foreign = await Directory(
        p.join(fixture.root.path, 'Foreign'),
      ).create();
      await alias.delete();
      await alias.create(foreign.path);
      await engine().recover();
      await expectState(moved: false);
      expect(await foreign.list().toList(), isEmpty);
      expect(quarantined(), hasLength(1));
      expect(await move(engine()), isA<Moved>());
      await expectState(moved: true);
    },
    skip: !Platform.isLinux,
  );

  for (final checkpoint in ['document', 'reviews']) {
    test(
      'SIGKILL after $checkpoint finishes the move on the next start',
      () async {
        final folder = await Directory(
          p.join(Directory.current.path, '.dart_tool'),
        ).createTemp('file-relocation-process-');
        addTearDown(() => folder.delete(recursive: true));
        final harness = await File(
          p.join(folder.path, 'relocate.dart'),
        ).writeAsString(_processDriver);
        final child = await _startChild(harness, fixture, from, to, checkpoint);
        addTearDown(child.close);
        expect(await File(from.path).exists(), isFalse);
        expect(await File(to.path).readAsString(), documentText);
        expect(
          (jsonDecode(await note().readAsString()) as Map)['state'],
          'committing',
        );
        expect(child.process.kill(ProcessSignal.sigkill), isTrue);
        await child.process.exitCode.timeout(const Duration(seconds: 10));
        await engine().recover();
        await expectState(moved: true);
        expect(await note().exists(), isFalse);
        await engine().recover();
        await expectState(moved: true);
      },
      skip: !Platform.isLinux,
      timeout: const Timeout(Duration(seconds: 90)),
    );
  }

  test(
    'completed retry does not overwrite later edits or reused source',
    () async {
      final owner = engine();
      expect(await move(owner), isA<Moved>());
      expect(await note().exists(), isFalse);
      await File(from.path).writeAsString(documentText);
      await File(to.path).writeAsString(oneGame('1. d4'));
      await participant(historyFile).writeAsString('later history');
      await books().writeAsString('{"later":true}');
      await owner.recover();
      expect(await move(owner), isA<Moved>());
      expect(await File(from.path).readAsString(), documentText);
      expect(await File(to.path).readAsString(), oneGame('1. d4'));
      expect(await participant(historyFile).readAsString(), 'later history');
      expect(await books().readAsString(), '{"later":true}');
    },
    skip: !Platform.isLinux,
  );

  // A new user name between the crash and the next start: the record names
  // folders that are gone, so it cannot be finished and must not stay in
  // the way of every later start either.
  test('a move left unfinished when Documents itself moved is set aside, '
      'and every file stays as it was', () async {
    expect(
      await move(engine(interrupt: FileRelocationStep.intent)),
      isA<IoFailure>(),
    );
    final moved = await fixture.documents.rename(
      p.join(fixture.root.path, 'Elsewhere'),
    );
    await FileRelocations(documents: moved, support: fixture.support).recover();
    expect(await note().exists(), isFalse);
    expect(quarantined(), isNotEmpty);
    expect(
      await File(
        p.join(moved.path, 'repertoires', 'Course', 'Before.pgn'),
      ).readAsString(),
      documentText,
    );
    for (final entry in before.entries) {
      expect(
        await File(p.join(moved.path, entry.key)).readAsBytes(),
        utf8.encode(entry.value!),
      );
    }
    expect(await books().readAsString(), booksBefore);
  });
}

String _attemptWithUnknownFields(String path) => jsonEncode({
  'repertoireId': path,
  'future': {
    'preserve': [1, 'two'],
  },
});

String _bookSnapshot() => jsonEncode({
  'version': 1,
  'future': {'preserve': true},
  'books': [
    {
      'id': 'book',
      'name': 'Book',
      'repertoires': <String>[],
      'chapters': [
        {'path': 'Course/Before.pgn', 'section': null, 'annotation': 7},
      ],
    },
  ],
});

Future<_Child> _startChild(
  File harness,
  StoreFixture fixture,
  DocumentRef from,
  DocumentRef to,
  String checkpoint,
) async {
  final process = await Process.start('dart', [
    'run',
    '--packages=${p.join(Directory.current.path, '.dart_tool', 'package_config.json')}',
    harness.path,
    fixture.documents.path,
    fixture.support.path,
    from.path,
    to.path,
    checkpoint,
  ], workingDirectory: Directory.current.path);
  final ready = Completer<void>();
  final diagnostics = StringBuffer();
  final output = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((line) {
        if (line == 'checkpoint durable' && !ready.isCompleted) {
          ready.complete();
        }
        diagnostics.writeln(line);
      });
  final errors = process.stderr
      .transform(utf8.decoder)
      .listen(diagnostics.write);
  unawaited(
    process.exitCode.then((code) {
      if (!ready.isCompleted) {
        ready.completeError(StateError('Child exited $code: $diagnostics'));
      }
    }),
  );
  final child = _Child(process, output, errors);
  try {
    await ready.future.timeout(const Duration(seconds: 60));
    return child;
  } on Object {
    await child.close();
    rethrow;
  }
}

final class _Child {
  _Child(this.process, this.output, this.errors);
  final Process process;
  final StreamSubscription<String> output;
  final StreamSubscription<String> errors;

  Future<void> close() async {
    process.kill(ProcessSignal.sigkill);
    await process.exitCode;
    await output.cancel();
    await errors.cancel();
  }
}

const _processDriver = r'''
import 'dart:convert';
import 'dart:io';
import 'package:chess_auto_prep/storage/document_probe.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/file_relocation.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';

Future<void> main(List<String> args) async {
  final from = DocumentRef(args[2]);
  final observed = await probeDocument(from.path) as FileFound;
  final owner = FileRelocations(
    documents: Directory(args[0]),
    support: Directory(args[1]),
    testHook: (step) async {
      if (step.name != args[4]) return;
      stdout.writeln('checkpoint durable');
      await stdin.transform(utf8.decoder).transform(const LineSplitter()).first;
    },
  );
  final result = await owner.move(from, DocumentRef(args[3]),
      expected: observed.revision, operationId: 'file-move-1');
  if (result is! Moved) throw StateError('Move failed before checkpoint: $result');
}
''';
