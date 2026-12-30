import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edit.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_line.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/games_written.dart';
import 'package:chess_auto_prep/chess/pgn/line_edits.dart';
import 'package:chess_auto_prep/chess/pgn/line_id_pins.dart';
import 'package:chess_auto_prep/chess/pgn/line_moves.dart';
import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:chess_auto_prep/features/trainer/progress.dart';
import 'package:chess_auto_prep/storage/training_progress.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/scripted_progress.dart';
import '../../support/session_fixture.dart';

/// Two short lines with no id headers, trained under ids worked out from
/// their moves and their places — short enough that the place is part of
/// the id, which the 22 characters of a long line's id never reach — and
/// one that names its own.
const _chapter = '''
// Color: White

[Event "Ruy"]

1. e4 e5 2. Nf3 *

[Event "Italian"]

1. e4 c5 *

[Event "Scotch"]
[LineID "scotch"]

1. d4 *
''';

void main() {
  final chapter = parseChapter(name: 'Open games', text: _chapter);
  final ids = trainedIds(chapter.lines);

  ({Chapter chapter, GamesArranged games}) pinned(ChapterEdit edit) {
    final edited = edit as ChapterEdited;
    return withIdsPinned(chapter, edited.chapter, edited.games);
  }

  test('a game moved up by a delete keeps the id it was trained under', () {
    final after = pinned(linesTakenOut(chapter, games: {0}));
    expect(trainedIds(after.chapter.lines), [ids[1], 'scotch']);
    expect(after.chapter.lines.first.lineId, ids[1]);
    expect(after.games.rewritten, {1}, reason: 'the pinned game is written');
    expect(writeChapter(after.chapter), contains('[LineID "${ids[1]}"]'));
  });

  test(
    'a replacement variation starts with its own training history',
    () async {
      final fixture = await openSession(
        _chapter
            .replaceFirst('[Event "Ruy"]', '[Event "Ruy"]\n[LineID "ruy"]')
            .replaceFirst('2. Nf3 *', '2. Nf3 Nc6 3. Bb5 a6 *'),
      );
      addTearDown(fixture.dispose);
      final session = fixture.session;
      final bb5 = NodePath.of([0, 0, 0, 0, 0]);
      final progress = TrainingProgress(
        files: ScriptedProgress(),
        loaded: const ProgressLoaded(reviews: {}, streaks: {}, mistakes: []),
        time: (now: () => DateTime.utc(2026), jitter: () => 0),
      );
      addTearDown(progress.dispose);

      TrainingLine savedBranch(String reply) {
        final saved = parseChapter(
          name: fixture.ref.name,
          text: fixture.onDisk,
        );
        return trainingLines(
          saved,
          source: fixture.ref.path,
        ).singleWhere((line) => line.moves.last.san == reply);
      }

      session.cursor.goTo(bb5);
      session.playMove('g8f6');
      await fixture.saver.flush();
      final berlin = savedBranch('Nf6');
      expect(
        await progress.finished(berlin, Rating.good, clean: true),
        isA<ProgressWritten>(),
      );

      expect(deleteLine(session, berlin.game), isNull);
      await fixture.saver.flush();
      session.cursor.goTo(bb5);
      session.playMove('d7d6');
      await fixture.saver.flush();
      final replacement = savedBranch('d6');
      expect(progress.reviewOf(replacement).untrained, isTrue);
      expect(replacement.key, isNot(berlin.key));
    },
  );

  test('a line given another move keeps the id it was trained under', () {
    final longer = parseChapter(
      name: 'Open games',
      text: _chapter.replaceFirst('2. Nf3 *', '2. Nf3 Nc6 *'),
    );
    final after = withIdsPinned(
      chapter,
      longer,
      GamesArranged(order: [0, 1, 2], rewritten: {0}, before: 3),
    );
    expect(trainedIds(after.chapter.lines), ids);
    expect(after.chapter.lines.first.lineId, ids[0]);
    expect(after.chapter.lines[1].text, chapter.lines[1].text);
    expect(after.games.rewritten, {0});
  });

  test('two lines given moves in one edit both keep their ids', () {
    final longer = parseChapter(
      name: 'Open games',
      text: _chapter
          .replaceFirst('2. Nf3 *', '2. Nf3 Nc6 *')
          .replaceFirst('1. e4 c5 *', '1. e4 c5 2. Nf3 *'),
    );
    final after = withIdsPinned(
      chapter,
      longer,
      GamesArranged(order: [0, 1, 2], rewritten: {0, 1}, before: 3),
    );
    expect(trainedIdsOf(after.chapter), ids);
    expect(
      [for (final l in after.chapter.lines) l.lineId],
      [ids[0], ids[1], 'scotch'],
    );
    expect(after.games.rewritten, {0, 1});
  });

  test('a game moved up under a banner keeps its trained id', () {
    // The banner is no game: B was game 1, and keeps that id at 0.
    final banner = parseChapter(
      name: 'Banner',
      text:
          '// Color: White\nRepertoire by GM X\n\n'
          '[Event "A"]\n\n1. e4 e5 *\n\n[Event "B"]\n\n1. d4 d5 *\n',
    );
    final edited = linesTakenOut(banner, games: {0}) as ChapterEdited;
    final after = withIdsPinned(banner, edited.chapter, edited.games);
    expect(after.chapter.lines.single.lineId, 'line_ZDQgZDV8MQ');
  });

  test('a renamed line keeps its bytes: its id does not change', () {
    final edited = renamedLine(chapter, game: 0, name: 'Spanish');
    final after = pinned(edited);
    expect(after.chapter, same((edited as ChapterEdited).chapter));
  });

  test('a game that already names its id is left alone', () {
    final after = pinned(linesTakenOut(chapter, games: {1}));
    expect(after.chapter.lines.last.text, chapter.lines.last.text);
    expect(after.games.rewritten, isEmpty);
  });

  test('editing the focused repertoire game leaves the other moves unread', () {
    final other = chapter.lines[1];
    final unread = ChapterLine.unread(
      tags: other.tags,
      text: other.text,
      trailer: other.trailer,
    );
    final before = withLines(withGame(chapter, 0), [
      chapter.lines.first,
      unread,
    ]);
    final edit = renamedLine(before, game: 0, name: 'Renamed') as ChapterEdited;
    final after = withIdsPinned(before, edit.chapter, edit.games);
    expect(after.chapter.lines.first.nameAt(0), 'Renamed');
    expect(after.chapter.lines.last, same(unread));
    expect(unread.isRead, isFalse);
  });

  test('deleting the last study chapter leaves other games unread', () {
    final study = parseChapter(
      name: 'Study',
      text: _chapter.replaceFirst(
        '[Event "Ruy"]',
        '[Event "Ruy"]\n[TrainingSide "White"]',
      ),
      game: 0,
    );
    final lines = [
      for (final line in study.lines)
        ChapterLine.unread(
          tags: line.tags,
          text: line.text,
          trailer: line.trailer,
        ),
    ];
    final before = withLines(study, lines);
    final edit = linesTakenOut(before, games: {2}) as ChapterEdited;
    final after = withIdsPinned(before, edit.chapter, edit.games);
    expect(after.chapter, same(edit.chapter));
    expect(lines.skip(1).every((line) => !line.isRead), isTrue);
    expect(after.chapter.lines.last.isRead, isFalse);
  });

  test('a viewer file is not pinned', () {
    final study = parseChapter(name: 'Study', text: _chapter, game: 0);
    final edited = linesTakenOut(study, games: {1}) as ChapterEdited;
    final after = withIdsPinned(study, edited.chapter, edited.games);
    expect(identical(after.chapter, edited.chapter), isTrue);
  });

  test(
    'a repertoire line extended in PGN Viewer keeps its training key',
    () async {
      final fixture = await openSession(_chapter);
      addTearDown(fixture.dispose);
      final session = fixture.session;
      TrainingLine firstLine() =>
          trainingLines(session.chapter!, source: fixture.ref.path).first;
      final originalKey = firstLine().key;

      await session.open(fixture.ref, game: 0);
      session.holdsEdits = true;
      session.cursor.toEnd();
      session.playMove('b8c6');
      session.keepHeld();
      await fixture.saver.flush();

      await session.open(fixture.ref);
      final reopened = firstLine();
      expect(reopened.moves.last.san, 'Nc6');
      expect(reopened.key, originalKey);
    },
  );

  test('an id header is added after the last tag, moves untouched', () {
    final line = chapter.lines.first;
    final written = withIdHeader(line, 'x')!;
    expect(written.text, startsWith('[Event "Ruy"]\n[LineID "x"]\n'));
    expect(movesOf(written), movesOf(line));
  });

  test('an id header goes on a line with a blank line between its tags', () {
    const game = '[Event "Spaced"]\n\n[Result "*"]\n\n1. d4 *';
    final line = parseChapter(name: 'Spaced', text: game).lines.single;
    final written = withIdHeader(line, 'x')!;
    expect(
      written.text,
      '[Event "Spaced"]\n[Result "*"]\n[LineID "x"]\n\n1. d4 *',
    );
    expect(movesOf(written), '1. d4 *');
  });

  test('an id header goes on a line whose tags are indented', () {
    const game = '  [Event "Indented"]\n  [Result "*"]\n\n1. d4 *';
    final line = parseChapter(name: 'Indented', text: game).lines.single;
    expect(movesOf(line), '1. d4 *');
    expect(withIdHeader(line, 'x')?.lineId, 'x');
  });

  test('a game moved up keeps its id though its tags have space between', () {
    const spaced = '''
// Color: White

[Event "Ruy"]

1. e4 e5 2. Nf3 *

[Event "Italian"]

[Result "*"]

1. e4 c5 *
''';
    final before = parseChapter(name: 'Spaced', text: spaced);
    final ids = trainedIds(before.lines);
    final edited = linesTakenOut(before, games: {0}) as ChapterEdited;
    final after = withIdsPinned(before, edited.chapter, edited.games);
    expect(after.chapter.lines.single.lineId, ids[1]);
    expect(trainedIds(after.chapter.lines), [ids[1]]);
    expect(movesOf(after.chapter.lines.single), '1. e4 c5 *');
    expect(after.games.rewritten, {1});
  });

  test('a long line keeps its id wherever it goes, so it is not pinned', () {
    final long = parseChapter(
      name: 'Open games',
      text: _chapter.replaceFirst('1. e4 c5 *', '1. e4 c5 2. Nf3 d6 3. d4 *'),
    );
    final edited = linesTakenOut(long, games: {0}) as ChapterEdited;
    final after = withIdsPinned(long, edited.chapter, edited.games);
    expect(after.chapter, same(edited.chapter));
  });
  test('a game with an illegal move moved down is pinned its trained id', () {
    // Its id is worked out from the moves read up to the illegal one, and
    // is short enough to hold its place.
    const typo = '[Event "Typo"]\n\n1. e4 e5 2. Bb4 *';
    const other = '[Event "Other"]\n\n1. d4 *';
    final before = parseChapter(name: 'Typo', text: '$typo\n\n$other\n');
    final moved = parseChapter(name: 'Typo', text: '$other\n\n$typo\n');
    final after = withIdsPinned(
      before,
      moved,
      GamesArranged(order: [1, 0], before: 2),
    );
    const id = 'line_ZTQgZTV8MA';
    expect(after.chapter.lines.last.lineId, id);
    expect(writeChapter(after.chapter), contains('[LineID "$id"]'));
    final written = parseChapter(
      name: 'Typo',
      text: writeChapter(after.chapter),
    );
    expect(trainedIds(written.lines).last, id);
  });
}
