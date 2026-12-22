import 'dart:io';

import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' hide Saved;
import 'package:chess_auto_prep/storage/recovery_quarantine.dart';
import 'package:chess_auto_prep/storage/viewer_drafts.dart';
import 'package:chess_auto_prep/ui/status_bar.dart' show StatusAction;
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/document/draft_keeper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../storage/store_fixture.dart';
import '../support/big_chapter.dart';
import '../support/faulty_disk/fault_plan.dart';
import '../support/faulty_disk/faulty_disk.dart';
import '../support/faulty_disk/io_trace.dart';
import '../support/scripted_store.dart';
import '../support/viewer_fixture.dart';

/// One run of the app over the file: a session showing it game by game,
/// with the viewer's held edits, and the keeper watching it.
final class _Run {
  _Run(
    PgnDocumentStore store,
    ViewerDrafts drafts, {
    Duration delay = const Duration(milliseconds: 5),
  }) {
    saver = DocumentSaver(store, delay: Duration.zero);
    session = DocumentSession(store, saver)..holdsEdits = true;
    keeper = DraftKeeper(
      session: session,
      saver: saver,
      drafts: drafts,
      say: (sentence, {action, problem = true}) {
        said.add((sentence, action));
        problems.add(problem);
      },
      delay: delay,
    )..start();
  }

  late final DocumentSaver saver;
  late final DocumentSession session;
  late final DraftKeeper keeper;
  final said = <(String?, StatusAction?)>[];

  /// Whether each sentence [said] was said as a problem.
  final problems = <bool>[];

  StatusAction? get offer => said.lastOrNull?.$2;

  /// The process ends here: nothing is saved.
  void kill() {
    keeper.dispose();
    session.dispose();
    saver.dispose();
  }
}

Future<void> until(bool Function() done) async {
  for (var i = 0; i < 4000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue);
}

