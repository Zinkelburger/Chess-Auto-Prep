import 'package:chess_auto_prep/chess/pgn/chapter_sections.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' show Opened;
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';

const _course = '''
[Event "Ruy"]
[ChapterName "Open games"]

1. e4 e5 2. Nf3 (2. f4 exf4) *

[Event "Alapin"]
[ChapterName "Sicilian"]

1. e4 c5 2. c3 *
''';

/// A note the document would not take is kept for its move, and shown on no
/// other, whatever happens to the document meanwhile.
void main() {
  const path = '/repertoires/Course/Course.pgn';
  final file = ChapterRef.at(path);
  final open = ChapterRef.at(path, section: 'Open games');
  final sicilian = ChapterRef.at(path, section: 'Sicilian');
  final e4 = NodePath.of(const [0]);
  final f4 = NodePath.of(const [0, 0, 1]);
  const note = 'a } b';
  late DocumentSaver saver;
  late DocumentSession session;

  setUp(() async {
    final store = ScriptedDocumentStore()
      ..documents[file] = Opened(_course, scriptedRevision(_course));
    saver = DocumentSaver(store, delay: Duration.zero);
    session = DocumentSession(store, saver);
    await session.open(open);
  });
  tearDown(() {
    session.dispose();
    saver.dispose();
  });

  String? at(NodePath path) => session.refusedNoteAt(path)?.text;

  test('it stays with the move when variations are put in another order or '
      'taken out and back', () async {
    expect(session.setComment(f4, note), isFalse);
    promoteVariation(session, f4);
    final first = NodePath.of(const [0, 0, 0]);
    expect(session.tree!.nodeAt(first)!.san, 'f4');
    expect(at(first), note);
    expect(at(f4), isNull, reason: 'that is 2. Nf3 now');
    await saver.flush();
    deleteFrom(session, first);
    expect(at(first), isNull);
    await saver.flush();
    await session.undo();
    expect(at(first), note);
  });

  test('another chapter that begins the same does not show it', () async {
    session.setComment(e4, note);
    await session.open(sicilian);
    expect(session.tree!.nodeAt(e4)!.san, 'e4');
    expect(at(e4), isNull);
    expect(session.refusedEdit, isNull);
    await session.open(open);
    expect(at(e4), note);
  });

  test('one on a game shown on its own stays with the game', () async {
    await session.open(file, game: 1);
    expect(session.setComment(e4, note), isFalse);
    // Writing the game gives it a Result header.
    session.playMove('e2e4');
    session.playMove('b8c6');
    await saver.flush();
    session.playMove('d2d4');
    await saver.flush();
    expect(at(e4), note);
    session.showGame(0);
    expect(at(e4), isNull);
    session.showGame(1);
    expect(at(e4), note);
  });

  test('it goes with a file or a chapter given another name', () async {
    session.setComment(e4, note);
    await session.open(sicilian);
    session.relocated(ChapterRef.at('/repertoires/Course/Moved.pgn'));
    final moved = ChapterRef.at(
      '/repertoires/Course/Moved.pgn',
      section: 'Sicilian',
    );
    expect(session.source, moved);
    session.setComment(e4, 'c } d');
    final reason = session.applyToFile(
      (file) => sectionRenamed(file, 'Sicilian', 'Alapin'),
      section: 'Alapin',
    );
    expect(reason, isNull);
    expect(session.source!.section, 'Alapin');
    expect(at(e4), 'c } d');
    expect(session.refusedNotes, [
      (text: note, file: 'Moved'),
      (text: 'c } d', file: 'Moved'),
    ]);
  });
}
