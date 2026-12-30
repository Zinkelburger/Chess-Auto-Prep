import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' show Opened;
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';
import '../support/window_fixture.dart';

const _course = '''
// Color: White

[Event "Ruy"]
[ChapterName "Open games"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 *

[Event "Alapin"]
[ChapterName "Sicilian"]

1. e4 c5 2. c3 *
''';

/// A tab of a course file's chapter every line of which was deleted on Read.
void main() {
  const path = '/repertoires/Course/Course.pgn';
  final file = ChapterRef.at(path);
  final open = ChapterRef.at(path, section: 'Open games');
  final sicilian = ChapterRef.at(path, section: 'Sicilian');
  late WindowFixture w;

  setUp(() {
    w = WindowFixture();
    w.store.documents[file] = Opened(_course, scriptedRevision(_course));
  });
  tearDown(() => w.dispose());

  /// The chapter up is the one the session, its tab and the trainer name.
  void agree(ChapterRef ref, String move) {
    expect(w.session.source, ref);
    expect(w.session.chapter!.name, ref.section);
    expect(w.session.shown!.view!.section, ref.section);
    expect(w.session.tree!.nodeAt(NodePath.of([0, 0]))!.san, move);
    expect(w.requests.documents.tabs.selected, ref);
    expect(w.session.savedChapter!.name, ref.section);
  }

  Future<void> emptyTheSicilian() async {
    await w.requests.open(open);
    await w.requests.open(sicilian);
    agree(sicilian, 'c5');
    w.session.holdsEdits = true;
    deleteLine(w.session, 0);
    await pumpEventQueue();
    agree(open, 'e5');
    await w.requests.open(kidMain);
    expect(w.session.source, kidMain);
  }

  /// The edits are still there, on the chapter that has lines.
  Future<void> stillHeld() async {
    await w.requests.documents.select(open);
    agree(open, 'e5');
    expect(w.session.hasHeldEdits, isTrue);
    expect((w.store.documents[file] as Opened).text, _course);
    await w.session.undo();
    agree(sicilian, 'c5');
  }

  test('undoing the last held edit goes to its chapter with nothing held, '
      'whichever tab was up', () async {
    await w.requests.open(open);
    await w.requests.open(sicilian);
    w.session.holdsEdits = true;
    w.session.setComment(NodePath.of(const [0]), 'Best by test');
    await w.requests.open(open);
    agree(open, 'e5');
    expect(w.session.hasHeldEdits, isTrue);
    await w.session.undo();
    await pumpEventQueue();
    agree(sicilian, 'c5');
    expect(w.session.hasHeldEdits, isFalse);
    expect(w.session.canRedo, isTrue);
    await w.requests.open(kidMain);
    await w.requests.documents.select(open);
    expect(w.session.hasHeldEdits, isFalse);
  });

  for (final (how, bringBack) in [
    ('its tab', () => w.requests.documents.select(sicilian)),
    ('the list', () => w.requests.open(sicilian)),
  ]) {
    test('is not shown as another chapter when $how asks for it', () async {
      await emptyTheSicilian();
      await bringBack();
      await pumpEventQueue();
      expect(w.session.source, kidMain);
      expect(
        w.requests.status.text,
        contains('No line of Sicilian is left in your changes'),
      );
      await stillHeld();
    });
  }

  test('is not shown as another chapter on the way Back', () async {
    await w.requests.open(sicilian);
    await w.requests.open(kidMain);
    await emptyTheSicilian();
    for (var n = 0; n < 6; n++) {
      await w.requests.back();
      await pumpEventQueue();
      if (w.session.source?.path == path) agree(open, 'e5');
    }
    await stillHeld();
  });

  test('put back on a file changed since, they show the chapter they '
      'have', () async {
    await emptyTheSicilian();
    const outside = '$_course\n[Event "Outside"]\n\n1. a3 *\n';
    w.store.documents[file] = Opened(outside, scriptedRevision(outside));
    await w.requests.documents.select(sicilian);
    await pumpEventQueue();
    agree(open, 'e5');
    w.session.keepHeld();
    await w.saver.flush();
    expect(w.saver.state, isA<SaveConflict>());
    expect((w.store.documents[file] as Opened).text, outside);
  });
}