void main() {
  late Directory support;
  late ScriptedDocumentStore store;
  final ref = collectionRef('games');

  setUp(() {
    support = Directory.systemTemp.createTempSync('draft-keeper');
    store = ScriptedDocumentStore()
      ..documents[ref] = Opened(threeGameFile, scriptedRevision(threeGameFile));
  });
  tearDown(() => support.deleteSync(recursive: true));

  String onDisk() => (store.documents[ref]! as Opened).text;

  test('killed before saving, the edits are offered when the file opens '
      'again, restored as held edits and dropped once saved', () async {
    final drafts = ViewerDraftFiles(support);
    final first = _Run(store, drafts);
    await first.session.open(ref, game: 1);
    first.session
      ..cursor.goTo(NodePath.of(const [0, 0, 0, 0]))
      ..playMove('b1c3');
    expect(first.session.hasHeldEdits, isTrue);
    // The checkpoint is on disk before the process dies. Its folder appears
    // before the file in it, and the write takes as long as the disk does:
    // wait for the file, then for the keeper's turn to end.
    await until(() => _checkpoints(support).isNotEmpty);
    await first.keeper.settle();
    first.kill();
    expect(onDisk(), threeGameFile, reason: 'nothing reached the file');

    final second = _Run(store, ViewerDraftFiles(support));
    await second.session.open(ref, game: 0);
    await until(() => second.offer != null);
    expect(second.offer!.label, 'Restore unsaved edits');
    expect(second.said.last.$1, contains('earlier session'));
    second.offer!.onPressed();
    await until(() => second.session.hasHeldEdits);
    expect(second.session.game, 1, reason: 'back on the game edited');
    expect(second.session.tree!.mainLine.map((m) => m.san), [
      'd4',
      'Nf6',
      'c4',
      'e6',
      'Nc3',
    ]);
    expect(second.said.last.$1, isNull, reason: 'the offer is taken down');

    second.session.keepHeld();
    await until(() => onDisk().contains('Nc3'));
    await until(() => !File(_draftPath(support)).existsSync());
    expect(
      Directory('${support.path}/recovery-quarantine').existsSync(),
      isFalse,
      reason: 'the restored edits were the checkpoint, not newer ones',
    );
    second.kill();
  });

  test(
    'edits restored onto another game put the cursor at its start',
    () async {
      final drafts = _MemoryDrafts();
      final first = _Run(store, drafts);
      await first.session.open(ref, game: 1);
      first.session
        ..cursor.goTo(NodePath.of(const [0, 0, 0, 0]))
        ..playMove('b1c3');
      await first.keeper.settle();
      first.kill();

      final second = _Run(store, drafts);
      await second.session.open(ref, game: 0);
      second.session.cursor.goTo(NodePath.of(const [0, 0, 0, 0, 0]));
      expect(second.session.cursor.currentMove?.san, 'Bb5');
      await until(() => second.offer != null);
      second.offer!.onPressed();
      await until(() => second.session.hasHeldEdits);
      expect(second.session.game, 1);
      expect(second.session.cursor.value, const NodePath.root());
      expect(second.session.cursor.currentMove, isNull);
      second.session.cursor.forward();
      expect(second.session.cursor.currentMove?.san, 'd4');
      second.kill();
    },
  );

  test('renaming the file moves its checkpoint, and discarding leaves none '
      'under either name', () async {
    final drafts = _MemoryDrafts();
    final run = _Run(store, drafts);
    await run.session.open(ref, game: 0);
    run.session.setComment(NodePath.of(const [0]), 'A note');
    await until(() => drafts.kept.isNotEmpty);
    final renamed = collectionRef('games2');
    run.session.relocated(renamed);
    await run.keeper.settle();
    expect(drafts.kept.keys, [renamed.path]);
    expect(drafts.kept[renamed.path]!.text, contains('A note'));
    run.session.discardHeld();
    await until(() => drafts.kept.isEmpty);
    await run.keeper.settle();
    expect(drafts.kept, isEmpty);
    run.kill();
  });

  test('a renamed file whose new checkpoint cannot be written keeps the '
      'old one', () async {
    final drafts = _MemoryDrafts();
    final run = _Run(store, drafts);
    addTearDown(run.kill);
    await run.session.open(ref, game: 0);
    run.session.setComment(NodePath.of(const [0]), 'Held through rename');
    expect(await run.keeper.settle(), isNull);
    final old = drafts.kept[ref.path]!.text;
    expect(old, contains('Held through rename'));

    final renamed = collectionRef('games2');
    drafts.unwritablePath = renamed.path;
    run.session.relocated(renamed);
    expect(await run.keeper.settle(), isNotNull);
    expect(drafts.kept[ref.path]?.text, old);
  });

  test('a checkpoint that cannot be set aside is neither written over nor '
      'dropped', () async {
    final drafts = ViewerDraftFiles(support);
    final first = _Run(store, drafts);
    await first.session.open(ref, game: 0);
    first.session.setComment(NodePath.of(const [0]), 'Old note');
    await first.keeper.settle();
    first.kill();

    final checkpoint = (await drafts.find(ref.path))!.text;
    expect(checkpoint, contains('Old note'));
    // A file where the quarantine folder goes: nothing can be moved there.
    await File(p.join(support.path, quarantineFolder)).create();
    final next = _Run(store, drafts);
    addTearDown(next.kill);
    await next.session.open(ref, game: 0);
    await next.keeper.settle();
    expect(next.keeper.offered?.text, checkpoint);

    next.session.setComment(NodePath.of(const [0]), 'New note');
    expect(await next.keeper.settle(), isNotNull);
    expect((await drafts.find(ref.path))?.text, checkpoint);
    next.session.discardHeld();
    expect(await next.keeper.settle(), isNull);
    expect((await drafts.find(ref.path))?.text, checkpoint);
  });

  test('a later edit sets the old checkpoint aside once it can', () async {
    final drafts = ViewerDraftFiles(support);
    final run = _Run(store, drafts);
    addTearDown(run.kill);
    await run.session.open(ref, game: 0);
    final old = threeGameFile.replaceFirst('3. Bb5', '3. Bb5 {Older note}');
    await drafts.keep(
      ViewerDraft(
        path: ref.path,
        game: 0,
        revision: scriptedRevision(threeGameFile),
        text: old,
      ),
    );
    final obstruction = File(p.join(support.path, quarantineFolder));
    await obstruction.create();
    run.session.setComment(NodePath.of(const [0]), 'New note');
    expect(await run.keeper.kept(ref.path), isNotNull);
    expect((await drafts.find(ref.path))?.text, old);

    await obstruction.delete();
    run.session.setComment(NodePath.of(const [0]), 'Newer note');
    expect(await run.keeper.settle(), isNull);
    expect((await drafts.find(ref.path))?.text, contains('Newer note'));
    final quarantined = Directory(
      obstruction.path,
    ).listSync(recursive: true).whereType<File>().single;
    expect(quarantined.readAsStringSync(), contains('Older note'));
  });

  testWidgets('opening a scratch board with held edits reports no error', (
    tester,
  ) async {
    final drafts = _MemoryDrafts();
    final run = _Run(store, drafts);
    addTearDown(run.kill);
    await run.session.open(ref, game: 0);
    run.session.setComment(NodePath.of(const [0]), 'Parked note');
    expect(run.session.hasHeldEdits, isTrue);

    expect(await run.session.showAnalysisBoard(), isTrue);
    await run.keeper.settle();
    expect(tester.takeException(), isNull);
    expect(drafts.kept[ref.path]?.text, contains('Parked note'));
  });

  test('a failed checkpoint at the new name preserves both drafts', () async {
    final drafts = ViewerDraftFiles(support);
    final run = _Run(store, drafts);
    addTearDown(run.kill);
    await run.session.open(ref, game: 0);
    run.session.setComment(NodePath.of(const [0]), 'Moving note');
    expect(await run.keeper.settle(), isNull);

    final renamed = collectionRef('renamed');
    final other = ViewerDraft(
      path: renamed.path,
      game: 0,
      revision: scriptedRevision(threeGameFile),
      text: '1. d4 {Other note} *',
    );
    await drafts.keep(other);
    File(p.join(support.path, quarantineFolder)).writeAsStringSync('');
    run.session.relocated(renamed);
    expect(await run.keeper.settle(), contains('were not kept'));
    expect((await drafts.find(ref.path))?.text, contains('Moving note'));
    expect((await drafts.find(renamed.path))?.text, other.text);
  });

  test('discarding the edits forgets their copy', () async {
    final drafts = _MemoryDrafts();
    final run = _Run(store, drafts);
    await run.session.open(ref, game: 0);
    run.session.setComment(NodePath.of(const [0]), 'A note');
    await until(() => drafts.kept.isNotEmpty);
    run.session.discardHeld();
    await until(() => drafts.kept.isEmpty);
    run.kill();
  });

  test(
    'a large collection is kept as its games joined, byte for byte',
    () async {
      final big = bigChapter(games: 260);
      final bigRef = collectionRef('big');
      store.documents[bigRef] = Opened(big, scriptedRevision(big));
      final drafts = _MemoryDrafts();
      final run = _Run(store, drafts);
      await run.session.open(bigRef, game: 3);
      run.session.setComment(NodePath.of(const [0]), 'A note');
      final shown = run.session.retainedDraft!.shown;
      final file = shown.view?.file ?? shown.chapter;
      expect(file.lines.length, greaterThanOrEqualTo(200));
      await movesBeingRead(file.lines);
      await run.keeper.settle();
      final kept = drafts.kept[bigRef.path]!;
      expect(kept.text, writeChapter(file));
      expect(kept.text, contains('A note'));
      run.kill();
    },
  );

  test('a parked draft is kept only once its checkpoint is written', () async {
    final run = _Run(store, _MemoryDrafts());
    await run.session.open(ref, game: 0);
    run.session.setComment(NodePath.of(const [0]), 'A note');
    final parked = run.session.retainedDraft!;
    await run.keeper.settle();
    expect(await run.keeper.keeps(ref.path, parked), isTrue);
    run.kill();

    final refused = _Run(store, _RefusingDrafts());
    await refused.session.open(ref, game: 0);
    refused.session.setComment(NodePath.of(const [0]), 'A note');
    final unkept = refused.session.retainedDraft!;
    await refused.keeper.settle();
    expect(await refused.keeper.keeps(ref.path, unkept), isFalse);
    refused.kill();
  });

  test(
    'a checkpoint is not offered over edits made before the offer came',
    () async {
      final drafts = _MemoryDrafts();
      final first = _Run(store, drafts);
      await first.session.open(ref, game: 0);
      first.session.setComment(NodePath.of(const [0]), 'Old note');
      await first.keeper.settle();
      first.kill();

      final second = _Run(store, drafts);
      await second.session.open(ref, game: 0);
      second.session.setComment(NodePath.of(const [0]), 'New note');
      await second.keeper.settle();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(second.said.where((s) => s.$2 != null), isEmpty);
      second.kill();
    },
  );

  test('new edits on a file with an offered draft set the old one aside, '
      'whole', () async {
    final drafts = _MemoryDrafts()
      ..kept[ref.path] = ViewerDraft(
        path: ref.path,
        game: 0,
        revision: scriptedRevision(threeGameFile),
        text: threeGameFile.replaceFirst('3. Bb5', '3. Bc4'),
      );
    final run = _Run(store, drafts);
    await run.session.open(ref, game: 0);
    await until(() => run.offer != null);
    run.session.setComment(NodePath.of(const [0]), 'Newer');
    expect(run.keeper.offered, isNull);
    await until(() => drafts.kept[ref.path]?.text.contains('Newer') ?? false);
    expect(drafts.setAsideFor, [ref.path], reason: 'before the newer copy');
    run.kill();
  });

  test('an edit saved as it is made takes the offer down, and the old '
      'offer cannot put the checkpoint over it', () async {
    final drafts = _MemoryDrafts()
      ..kept[ref.path] = ViewerDraft(
        path: ref.path,
        game: 0,
        revision: scriptedRevision(threeGameFile),
        text: threeGameFile.replaceFirst('3. Bb5', '3. Bc4'),
      );
    final run = _Run(store, drafts);
    // Editing, as Study opens: every edit is saved as it is made.
    run.session.holdsEdits = false;
    await run.session.open(ref, game: 0);
    await until(() => run.offer != null);
    final offer = run.offer!;
    run.session.setComment(NodePath.of(const [0]), 'Typed');
    expect(run.keeper.offered, isNull);
    expect(run.said.last.$1, isNull, reason: 'the offer is taken down');
    offer.onPressed();
    await until(() => onDisk().contains('Typed'));
    await pumpEventQueue();
    expect(run.session.hasHeldEdits, isFalse);
    expect(onDisk(), contains('3. Bb5'));
    expect(run.session.tree!.mainLine.map((m) => m.san), contains('Bb5'));
    run.kill();
  });

  group('on disk', () {
    late StoreFixture disk;
    late ChapterRef games;
    late ChapterRef other;

    setUp(() async {
      disk = await StoreFixture.create();
      games = ChapterRef.at(
        p.join(disk.documents.path, 'pgn_collections', 'games.pgn'),
      );
      other = ChapterRef.at(
        p.join(disk.documents.path, 'pgn_collections', 'other.pgn'),
      );
      await disk.put(games, threeGameFile);
      await disk.put(other, threeGameFile);
    });
    tearDown(() => disk.dispose());

    _Run run({Duration delay = const Duration(hours: 1)}) =>
        _Run(disk.store, ViewerDraftFiles(disk.support), delay: delay);

    String fileText(ChapterRef ref) => File(ref.path).readAsStringSync();
    List<File> draftFiles() => _checkpoints(disk.support);

    /// The one checkpoint's text, or null while there is not exactly one. A
    /// poll runs while the keeper writes: a listing taken as a checkpoint is
    /// renamed over can miss it (btrfs does), and one set aside may be gone
    /// by the time it is read.
    String? checkpointText() {
      try {
        return draftFiles().singleOrNull?.readAsStringSync();
      } on PathNotFoundException {
        return null;
      }
    }

    List<File> quarantined() {
      final folder = Directory(p.join(disk.support.path, quarantineFolder));
      return folder.existsSync()
          ? folder.listSync(recursive: true).whereType<File>().toList()
          : const [];
    }

    test('a file renamed back after its new checkpoint failed keeps the '
        'checkpoint of its edits', () async {
      final app = run();
      addTearDown(app.kill);
      await app.session.open(games, game: 0);
      app.session.setComment(NodePath.of(const [0]), 'Before rename');
      expect(await app.keeper.settle(), isNull);
      final folder = draftFiles().single.parent.path;
      await FaultyDisk(disk.root).run(
        lastingFault(
          (op) =>
              op.kind == IoKind.publishReplace &&
              p.isWithin(folder, op.to ?? op.path),
          IoError.enospc,
        ),
        () async {
          app.session.relocated(collectionRef('renamed'));
          expect(await app.keeper.settle(), isNotNull);
        },
      );

      app.session.relocated(games);
      // Waits for the writes the rename asked for, and not for the next
      // checkpoint, which only rewrites the edits a second later.
      expect(await app.keeper.kept(other.path), isNull);
      expect(app.session.hasHeldEdits, isTrue);
      expect(checkpointText(), contains('Before rename'));
    });

    test('an edit made just before the window closes is kept: settling '
        'writes it before its second is up', () async {
      final first = run();
      await first.session.open(games, game: 0);
      first.session.setComment(NodePath.of(const [0]), 'Last second');
      expect(await first.keeper.settle(), isNull);
      expect(draftFiles(), hasLength(1));
      first.kill();
      expect(fileText(games), threeGameFile);

      final second = run();
      await second.session.open(games, game: 0);
      await until(() => second.offer != null);
      expect(second.offer!.label, 'Restore unsaved edits');
      second.kill();
    });

    test('taking the keeper down writes what is waiting', () async {
      final first = run();
      await first.session.open(games, game: 0);
      first.session.setComment(NodePath.of(const [0]), 'On the way down');
      first.kill();
      await until(() => draftFiles().isNotEmpty);
      expect(draftFiles().single.readAsStringSync(), contains('way down'));
    });

    test('a checkpoint that could not be written is named when settling, '
        'so the window asks before closing on the edits', () async {
      final app = _Run(
        disk.store,
        _RefusingDrafts(),
        delay: const Duration(hours: 1),
      );
      await app.session.open(games, game: 0);
      app.session.setComment(NodePath.of(const [0]), 'Nowhere to go');
      expect(
        await app.keeper.settle(),
        'Unsaved edits to games.pgn were not kept. The disk is full.',
      );
      app.kill();
    });

    test('a checkpoint left behind by a closed tab is offered when its file '
        'opens again, and is neither dropped nor overwritten unseen', () async {
      final app = run(delay: const Duration(milliseconds: 5));
      await app.session.open(games, game: 0);
      app.session.setComment(NodePath.of(const [0]), 'Parked note');
      // Another tab: the edits are parked there, then the tab is closed.
      await app.session.open(other, game: 0);
      await until(() => draftFiles().isNotEmpty);

      await app.session.open(games, game: 0);
      await until(() => app.offer != null);
      expect(app.offer!.label, 'Restore unsaved edits');
      expect(app.said.last.$1, isNot(contains('earlier session')));
      // Stepping to another game of the file keeps it.
      await app.session.open(games, game: 1);
      await app.keeper.settle();
      expect(draftFiles(), hasLength(1));
      expect(draftFiles().single.readAsStringSync(), contains('Parked note'));

      // New edits set it aside whole before they take its place.
      await until(() => app.offer != null);
      app.session.setComment(NodePath.of(const [0]), 'Fresh note');
      await until(() => checkpointText()?.contains('Fresh note') ?? false);
      expect(draftFiles().single.readAsStringSync(), isNot(contains('Parked')));
      expect(quarantined().single.readAsStringSync(), contains('Parked note'));
      app.kill();
    });

    test('opening another game of the file holding edits keeps the edits '
        'and their checkpoint', () async {
      final app = run(delay: const Duration(milliseconds: 5));
      await app.session.open(games, game: 0);
      app.session.setComment(NodePath.of(const [0]), 'Held note');
      await until(() => draftFiles().isNotEmpty);
      await app.session.open(games, game: 1);
      await app.keeper.settle();
      expect(app.session.hasHeldEdits, isTrue);
      expect(app.session.game, 1);
      expect(draftFiles().single.readAsStringSync(), contains('Held note'));
      app.kill();
    });

    test('a reread of the same file that drops held edits leaves their '
        'checkpoint and offers it back', () async {
      final app = run(delay: const Duration(milliseconds: 5));
      await app.session.open(games, game: 0);
      app.session.setComment(NodePath.of(const [0]), 'Held note');
      await until(() => draftFiles().isNotEmpty);
      // Shown merged they stay held; only Reload reads the file again.
      await app.session.open(games);
      expect(app.session.hasHeldEdits, isTrue);
      await app.session.reloadFromDisk();
      await app.keeper.settle();
      expect(app.session.hasHeldEdits, isFalse);
      expect(draftFiles().single.readAsStringSync(), contains('Held note'));
      await until(() => app.offer != null);
      expect(app.offer!.label, 'Restore unsaved edits');
      app.kill();
    });

    test('edits to a chapter with its games merged are kept and restored '
        'the same way', () async {
      final first = run(delay: const Duration(milliseconds: 5));
      await first.session.open(games);
      first.session.setComment(NodePath.of(const [0]), 'Builder note');
      await until(() => draftFiles().isNotEmpty);
      first.kill();

      final second = run();
      await second.session.open(games);
      await until(() => second.offer != null);
      second.offer!.onPressed();
      await until(() => second.session.hasHeldEdits);
      expect(second.session.game, isNull);
      expect(
        second.session.commentAt(NodePath.of(const [0])),
        contains('Builder note'),
      );
      second.session.discardHeld();
      expect(second.session.game, isNull);
      await second.keeper.settle();
      expect(draftFiles(), isEmpty);
      second.kill();
    });

    test('a file opened again at once, before the checkpoint its edits '
        'left is written, is still offered it', () async {
      final app = run();
      await app.session.open(games, game: 0);
      app.session.setComment(NodePath.of(const [0]), 'Parked note');
      // Leaving the file queues its checkpoint; it opens again without
      // waiting for the write.
      await app.session.open(other, game: 0);
      await app.session.open(games, game: 0);
      await until(() => app.offer != null);
      expect(app.offer!.label, 'Restore unsaved edits');
      app.kill();
    });

    test('edits parked in a tab and brought back by it replace their own '
        'checkpoint without setting it aside', () async {
      final app = run(delay: const Duration(milliseconds: 5));
      await app.session.open(games, game: 0);
      app.session.setComment(NodePath.of(const [0]), 'Parked note');
      final parked = app.session.retainedDraft!;
      await app.session.open(other, game: 0);
      await until(() => draftFiles().isNotEmpty);
      await app.session.open(games, game: 0);
      app.session.restoreDraft(parked);
      app.session.setComment(NodePath.of(const [0, 0]), 'More');
      await until(() => checkpointText()?.contains('More') ?? false);
      expect(quarantined(), isEmpty);
      app.kill();
    });

    test('a draft of a file changed since is saved as a copy, not restored '
        'over it, and the file still takes saves', () async {
      final first = run();
      await first.session.open(games, game: 0);
      first.session.setComment(NodePath.of(const [0]), 'Old draft note');
      await first.keeper.settle();
      first.kill();
      final changed = threeGameFile.replaceFirst('3. Bb5', '3. Bc4');
      await disk.replace(games, changed, await disk.revisionOf(games));

      final second = run();
      await second.session.open(games, game: 0);
      await until(() => second.offer != null);
      expect(second.said.last.$1, contains('changed since'));
      expect(second.offer!.label, 'Save them as a copy');
      second.offer!.onPressed();
      await until(() => second.said.last.$1?.startsWith('Saved') ?? false);
      expect(second.problems.last, isFalse, reason: 'the edits are safe');
      final copy = File(
        p.join(p.dirname(games.path), 'games unsaved edits.pgn'),
      );
      expect(copy.readAsStringSync(), contains('Old draft note'));
      expect(second.session.hasHeldEdits, isFalse);
      expect(fileText(games), changed);
      await until(() => draftFiles().isEmpty);

      second.session.setComment(NodePath.of(const [0]), 'New note');
      second.session.keepHeld();
      await until(() => fileText(games).contains('New note'));
      expect(fileText(games), contains('Bc4'));
      // The file lands a moment before the saver says so.
      await until(() => second.saver.state is Saved);
      second.kill();
    });

    /// An earlier session's checkpoint that this run once failed to set
    /// aside, offered again when [games] is opened anew.
    Future<_Run> offeredAfterFailedSetAside(File obstruction) async {
      final first = run();
      await first.session.open(games, game: 0);
      first.session.setComment(NodePath.of(const [0]), 'Old draft note');
      await first.keeper.settle();
      first.kill();

      await obstruction.create();
      final second = run();
      await second.session.open(games, game: 0);
      await until(() => second.offer != null);
      second.session.setComment(NodePath.of(const [0]), 'Discarded note');
      expect(await second.keeper.settle(), isNotNull);
      second.session.discardHeld();
      await second.keeper.settle();
      expect(checkpointText(), contains('Old draft note'));

      await second.session.open(other, game: 0);
      second.said.clear();
      await second.session.open(games, game: 0);
      await until(() => second.offer != null);
      return second;
    }

    test('an offered checkpoint saved as a copy is dropped, though setting '
        'it aside failed earlier in the run', () async {
      final obstruction = File(p.join(disk.support.path, quarantineFolder));
      final changed = threeGameFile.replaceFirst('3. Bb5', '3. Bc4');
      final app = await offeredAfterFailedSetAside(obstruction);
      addTearDown(app.kill);
      await disk.replace(games, changed, await disk.revisionOf(games));
      await app.session.open(other, game: 0);
      app.said.clear();
      await app.session.open(games, game: 0);
      await until(() => app.offer?.label == 'Save them as a copy');
      await obstruction.delete();

      app.offer!.onPressed();
      await until(() => app.said.last.$1?.startsWith('Saved') ?? false);
      await app.keeper.settle();
      expect(draftFiles(), isEmpty, reason: 'the copy holds those edits');
    });

    test('an offered checkpoint restored is this visit\'s to replace, though '
        'setting it aside failed earlier in the run', () async {
      final obstruction = File(p.join(disk.support.path, quarantineFolder));
      final app = await offeredAfterFailedSetAside(obstruction);
      addTearDown(app.kill);
      expect(app.offer!.label, 'Restore unsaved edits');

      app.offer!.onPressed();
      await until(() => app.session.hasHeldEdits);
      app.session.setComment(NodePath.of(const [0, 0]), 'More');
      expect(await app.keeper.settle(), isNull);
      expect(checkpointText(), contains('More'));
      app.session.keepHeld();
      await until(() => fileText(games).contains('Old draft note'));
      // The file lands a moment before the saver says so, and the
      // checkpoint goes after that.
      await until(() => draftFiles().isEmpty);
      await app.keeper.settle();
      expect(draftFiles(), isEmpty, reason: 'the edits are in the file');
    });
  });
}

