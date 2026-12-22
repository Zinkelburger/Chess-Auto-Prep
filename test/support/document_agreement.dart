import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/workspace/document/document_projection.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'gen/edit_gen.dart' show nodePaths, wholeFile;

/// Checks that everything that names the document [session] has up means the
/// same part of its file: the name it goes by, the chapter on the board, the
/// cursor, and what the Train tab trains, which is that part as the file has
/// it without the edits held.
void expectDocumentAgrees(DocumentSession session) {
  final shown = session.shown!;
  final chapter = shown.chapter;
  final at = session.cursor.value;
  expect(
    at.isRoot || chapter.tree.nodeAt(at) != null,
    isTrue,
    reason: 'the cursor is on a move that is there',
  );
  final source = session.source;
  if (source == null) return;
  expect(shown.view?.section, source.section, reason: 'the chapter shown');
  expect(chapter.name, source.section ?? source.fileName, reason: 'its title');

  final words = writeChapter(fileOf(shown));
  final part = shownPart(
    wholeFile(words),
    game: session.game,
    section: source.section,
  ).chapter;
  expect(_lines(chapter), _lines(part), reason: 'its lines');
  expect(_moves(chapter.tree), _moves(part.tree), reason: 'its moves');

  final held = session.retainedDraft?.held;
  final trained = session.savedChapter;
  if (held == null) return expect(trained, same(chapter));
  final file = wholeFile(writeChapter(fileOf(held.original)));
  final missing = noPartOf(file, source, session.game) != null;
  expect(trained == null, missing, reason: 'what is trained');
  if (trained == null) return;
  expect(trained.name, chapter.name, reason: 'what is trained');
  final saved = shownPart(file, game: session.game, section: source.section);
  expect(_lines(trained), _lines(saved.chapter), reason: 'what is trained');
}

List<String> _lines(Chapter chapter) => [
  // The blank lines after a game are nobody's words.
  for (final line in chapter.lines) line.text.trimRight(),
];

List<String> _moves(GameTree tree) => [
  for (final at in nodePaths(tree)) '$at ${tree.nodeAt(at)!.san}',
];
