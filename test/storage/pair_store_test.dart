import 'dart:io';

import 'package:chess_auto_prep/chess/pgn/games_written.dart';
import 'package:chess_auto_prep/storage/compound_commit.dart';
import 'package:chess_auto_prep/storage/compound_write.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/document_repository.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/pgn_file_store.dart';
import 'package:chess_auto_prep/storage/training_rows.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'store_fixture.dart';

void main() {
  late StoreFixture disk;
  late DocumentEdit source;
  late DocumentEdit target;
  final before = oneGame('1. e4');
  final after = oneGame('1. d4');
  setUp(() async {
    disk = await StoreFixture.create();
    Future<DocumentEdit> edit(String name) async {
      final ref = disk.ref('repertoires/$name/Main.pgn');
      await disk.put(ref, before);
      return DocumentEdit(
        ref: ref,
        text: after,
        expected: await disk.revisionOf(ref),
        scope: GamesEdited(GamesWritten(rewritten: {0})),
      );
    }

    source = await edit('Source');
    target = await edit('Target');
  });
  tearDown(() => disk.dispose());

  DocumentEdit moving() => DocumentEdit(
    ref: source.ref,
    text: source.text,
    expected: source.expected,
    scope: source.scope,
    movedLines: const {'old': 'new'},
  );
  File progress() => File(p.join(disk.documents.path, streaksFile));
  String rows(String path, String id) =>
      '$streaksHeader\n$path,$id,0,3,1\nother,untouched,1,2,0\n';

  test(
    'line history follows a move and the whole transaction can be undone',
    () async {
      final original = rows(source.ref.path, 'old');
      await progress().writeAsString(original);
      final saved =
          await disk.store.savePair(moving(), target, operationId: 'history')
              as Saved;
      expect(await progress().readAsString(), rows(target.ref.path, 'new'));
      expect((saved.receipt.compound! as PairCommit).training, hasLength(4));
      final undone = await disk.store.save(
        source.ref,
        saved.receipt.before,
        expected: saved.receipt.committed,
        scope: RestoredVersion(inverse: saved.receipt.compound),
      );
      expect(undone, isA<Saved>());
      expect(await progress().readAsString(), original);
    },
  );

  test(
    'new training after a move prevents undo from overwriting progress',
    () async {
      await progress().writeAsString(rows(source.ref.path, 'old'));
      final saved =
          await disk.store.savePair(
                moving(),
                target,
                operationId: 'new-history',
              )
              as Saved;
      final later = rows(
        target.ref.path,
        'new',
      ).replaceFirst(',0,3,1', ',0,4,1');
      await progress().writeAsString(later);
      final undone = await disk.store.save(
        source.ref,
        saved.receipt.before,
        expected: saved.receipt.committed,
        scope: RestoredVersion(inverse: saved.receipt.compound),
      );
      expect(undone, isNot(isA<Saved>()));
      expect(await progress().readAsString(), later);
      expect(await File(source.ref.path).readAsString(), after);
    },
  );

  test('a line moves past a blank line left behind', () async {
    // Existing files can hold the header and a blank line once the last
    // review in them is gone.
    String reviews(String path, String id) =>
        '$reviewsHeader\n\n$path,$id,Mainline,2.50,6.00,'
        '2026-09-20T00:00:00.000Z,good,2026-09-14T00:00:00.000Z,3,1,false\n';
    final file = File(p.join(disk.documents.path, reviewsFile));
    await file.writeAsString(reviews(source.ref.path, 'old'));
    expect(
      await disk.store.savePair(moving(), target, operationId: 'blank'),
      isA<Saved>(),
    );
    expect(await file.readAsString(), reviews(target.ref.path, 'new'));
  });

  for (final step in [
    CompoundWriteStep.document,
    CompoundWriteStep.secondaryDocument,
    CompoundWriteStep.training,
  ]) {
    test('line history recovers with both PGNs after ${step.name}', () async {
      await progress().writeAsString(rows(source.ref.path, 'old'));
      final interrupted = PgnFileStore(
        documents: disk.documents,
        support: disk.support,
        compoundHook: (at) async {
          if (at == step) throw StateError('interrupted');
        },
      );
      expect(
        await interrupted.savePair(
          moving(),
          target,
          operationId: 'recover-progress',
        ),
        isA<IoFailure>(),
      );
      final restarted = PgnFileStore(
        documents: disk.documents,
        support: disk.support,
      );
      expect(
        await restarted.savePair(
          moving(),
          target,
          operationId: 'recover-progress',
        ),
        isA<Saved>(),
      );
      expect(await progress().readAsString(), rows(target.ref.path, 'new'));
      expect(await File(source.ref.path).readAsString(), after);
      expect(await File(target.ref.path).readAsString(), after);
    });
  }

  test('a retry while the pair is half published is still owed, not a '
      'conflict', () async {
    var failing = true;
    final store = PgnFileStore(
      documents: disk.documents,
      support: disk.support,
      compoundHook: (at) async {
        if (failing && at == CompoundWriteStep.document) {
          throw StateError('disk full');
        }
      },
    );
    for (var attempt = 0; attempt < 2; attempt++) {
      expect(
        await store.savePair(source, target, operationId: 'half'),
        isA<IoFailure>(),
      );
      expect(await File(source.ref.path).readAsString(), after);
      expect(await File(target.ref.path).readAsString(), before);
    }
    failing = false;
    expect(
      await store.savePair(source, target, operationId: 'half'),
      isA<Saved>(),
    );
    expect(await File(target.ref.path).readAsString(), after);
  });

  test(
    'malformed or colliding history refuses before either PGN is changed',
    () async {
      for (final invalid in [
        'not a training file',
        rows(target.ref.path, 'new'),
      ]) {
        await progress().writeAsString(invalid);
        expect(
          await disk.store.savePair(
            moving(),
            target,
            operationId: 'refuse-history',
          ),
          isA<SaveRefused>(),
        );
        expect(await progress().readAsString(), invalid);
        expect(await File(source.ref.path).readAsString(), before);
        expect(disk.keptTexts(source.ref), isEmpty);
      }
    },
  );

  test('an unreadable answer about another chapter rides along a line move, '
      'and one naming the moved chapter refuses it', () async {
    final attempts = File(p.join(disk.documents.path, attemptsFile));
    String answer(String path, String id) =>
        '{"repertoireId":"$path","lineId":"$id","moveIndex":0}';
    // Cut short, as a sync conflict or an interrupted writer leaves them.
    final torn = answer('/elsewhere.pgn', 'x').split(',"moveIndex"').first;
    final naming = answer(source.ref.path, 'x').split(',"moveIndex"').first;
    await attempts.writeAsString(
      '$naming\n${answer(source.ref.path, 'old')}\n',
    );
    expect(
      await disk.store.savePair(moving(), target, operationId: 'refuse-torn'),
      isA<SaveRefused>(),
    );
    expect(await File(source.ref.path).readAsString(), before);
    await attempts.writeAsString('$torn\n${answer(source.ref.path, 'old')}\n');
    expect(
      await disk.store.savePair(moving(), target, operationId: 'torn'),
      isA<Saved>(),
    );
    expect(
      await attempts.readAsString(),
      '$torn\n${answer(target.ref.path, 'new')}\n',
    );
  });

  test('one receipt commits and undoes both files with both backups', () async {
    final result = await disk.store.savePair(
      source,
      target,
      operationId: 'pair',
    );
    expect(result, isA<Saved>());
    for (final edit in [source, target]) {
      expect(await File(edit.ref.path).readAsString(), after);
      expect(disk.keptTexts(edit.ref), [before]);
    }
    final receipt = (result as Saved).receipt;
    expect(receipt.committed.nativeIdentity, isNotNull);
    final undone = await disk.store.save(
      source.ref,
      receipt.before,
      expected: receipt.committed,
      scope: RestoredVersion(inverse: receipt.compound),
    );
    expect(undone, isA<Saved>());
    for (final edit in [source, target]) {
      expect(await File(edit.ref.path).readAsString(), before);
      expect(disk.keptTexts(edit.ref), [before, after]);
    }
  });

  for (final second in [false, true]) {
    test(
      'stale ${second ? 'target' : 'source'} changes neither participant',
      () async {
        final changed = second ? target : source;
        await File(changed.ref.path).writeAsString(oneGame('1. c4'));
        final result = await disk.store.savePair(
          source,
          target,
          operationId: 'stale',
        );
        // Which of the two changed is part of the answer.
        expect(
          result,
          second ? isA<OtherConflict>() : isNot(isA<OtherConflict>()),
        );
        expect(result, isA<Conflict>());
        expect(
          await File((second ? source : target).ref.path).readAsString(),
          before,
        );
        expect(disk.keptTexts(source.ref), isEmpty);
        expect(disk.keptTexts(target.ref), isEmpty);
      },
    );
  }

  test(
    'invalid secondary scope refuses before keeping or writing either file',
    () async {
      final invalid = DocumentEdit(
        ref: target.ref,
        text: target.text,
        expected: target.expected,
        scope: GamesEdited(GamesWritten()),
      );
      expect(
        await disk.store.savePair(source, invalid, operationId: 'scope'),
        isA<SaveRefused>(),
      );
      for (final edit in [source, target]) {
        expect(await File(edit.ref.path).readAsString(), before);
        expect(disk.keptTexts(edit.ref), isEmpty);
      }
    },
  );

  test(
    'equal-content replaced target fails its captured native observation',
    () async {
      await File(target.ref.path).rename('${target.ref.path}.kept');
      await File(target.ref.path).writeAsString(before);
      expect(
        await disk.store.savePair(source, target, operationId: 'identity'),
        isA<Conflict>(),
      );
      expect(await File(source.ref.path).readAsString(), before);
    },
  );

  test('undo refuses a changed target before changing source', () async {
    final saved =
        await disk.store.savePair(source, target, operationId: 'inverse')
            as Saved;
    await File(target.ref.path).writeAsString(oneGame('1. c4'));
    final result = await disk.store.save(
      source.ref,
      saved.receipt.before,
      expected: saved.receipt.committed,
      scope: RestoredVersion(inverse: saved.receipt.compound),
    );
    expect(
      result,
      isA<RestoreRefused>().having(
        (r) => r.why,
        'why',
        RestoreProblem.otherFileChanged,
      ),
    );
    expect(await File(source.ref.path).readAsString(), after);
    expect(await File(target.ref.path).readAsString(), oneGame('1. c4'));
  });

  test(
    'a lost acknowledgement retries in the same process without replacing later data',
    () async {
      final interrupted = PgnFileStore(
        documents: disk.documents,
        support: disk.support,
        compoundHook: (step) async {
          if (step == CompoundWriteStep.completed) {
            throw StateError('lost acknowledgement');
          }
        },
      );
      expect(
        await interrupted.savePair(source, target, operationId: 'retry'),
        isA<IoFailure>(),
      );
      await File(source.ref.path).delete();
      await File(target.ref.path).writeAsString(oneGame('1. c4'));
      final retry = await interrupted.savePair(
        source,
        target,
        operationId: 'retry',
      );
      expect(retry, isA<Saved>());
      expect(await File(source.ref.path).exists(), isFalse);
      expect(await File(target.ref.path).readAsString(), oneGame('1. c4'));
      final changed = DocumentEdit(
        ref: target.ref,
        text: before,
        expected: target.expected,
        scope: target.scope,
      );
      expect(
        await interrupted.savePair(source, changed, operationId: 'retry'),
        isA<SaveRefused>(),
      );

      // Another store of the same profile in this process knows the save
      // finished too, and its retry changes nothing.
      expect(
        await disk.store.savePair(source, target, operationId: 'retry'),
        isA<Saved>(),
      );
      expect(await File(source.ref.path).exists(), isFalse);
      expect(await File(target.ref.path).readAsString(), oneGame('1. c4'));
    },
  );
  test(
    'configured root alias supports paired save and inverse backup ownership',
    () async {
      final alias = Directory('${disk.root.path}/alias');
      await Link(alias.path).create(disk.documents.path);
      final store = DocumentRepository(
        PgnFileStore(documents: alias, support: disk.support),
      );
      addTearDown(store.dispose);
      final paths = <String>[];
      store.addListener(() => paths.add(store.lastChange!.path));
      DocumentEdit aliased(DocumentEdit edit) => DocumentEdit(
        ref: DocumentRef(
          edit.ref.path.replaceFirst(disk.documents.path, alias.path),
        ),
        text: edit.text,
        expected: edit.expected,
        scope: edit.scope,
      );
      final result =
          await store.savePair(
                aliased(source),
                aliased(target),
                operationId: 'alias',
              )
              as Saved;
      expect(
        await store.save(
          aliased(source).ref,
          result.receipt.before,
          expected: result.receipt.committed,
          scope: RestoredVersion(inverse: result.receipt.compound),
        ),
        isA<Saved>(),
      );
      expect(paths, [
        aliased(source).ref.path,
        aliased(target).ref.path,
        aliased(source).ref.path,
        aliased(target).ref.path,
      ]);
      expect(await File(source.ref.path).readAsString(), before);
      expect(await File(target.ref.path).readAsString(), before);
    },
  );

  test('same file through distinct spellings is refused', () async {
    final duplicate = DocumentEdit(
      ref: source.ref,
      text: target.text,
      expected: source.expected,
      scope: target.scope,
    );
    expect(
      await disk.store.savePair(source, duplicate, operationId: 'same'),
      isA<SaveRefused>(),
    );
    expect(await File(source.ref.path).readAsString(), before);
    expect(disk.keptTexts(source.ref), isEmpty);
  });

  test('a pair refuses an edit outside the documents folder or one that '
      'undoes another pair, before touching either file', () async {
    final outside = File(p.join(disk.root.path, 'outside', 'Main.pgn'));
    await outside.parent.create(recursive: true);
    await outside.writeAsString(before);
    final stray = DocumentEdit(
      ref: DocumentRef(outside.path),
      text: after,
      expected: await disk.revisionOf(DocumentRef(outside.path)),
      scope: target.scope,
    );
    final saved =
        await disk.store.savePair(source, target, operationId: 'undone')
            as Saved;
    final undoing = DocumentEdit(
      ref: source.ref,
      text: saved.receipt.before,
      expected: saved.receipt.committed,
      scope: RestoredVersion(inverse: saved.receipt.compound),
    );
    for (final (name, edits) in [
      ('outside', (source, stray)),
      ('undo', (undoing, target)),
    ]) {
      final result = await disk.store.savePair(
        edits.$1,
        edits.$2,
        operationId: 'refused-$name',
      );
      expect(result, isA<SaveRefused>(), reason: name);
      expect(
        (result as SaveRefused).detail,
        'The pair must name two managed PGN edits.',
      );
    }
    expect(await outside.readAsString(), before);
    for (final edit in [source, target]) {
      expect(await File(edit.ref.path).readAsString(), after);
    }
  });

  test('a pair naming a file by a path with .. in it is refused', () async {
    final roundabout = DocumentEdit(
      ref: DocumentRef(
        p.join(p.dirname(source.ref.path), '..', 'Source', 'Main.pgn'),
      ),
      text: source.text,
      expected: source.expected,
      scope: source.scope,
    );
    expect(
      await disk.store.savePair(roundabout, target, operationId: 'dots'),
      isA<IoFailure>(),
    );
    for (final edit in [source, target]) {
      expect(await File(edit.ref.path).readAsString(), before);
    }
  });

  test('through a configured root alias, line history spelled by the real '
      'folder follows the move', () async {
    final alias = Directory('${disk.root.path}/alias');
    await Link(alias.path).create(disk.documents.path);
    final store = PgnFileStore(documents: alias, support: disk.support);
    DocumentEdit aliased(DocumentEdit edit) => DocumentEdit(
      ref: DocumentRef(
        edit.ref.path.replaceFirst(disk.documents.path, alias.path),
      ),
      text: edit.text,
      expected: edit.expected,
      scope: edit.scope,
      movedLines: edit.movedLines,
    );
    await progress().writeAsString(rows(source.ref.path, 'old'));
    expect(
      await store.savePair(
        aliased(moving()),
        aliased(target),
        operationId: 'alias-history',
      ),
      isA<Saved>(),
    );
    expect(await progress().readAsString(), rows(target.ref.path, 'new'));
  });

  test(
    'pair undo sends both committed resource changes to observers',
    () async {
      final repository = DocumentRepository(disk.store);
      addTearDown(repository.dispose);
      final changes = <String>[];
      repository.addListener(() => changes.add(repository.lastChange!.path));
      final result =
          await repository.savePair(source, target, operationId: 'observed')
              as Saved;
      expect(changes, [source.ref.path, target.ref.path]);
      changes.clear();
      expect(
        await repository.save(
          source.ref,
          result.receipt.before,
          expected: result.receipt.committed,
          scope: RestoredVersion(inverse: result.receipt.compound),
        ),
        isA<Saved>(),
      );
      expect(changes, [source.ref.path, target.ref.path]);
    },
  );
  test(
    'a forged secondary inverse cannot restore an unrelated kept version',
    () async {
      final saved =
          await disk.store.savePair(source, target, operationId: 'auth')
              as Saved;
      final real = saved.receipt.compound! as PairCommit;
      final forged = PairCommit(
        id: real.id,
        primary: real.primary,
        secondary: CompoundDocument(
          path: real.secondary.path,
          before: oneGame('1. c4'),
          after: real.secondary.after,
        ),
      );
      expect(
        await disk.store.save(
          source.ref,
          saved.receipt.before,
          expected: saved.receipt.committed,
          scope: RestoredVersion(inverse: forged),
        ),
        isA<RestoreRefused>(),
      );
      expect(await File(source.ref.path).readAsString(), after);
      expect(await File(target.ref.path).readAsString(), after);
    },
  );
}