String _draftPath(Directory support) {
  final files = _checkpoints(support);
  return files.isEmpty
      ? p.join(support.path, ViewerDraftFiles.folder, 'none')
      : files.single.path;
}

/// The checkpoints written whole; a write still staged is not one yet.
List<File> _checkpoints(Directory support) {
  final folder = Directory(p.join(support.path, ViewerDraftFiles.folder));
  if (!folder.existsSync()) return const [];
  return [
    for (final file in folder.listSync().whereType<File>())
      if (p.extension(file.path) == '.json') file,
  ];
}

final class _MemoryDrafts implements ViewerDrafts {
  final kept = <String, ViewerDraft>{};
  final setAsideFor = <String>[];

  /// A file whose checkpoint the disk will not take.
  String? unwritablePath;

  @override
  Future<void> keep(ViewerDraft draft, {ViewerDraft? previous}) async {
    if (draft.path == unwritablePath) {
      throw FileSystemException('Cannot write checkpoint', draft.path);
    }
    final current = kept[draft.path];
    if (current != null && !current.matches(previous)) {
      await setAside(draft.path);
    }
    kept[draft.path] = draft;
  }

  @override
  Future<ViewerDraft?> find(String path) async => kept[path];

  @override
  Future<void> drop(ViewerDraft draft) async {
    if (draft.matches(kept[draft.path])) kept.remove(draft.path);
  }

  @override
  Future<void> setAside(String path) async {
    setAsideFor.add(path);
    kept.remove(path);
  }
}

/// A disk that takes no checkpoint.
final class _RefusingDrafts implements ViewerDrafts {
  @override
  Future<void> keep(ViewerDraft draft, {ViewerDraft? previous}) async =>
      throw FileSystemException(
        'Cannot create file',
        draft.path,
        OSError('No space left on device', Platform.isWindows ? 112 : 28),
      );

  @override
  Future<ViewerDraft?> find(String path) async => null;

  @override
  Future<void> drop(ViewerDraft draft) async {}

  @override
  Future<void> setAside(String path) async {}
}
