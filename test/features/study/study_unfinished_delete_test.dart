import 'dart:io';

import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/features/study/studies.dart';
import 'package:chess_auto_prep/features/study/studies_state.dart';
import 'package:chess_auto_prep/net/lichess_studies.dart';
import 'package:chess_auto_prep/storage/file_relocation.dart';
import 'package:chess_auto_prep/storage/pgn_file_store.dart';
import 'package:chess_auto_prep/storage/study_files.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../support/study_fixture.dart';

/// A delete of the open study that the store recorded and could not finish:
/// the recovery gate carries it out at a later access, and the workspace lets
/// the study go then instead of staying up over a file that is not there.
void main() {
  late Directory documents;
  late Directory support;
  late PgnFileStore store;
  late Studies studies;
  late DocumentSession session;
  late DocumentSaver saver;

  /// The steps the next relocations stop at, each once; [always] stops at its
  /// step every time.
  final stops = <FileRelocationStep>[];
  FileRelocationStep? always;

  File file(String name) => File(p.join(documents.path, 'studies', name));

  setUp(() async {
    stops.clear();
    always = null;
    documents = await Directory.systemTemp.createTemp('study-unfinished-');
    support = await Directory.systemTemp.createTemp('study-unfinished-sup-');
    final root = p.join(documents.path, 'studies');
    store = PgnFileStore(
      documents: documents,
      support: support,
      relocationHook: (step) async {
        if (step == always || stops.remove(step)) {
          throw const FileSystemException('held open');
        }
      },
    );
    saver = DocumentSaver(store, delay: Duration.zero);
    session = DocumentSession(store, saver);
    studies = Studies(
      files: StudyDirectory(Directory(root), recovery: store.recovery),
      documents: store,
      session: session,
      saver: saver,
      lichess: ScriptedLichess(
        const StudyNotFetched(StudyFetchProblem.unreachable),
      ),
      root: root,
    );
    file('Endgames.pgn')
      ..createSync(recursive: true)
      ..writeAsStringSync(twoChapterStudy);
    await studies.refresh();
    await session.open(studies.studies.single, game: 0);
  });

  tearDown(() async {
    studies.dispose();
    session.dispose();
    saver.dispose();
    await documents.delete(recursive: true);
    await support.delete(recursive: true);
  });

  Future<void> annotate(String words) async {
    session.setComment(NodePath.of([0]), words);
    await saver.flush();
    await saver.flush();
  }

  test('the study is closed once recovery has deleted it', () async {
    stops.add(FileRelocationStep.intent);
    expect(await studies.delete(studies.studies.single), isA<StudyProblem>());

    // Listing the folder again after the command is the access that
    // finishes the delete.
    expect(file('Endgames.pgn').existsSync(), isFalse);
    expect(studies.studies, isEmpty);
    expect(session.source, isNull);
    expect(saver.state, isA<Saved>());
  });

  test('a delete still being carried out keeps a save waiting, not in '
      'conflict', () async {
    always = FileRelocationStep.document;
    expect(await studies.delete(studies.studies.single), isA<StudyProblem>());
    expect(file('Endgames.pgn').existsSync(), isFalse);

    await annotate('typed while the delete is under way');
    expect(saver.state, isA<SaveFailed>());
    expect(saver.settled, isFalse);
    expect(session.source, isNotNull, reason: 'its words are in no file');
  });
}
