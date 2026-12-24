import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_selection.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/book/gap_walk.dart';
import 'package:chess_auto_prep/workspace/book/replies.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_files.dart';
import '../support/scripted_store.dart';
import '../support/window_fixture.dart';
import '../workspace/gap_hunt_test.dart' show TwoPositions, chapter;

const sicilian =
    '// Color: White\n\n[Event "Sicilian"]\n[Result "*"]\n\n1. e4 c5 2. Nf3 *\n';

void main() {
  test(
    'unrelated commits and cursor movement preserve a gap walk and lesson',
    () async {
      final fixture = WindowFixture(maia: TwoPositions());
      addTearDown(fixture.dispose);
      fixture.store.documents[benkoMain] = Opened(
        chapter,
        scriptedRevision(chapter),
      );
      // In no book, as the one in use has only benko and KID.
      final aside = ref('Unrelated', 'Main');
      fixture.store.documents[aside] = Opened(
        sicilian,
        scriptedRevision(sicilian),
      );
      fixture.chapterFiles.listing = Repertoires([
        folder('benko', ['Main']),
        folder('Unrelated', ['Main']),
      ]);
      await fixture.parts.books.load();
      await fixture.library.refresh();
      await fixture.session.open(benkoMain);
      final workspace = fixture.parts.workspace;
      final trainer = fixture.parts.training.lines;
      trainer.selection
        ..enter(benkoMain)
        ..choose(TrainScope.repertoire);
      await trainer.reload();
      await pumpEventQueue();
      trainer.learn();
      final lesson = trainer.lesson;
      final walk = workspace.gaps.walk;
      expect(lesson, isNotNull);
      expect(walk, isNotNull);
      final unrelated = await fixture.parts.env.store.open(aside) as Opened;
      await fixture.parts.env.store.save(
        aside,
        '${unrelated.text}\n',
        expected: unrelated.revision,
        scope: const WholeDocument(),
      );
      await fixture.parts.catalog.synchronize();
      await pumpEventQueue();
      expect(trainer.lesson, same(lesson));
      expect(workspace.gaps.currentWalk, same(walk));
      fixture.session.cursor.goTo(NodePath.of([0]));
      await pumpEventQueue();
      expect(workspace.gaps.currentWalk, same(walk));
      expect(trainer.lesson, same(lesson));

      // A subsequent sibling commit must revoke authority immediately, while
      // the shared catalog's replacement listing is still held.
      fixture.chapterFiles.hold = true;
      fixture.chapterFiles.listing = Repertoires([
        folder('benko', ['Main', 'Sibling']),
        folder('Unrelated', ['Main']),
      ]);
      await fixture.parts.env.store.create(ref('benko', 'Sibling'), sicilian);
      expect(trainer.lesson, same(lesson), reason: 'its file is as it was');
      expect(workspace.gaps.currentWalk, isNull);
      expect(workspace.gaps.canNextGap, isFalse);
      // Let the affected trainer finish its pending-write barrier and begin
      // its held scope read before counting work caused by the next event.
      await pumpEventQueue();
      final reads = fixture.chapterFiles.listings;
      await fixture.parts.env.store.create(ref('Another', 'Main'), sicilian);
      await pumpEventQueue();
      // The cumulative catalog batch still contains the sibling event, but
      // its later unrelated admission must not restart these held reads.
      expect(fixture.chapterFiles.listings, reads);
      fixture.chapterFiles.hold = false;
      fixture.chapterFiles.releaseAll();
      await fixture.parts.catalog.synchronize();
      await pumpEventQueue();
      expect(trainer.state, isA<TrainerReady>());
      expect(workspace.gaps.currentWalk, isNotNull);
    },
  );

  test(
    'committed sibling delete and import update gaps and replies in place',
    () async {
      final fixture = WindowFixture(maia: TwoPositions());
      addTearDown(fixture.dispose);
      final sibling = ref('benko', 'Sicilian');
      fixture.store.documents[benkoMain] = Opened(
        chapter,
        scriptedRevision(chapter),
      );
      fixture.store.documents[sibling] = Opened(
        sicilian,
        scriptedRevision(sicilian),
      );
      fixture.chapterFiles.listing = Repertoires([
        folder('benko', ['Main', 'Sicilian']),
      ]);
      final workspace = fixture.parts.workspace;
      await fixture.library.refresh();
      await fixture.session.open(benkoMain);
      fixture.session.cursor.goTo(NodePath.of([0]));
      await pumpEventQueue();

      ReplyRow c5() => (workspace.replies.table as RepliesShown).rows
          .singleWhere((row) => row.uci == 'c7c5');
      bool missing() => workspace.gaps.walk!.gaps.whereType<MissingReply>().any(
        (gap) => gap.uci == 'c7c5',
      );

      expect(missing(), isFalse);
      expect(c5().elsewhere, 'Sicilian');
      final opened = fixture.session.chapter;
      fixture.chapterFiles.listing = Repertoires([
        folder('benko', ['Main']),
      ]);
      expect(
        await fixture.parts.env.store.delete(
          sibling,
          expected: scriptedRevision(sicilian),
        ),
        isA<Deleted>(),
      );
      await fixture.parts.catalog.synchronize();
      await pumpEventQueue();
      expect(fixture.session.chapter, same(opened));
      expect(missing(), isTrue);
      expect(c5().elsewhere, isNull);
      expect(c5().gap, isTrue);

      workspace.gaps.nextGap();
      expect(workspace.gaps.highlighted, isNotNull);
      fixture.chapterFiles.listing = Repertoires([
        folder('benko', ['Main', 'Sicilian']),
      ]);
      expect(
        await fixture.parts.env.store.create(sibling, sicilian),
        isA<Created>(),
      );
      await fixture.parts.catalog.synchronize();
      await pumpEventQueue();
      expect(fixture.session.chapter, same(opened));
      expect(missing(), isFalse);
      expect(workspace.gaps.highlighted, isNull);
      expect(c5().elsewhere, 'Sicilian');
      expect(c5().gap, isFalse);
    },
  );

  test('saving the open chapter does not read its siblings again', () async {
    final fixture = WindowFixture(maia: TwoPositions());
    addTearDown(fixture.dispose);
    final sibling = ref('benko', 'Sicilian');
    fixture.store.documents[benkoMain] = Opened(
      chapter,
      scriptedRevision(chapter),
    );
    fixture.store.documents[sibling] = Opened(
      sicilian,
      scriptedRevision(sicilian),
    );
    fixture.chapterFiles.listing = Repertoires([
      folder('benko', ['Main', 'Sicilian']),
    ]);
    final workspace = fixture.parts.workspace;
    await fixture.library.refresh();
    await fixture.session.open(benkoMain);
    fixture.session.cursor.goTo(NodePath.of([0]));
    await pumpEventQueue();
    ReplyRow c5() => (workspace.replies.table as RepliesShown).rows.singleWhere(
      (row) => row.uci == 'c7c5',
    );
    expect(c5().elsewhere, 'Sicilian');

    final opens = fixture.store.opens;
    fixture.session.cursor.goTo(NodePath.of([0, 0, 0]));
    fixture.session.playMove('b8c6');
    await pumpEventQueue();
    await fixture.parts.catalog.synchronize();
    await pumpEventQueue();
    fixture.session.playMove('f1b5');
    await pumpEventQueue();
    await fixture.parts.catalog.synchronize();
    await pumpEventQueue();
    expect(
      (fixture.store.documents[benkoMain]! as Opened).text,
      contains('3. Bb5'),
      reason: 'both moves were saved',
    );
    expect(fixture.store.opens, opens, reason: 'no sibling read again');
    expect(workspace.gaps.walk, isNotNull);
    fixture.session.cursor.goTo(NodePath.of([0]));
    await pumpEventQueue();
    expect(c5().elsewhere, 'Sicilian');
  });

  test('a write to the open file from outside the session reads what its '
      'other chapters answer', () async {
    final fixture = WindowFixture(maia: TwoPositions());
    addTearDown(fixture.dispose);
    const path = '/repertoires/benko/Course.pgn';
    const file = DocumentRef(path);
    String course(String sicilian) =>
        '// Color: White\n\n[Event "a"]\n[ChapterName "Open"]\n\n'
        '1. e4 e5 2. Nf3 *\n\n'
        '[Event "b"]\n[ChapterName "Sicilian"]\n\n$sicilian *\n';
    final before = course('1. e4 c5 2. Nf3');
    fixture.store.documents[file] = Opened(before, scriptedRevision(before));
    final open = ChapterRef.at(path, section: 'Open');
    fixture.chapterFiles.listing = Repertoires([
      RepertoireFolder(
        name: 'benko',
        path: '/repertoires/benko',
        modified: DateTime(2026),
        chapters: [
          open,
          ChapterRef.at(path, section: 'Sicilian'),
        ],
      ),
    ]);
    final workspace = fixture.parts.workspace;
    await fixture.library.refresh();
    await fixture.session.open(open);
    fixture.session.cursor.goTo(NodePath.of([0]));
    await pumpEventQueue();
    ReplyRow c5() => (workspace.replies.table as RepliesShown).rows.singleWhere(
      (row) => row.uci == 'c7c5',
    );
    expect(c5().elsewhere, 'Sicilian');

    await fixture.parts.env.store.save(
      file,
      course('1. d4 d5 2. c4'),
      expected: scriptedRevision(before),
      scope: const WholeDocument(),
    );
    await fixture.parts.catalog.synchronize();
    await pumpEventQueue();
    expect(c5().elsewhere, isNull);
    expect(c5().gap, isTrue);
  });

  test(
    'a sibling changed while another repertoire is open is read again',
    () async {
      final fixture = WindowFixture(maia: TwoPositions());
      addTearDown(fixture.dispose);
      final sibling = ref('benko', 'Sicilian');
      fixture.store.documents[benkoMain] = Opened(
        chapter,
        scriptedRevision(chapter),
      );
      fixture.store.documents[sibling] = Opened(
        sicilian,
        scriptedRevision(sicilian),
      );
      fixture.chapterFiles.listing = Repertoires([
        folder('benko', ['Main', 'Sicilian']),
        folder('KID', ['Main']),
      ]);
      final workspace = fixture.parts.workspace;
      await fixture.library.refresh();
      await fixture.session.open(benkoMain);
      await pumpEventQueue();
      bool missing() => workspace.gaps.walk!.gaps.whereType<MissingReply>().any(
        (gap) => gap.uci == 'c7c5',
      );
      expect(missing(), isFalse);

      await fixture.session.open(kidMain);
      await pumpEventQueue();
      // The Sicilian chapter stops answering 1.e4 c5 while KID is open.
      const queens =
          '// Color: White\n\n[Event "Sicilian"]\n[Result "*"]\n\n1. d4 d5 2. c4 *\n';
      expect(
        await fixture.parts.env.store.save(
          sibling,
          queens,
          expected: scriptedRevision(sicilian),
          scope: const WholeDocument(),
        ),
        isA<Saved>(),
      );
      await fixture.parts.catalog.synchronize();
      await pumpEventQueue();

      await fixture.session.open(benkoMain);
      await pumpEventQueue();
      expect(missing(), isTrue);
    },
  );
}
