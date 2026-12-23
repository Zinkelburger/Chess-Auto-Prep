import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_sections.dart';
import 'package:chess_auto_prep/chess/pgn/line_id_pins.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../../support/big_chapter.dart';
import '../../support/fixtures.dart';
import 'kept_line_ids_test.dart' show keptCourse, keptIds;

void main() {
  List<TrainingLine> linesOf(String text) => trainingLines(
    parseChapter(name: 'Main', text: text),
    source: '/r/KID/Main.pgn',
  );

  test('a game with no id header is named by its moves and place', () {
    // base64url("<moves>|<index>") without padding, cut to 22 characters.
    expect(
      [for (final l in linesOf(blackChapter)) l.key.id],
      [
        'line_YzUgTmYzIGQ2IGQ0IGN4ZD',
        'line_YzUgTmMzIE5jNnwx',
        'line_ZDQgZDV8Mg',
      ],
    );
  });

  test('a game with an id header keeps it', () {
    expect(linesOf(whiteChapter).first.key.id, 'line_MS4gZDQgZDUgMi4gYzQ');
  });

  test('a second game claiming a taken id gets the hash of its moves', () {
    const twice = '''
[Event "One"]
[LineID "x"]

1. e4 *

[Event "Two"]
[LineID "x"]

1. e4 *
''';
    // sha256("e4|1"), cut to 22 characters.
    expect(
      [for (final l in linesOf(twice)) l.key.id],
      ['x', 'line_629324b526e8081092da85'],
    );
  });

  test('a game with no moves keeps its place for the games after it', () {
    const gap = '''
[Event "Empty"]

*

[Event "One"]

1. e4 *
''';
    final lines = linesOf(gap);
    expect(lines.single.key.id, 'line_ZTR8MQ');
    expect(lines.single.game, 1);
  });

  test('castling written with zeros is named as with letters', () {
    // `0-0` is read as `O-O` before the line is named, as existing ids are.
    const zeros = '''
[Event "Castles"]

1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. 0-0 *
''';
    final line = linesOf(zeros).single;
    expect(line.key.id, linesOf(zeros.replaceAll('0-0', 'O-O')).single.key.id);
  });

  test('a game with an illegal move trains only the moves before it', () {
    const typo = '''
[Event "Typo"]

1. e4 e5 2. Nf3 Nc6 3. Bb4 a6 4. Bc4 Nf6 *
''';
    final line = linesOf(typo).single;
    expect(line.moves.map((m) => m.san), ['e4', 'e5', 'Nf3', 'Nc6']);
    // Its id is worked out from the moves read up to the illegal one.
    expect(line.key.id, 'line_ZTQgZTUgTmYzIE5jNnww');
  });

  test('every line is keyed under the chapter file and named', () {
    final lines = linesOf(blackChapter);
    expect(lines.map((l) => l.key.source).toSet(), {'/r/KID/Main.pgn'});
    expect(lines.map((l) => l.name), [
      'Test: Repertoire for Black',
      'Test: Repertoire for Black',
      'Elsewhere',
    ]);
    expect(lines.first.chapter, 'Main');
  });

  test('the user answers only for the chapter side', () {
    final line = linesOf(blackChapter).first;
    expect(line.side, Side.black);
    // 1... c5 2. Nf3 d6 3. d4 cxd4 from a position with Black to move.
    expect(
      [for (var i = 0; i < 5; i++) line.isYours(i)],
      [true, false, true, false, true],
    );
    expect(line.yourMoves, 3);
    expect(line.fenBefore(0), line.start);
    expect(line.fenBefore(2), line.moves[1].fen);
  });

  test('a finished game or a model game is read, not drilled', () {
    const games = '''
[Event "Mate"]
[Result "1-0"]

1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0

[Event "Model"]
[Result "*"]
[ModelGameWhite "Fischer"]

1. e4 *

[Event "Line"]
[Result "*"]

1. d4 *
''';
    expect([for (final l in linesOf(games)) l.modelGame], [true, true, false]);
  });

  test('a line drills its main moves, not the variations beside them', () {
    final line = linesOf(
      '[Event "Line"]\n\n1. e4 (1. d4 d5) e5 (1... c5) 2. Nf3 *\n',
    ).single;
    expect([for (final move in line.moves) move.san], ['e4', 'e5', 'Nf3']);
  });

  test('a likelihood is read from 0 to 1 and nothing else', () {
    double? likelihoodOf(String cumProb) => linesOf(
      '[Event "Line"]\n[CumProb "$cumProb"]\n\n1. d4 *\n',
    ).single.likelihood;
    expect(likelihoodOf('0.1253'), 0.1253);
    expect(likelihoodOf(' 1 '), 1.0);
    expect(likelihoodOf('0'), 0.0);
    expect(likelihoodOf('1.5'), isNull);
    expect(likelihoodOf('-0.1'), isNull);
    expect(likelihoodOf('high'), isNull);
  });

  group('quiz markers', () {
    const marked = '''
// Color: White

[Event "Ruy"]

1. e4 e5 2. Nf3 { [%tstart] } Nc6 3. Bb5 { Pin it. [%tend] } a6 4. Ba4 *
''';

    test('narrow what is asked to the marked moves', () {
      final line = linesOf(marked).single;
      expect((line.quizStart, line.quizEnd), (2, 5));
      expect(line.yourMoves, 2);
      expect(line.isYours(0), isFalse, reason: '1.e4 plays itself');
      expect(line.isYours(2), isTrue);
      expect(line.isYours(6), isFalse, reason: '4.Ba4 is after the end');
    });

    test('an end marked before the start is not taken', () {
      final line = linesOf(
        marked
            .replaceFirst('{ [%tstart] }', '{ [%tend] }')
            .replaceFirst('Pin it. [%tend]', '[%tstart]'),
      ).single;
      expect((line.quizStart, line.quizEnd), (4, line.moves.length));
    });

    test('a start and end on one move ask that move alone', () {
      final line = linesOf(
        marked
            .replaceFirst('{ [%tstart] }', '{ [%tstart] [%tend] }')
            .replaceFirst('Pin it. [%tend]', 'Pin it.'),
      ).single;
      expect((line.quizStart, line.quizEnd), (2, 3));
      expect(line.yourMoves, 1);
    });

    test('nothing past an end on the opponent\'s move is asked', () {
      final line = linesOf(
        marked
            .replaceFirst('Nc6', 'Nc6 { [%tend] }')
            .replaceFirst('Pin it. [%tend]', 'Pin it.'),
      ).single;
      expect((line.quizStart, line.quizEnd), (2, 4));
      expect(line.isYours(4), isFalse, reason: '3.Bb5 is after the end');
      expect(line.yourMoves, 1);
    });

    test('a line without markers asks from the start to the end', () {
      final line = linesOf(whiteChapter).first;
      expect((line.quizStart, line.quizEnd), (0, line.moves.length));
    });
  });

  test('a study read whole trains each chapter from its own side, and '
      'needs no side question', () {
    String chapter(String name, String side, String moves) =>
        '[Event "Prep – Club Open: $name"]\n[Result "*"]\n'
        '[Orientation "$side"]\n\n$moves *\n';
    final text =
        '${chapter('Jane · As White', 'white', '1. e4 c5')}\n'
        '${chapter('Bob · As Black', 'black', '1. d4 Nf6')}';
    final whole = parseChapter(name: 'Prep', text: text);
    expect(whole.sideStated, isTrue);
    expect([for (final l in linesOf(text)) l.side], [Side.white, Side.black]);
    // The same games under a `// Color:` line are one repertoire.
    expect(
      [for (final l in linesOf('// Color: Black\n$text')) l.side],
      [Side.black, Side.black],
    );
  });

  test('a large course read for training gives each chapter the lines the '
      'chapter itself has', () async {
    final chapters = ['One', 'Two', 'Three'];
    final text = bigChapter(games: 900).replaceAllMapped(
      RegExp(r'\[Event "Line (\d+)"\]'),
      (m) => '${m[0]}\n[ChapterName "${chapters[int.parse(m[1]!) % 3]}"]',
    );
    expect(text.length, greaterThan(readOffThreadFrom));
    final file = parseChapter(name: 'Course', text: text);
    final read = await readTrainingLines(
      name: 'Course',
      text: text,
      sections: [...chapters, 'Nobody'],
      source: 'course.pgn',
    );
    String said(TrainingLine line) => [
      line.key,
      line.chapter,
      line.name,
      line.side,
      line.game,
      line.quizStart,
      line.quizEnd,
      line.yourMoves,
      line.start.value,
      for (final move in line.moves) move.san,
    ].join(' ');
    expect(read, hasLength(4));
    expect(read.last, isEmpty);
    for (final (at, chapter) in chapters.indexed) {
      final here = trainingLines(
        sectionView(file, chapter).chapter,
        source: 'course.pgn',
      );
      expect(here, hasLength(300));
      expect(read[at].map(said), here.map(said));
    }
    // The file's ids are worked out once for all of its chapters.
    expect(trainedIdsOf(file), same(trainedIdsOf(file)));
  });

  test('a file read for training keeps the ids it was trained under, small '
      'or read elsewhere', () async {
    // More games after the ones already trained leave their places alone.
    final large =
        '$keptCourse\n${bigChapter(games: 900).split('\n\n').skip(1).join('\n\n')}';
    expect(large.length, greaterThan(readOffThreadFrom));
    for (final text in [keptCourse, large]) {
      final read = await readTrainingLines(
        name: 'Course',
        text: text,
        sections: keptIds.keys.toList(),
        source: 'course.pgn',
      );
      expect([
        for (final lines in read) [for (final line in lines) line.key.id],
      ], keptIds.values);
    }
  });
}
