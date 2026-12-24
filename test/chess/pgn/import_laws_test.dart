/// The laws of importing a file somebody else wrote ([readImport],
/// [courseText]), over generated Lichess, Chessable and plain files.
///
/// I1 every root-to-leaf line of the file is a line of the import, with its
/// words, glyphs and spellings; I2 the import holds nothing else; I3 the
/// chapters are the file's, each in one run; I4 every line has an id of its
/// own that reading again gives it again; I5 importing the import changes
/// nothing; I6 the side does not depend on the order of the games.
/// `CAP_PROP_RUNS` and `CAP_PROP_SEED` soak or replay any of them.
library;

import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_line.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_sections.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/line_id_pins.dart';
import 'package:chess_auto_prep/chess/pgn/repertoire_import.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';

import '../../support/gen/import_gen.dart';
import '../../support/gen/pgn_gen.dart';
import '../../support/props.dart';

final _created = DateTime(2026, 12, 21, 12);

typedef _Imported = ({ImportedChapters read, String text, Chapter file});

_Imported? _import(String text) {
  final read = readImport(text, created: _created);
  if (read is! ImportedChapters) return null;
  final course = courseText(read, created: _created);
  return (
    read: read,
    text: course,
    file: parseChapter(name: 'Course', text: course),
  );
}

/// What a line of the import says, in the words of [annotated].
String _said(ChapterLine line) {
  final tree = line.tree!;
  return annotated(tree.rootFen, tree.rootComment, tree.mainLine.toList());
}

/// The headers a line is known by, as the file spells their values.
Map<String, String> _names(ChapterLine line) => {
  for (final key in const ['Event', 'White', 'Black'])
    if (tagValue(line.tags, key) case final value?) key: value.trim(),
};

/// Whether [written] is [source], or [source] with a branch label.
bool _namedAs(Map<String, String> written, Map<String, String> source) {
  for (final key in const ['Event', 'White', 'Black']) {
    final (now, was) = (written[key], source[key]?.trim());
    if (now != was && !(now ?? '').startsWith('$was — ')) return false;
  }
  return true;
}

/// Whether [file] holds the game [truth] in one piece, its brackets kept.
bool _holdsWhole(Chapter file, GameTruth truth) {
  final said = sourceLines(truth.tree).map(_lineSaid).toList();
  return file.lines.any(
    (line) =>
        line.isWhole == truth.whole &&
        _namedAs(_names(line), tagsOf(truth)) &&
        listEquals(sourceLines(line.tree!).map(_lineSaid).toList(), said),
  );
}

void main() {
  forAll('I1 every line of the file is a line of the import', courseSpecs(), (
    spec,
  ) {
    final source = spec.render();
    final got = _import(source.text);
    if (got == null) {
      expect(source.games.every((game) => game.tree.isEmpty), isTrue);
      return;
    }
    for (final truth in source.games) {
      final tags = tagsOf(truth);
      if (truth.whole && truth.tree.isEmpty) continue;
      if (_holdsWhole(got.file, truth)) continue;
      // Only a finished game, one not read whole and a course's model game
      // may keep their brackets, and the first two must.
      expect(
        truth.whole && !finished(truth),
        isTrue,
        reason: 'a game kept whole is missing: $tags\n${got.text}',
      );
      for (final line in sourceLines(truth.tree)) {
        final wanted = _lineSaid(line);
        expect(
          got.file.lines.any(
            (l) =>
                l.tree != null &&
                _said(l) == wanted &&
                _namedAs(_names(l), tags),
          ),
          isTrue,
          reason: 'not in the import: $tags\n$wanted\n${got.text}',
        );
      }
    }
  });

  forAll('I2 the import holds no line the file does not', courseSpecs(), (
    spec,
  ) {
    final source = spec.render();
    final got = _import(source.text);
    if (got == null) return;
    final known = {
      for (final truth in source.games)
        ...sourceLines(truth.tree).map(_lineSaid),
    };
    for (final line in got.file.lines) {
      if (line.tree!.isEmpty) {
        // This app's own file is the one whose emptied lines are kept.
        expect(
          !line.isWhole || source.text.contains('// Color:'),
          isTrue,
          reason: 'an empty line\n${got.text}',
        );
        continue;
      }
      expect(known, contains(_said(line)), reason: got.text);
      final bracketed = sourceLines(line.tree!).length > 1;
      final titles = [
        got.read.chapters.length == 1
            ? got.read.chapters.single.title
            : sectionOf(line),
        ...['Event', 'White', 'Black'].map((key) => tagValue(line.tags, key)),
      ].nonNulls;
      expect(
        !bracketed ||
            !line.isWhole ||
            isFinishedResult(line.result) ||
            titles.any((title) => title.contains('Model Games')),
        isTrue,
        reason: 'brackets left in a line to train\n${line.text}',
      );
    }
  });

  forAll('I3 the chapters are the file\'s, each in one run', courseSpecs(), (
    spec,
  ) {
    final got = _import(spec.render().text);
    if (got == null) return;
    final (:read, :file, text: _) = got;
    expect(file.lines, hasLength(read.lines));
    expect(read.lines, read.chapters.fold(0, (n, c) => n + c.lines));
    expect(sectionsInText(got.text), hasLength(read.chapters.length));
    if (read.chapters.length == 1) return;
    expect(
      [
        for (final chapter in read.chapters)
          for (var i = 0; i < chapter.lines; i++) chapter.title,
      ],
      file.lines.map(sectionOf),
      reason: got.text,
    );
    expect(read.chapters.map((c) => c.title).toSet(), sectionsInText(got.text));
  });

  forAll('I4 every line has an id of its own that stays', courseSpecs(), (
    spec,
  ) {
    final got = _import(spec.render().text);
    if (got == null) return;
    final lines = got.file.lines;
    final ids = trainedIds(lines);
    for (final (index, line) in lines.indexed) {
      expect(ids[index] == null, line.tree!.isEmpty, reason: got.text);
      if (got.read.chapters.length > 1 && ids[index] != null) {
        expect(line.lineId, ids[index], reason: 'not written down');
      }
    }
    expect(ids.nonNulls.toSet(), hasLength(ids.nonNulls.length));
  });

  forAll('I5 importing the import changes nothing', courseSpecs(), (spec) {
    final got = _import(spec.render().text);
    if (got == null) return;
    final again = _import(got.text)!;
    expect(
      again.file.lines.map((line) => line.text),
      got.file.lines.map((line) => line.text),
    );
    // A file of one chapter names it nowhere but in its own name.
    if (got.read.chapters.length > 1) {
      expect(
        again.read.chapters.map((c) => c.title),
        got.read.chapters.map((c) => c.title),
      );
    }
    expect(trainedIds(again.file.lines), trainedIds(got.file.lines));
    if (got.read.side != null) expect(again.read.side, got.read.side);
  });

  forAll(
    'I6 the side does not depend on the order',
    courseSpecs(maxGames: 12),
    (spec) {
      final games = spec.file.games;
      final side = _import(spec.render().text)?.read.side;
      for (final order in [
        games.reversed.toList(),
        [...games.skip(games.length ~/ 2), ...games.take(games.length ~/ 2)],
      ]) {
        expect(_import(spec.withGames(order).render().text)?.read.side, side);
      }
    },
  );
}

String _lineSaid(SourceLine line) =>
    annotated(line.root, line.intro, line.moves);
