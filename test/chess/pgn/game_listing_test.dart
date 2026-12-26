import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_line.dart';
import 'package:chess_auto_prep/chess/pgn/game_listing.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/big_chapter.dart';

const _file = '''
[Event "?"]
[White "One, A"]
[Black "Two, B"]
[Result "1-0"]

1. e4 1-0

[Event "?"]
[White "One, A"]
[Black "Three, C"]
[Result "*"]

1. d4 *
''';

List<ChapterLine> _lines(String text) =>
    parseChapter(name: 'games', text: text, game: 0).lines;

List<ChapterLine> _with(List<ChapterLine> lines, int at, String text) =>
    [...lines]..[at] = _lines(text).single;

void main() {
  test('a note or a move changes nothing a list says, so nothing is worked '
      'out again', () {
    final before = _lines(_file);
    final said = GameListing.of(before);
    final after = _with(
      before,
      0,
      '[Event "?"]\n[White "One, A"]\n[Black "Two, B"]\n[Result "1-0"]\n\n'
      '1. e4 {A note.} e5 1-0\n',
    );
    expect(GameListing.of(after, before: before), same(said));
  });

  test('a header, a result, a game more or games in another order is '
      'another list', () {
    final before = _lines(_file);
    final said = GameListing.of(before);
    String second(String black, String result) =>
        '[Event "?"]\n[White "One, A"]\n[Black "$black"]\n[Result "$result"]\n\n1. d4 *\n';
    final renamed = _with(before, 1, second('Four, D', '*'));
    expect(
      GameListing.of(renamed, before: before).rows[1].title,
      'One, A – Four, D',
    );
    final finished = _with(before, 1, second('Three, C', '0-1'));
    expect(GameListing.of(finished, before: before).rows[1].result, '0-1');
    final more = [...before, before.last];
    expect(GameListing.of(more, before: before).rows, hasLength(3));
    final turned = before.reversed.toList();
    expect(
      GameListing.of(turned, before: before).rows.first.title,
      said.rows.last.title,
    );
  });

  test('a result written only after the moves is part of what the list '
      'says', () {
    final before = _lines('[Event "?"]\n\n1. e4 *\n');
    GameListing.of(before);
    final after = _with(before, 0, '[Event "?"]\n\n1. e4 1-0\n');
    expect(GameListing.of(after, before: before).rows.single.result, '1-0');
  });

  test('a large file arrives with its listing made', () async {
    final text = bigChapter(games: 1500);
    final shown = await readChapterShowing(name: 'g', text: text, game: 0);
    final made = GameListing.madeFor(shown.lines)!;
    final here = GameListing.of(_lines(text));
    expect(made.rows.map((r) => r.title), here.rows.map((r) => r.title));
    expect(made.searchTexts, here.searchTexts);
  });

  String game(String white, String black, String rest) =>
      '[White "$white"]\n[Black "$black"]\n[Result "1-0"]\n$rest\n1. e4 1-0\n\n';

  test('a row says only what differs from game to game', () {
    final one = GameListing.of(
      _lines(
        [
          game(
            'A, B',
            'C, D',
            '[Event "Cup 2026"]\n[Round "1"]\n[ECO "A00"]\n',
          ),
          game(
            'A, B',
            'E, F',
            '[Event "Cup 2026"]\n[Round "2"]\n[ECO "B00"]\n',
          ),
        ].join(),
      ),
    );
    expect(one.details, isEmpty, reason: 'the event is on every row');
    final two = GameListing.of(
      _lines(
        [
          game(
            'A, B',
            'C, D',
            '[Event "Cup"]\n[Date "2026.01.01"]\n[Round "1"]\n',
          ),
          game(
            'C, D',
            'A, B',
            '[Event "Cup"]\n[Date "2026.01.02"]\n[Round "2"]\n',
          ),
          game(
            'A, B',
            'E, F',
            '[Event "Open - Boards 1-9"]\n[Date "2026.02.01"]\n[Round "1"]\n',
          ),
        ].join(),
      ),
    );
    expect(two.details, [
      (place: 'Cup', round: '1'),
      (place: 'Cup', round: '2'),
      (place: 'Open', round: ''),
    ]);
  });

  test('a match in one event is told apart by its rounds', () {
    final match = GameListing.of(
      _lines(
        [
          for (final round in ['1', '2'])
            game('A, B', 'C, D', '[Event "Wch"]\n[Round "$round"]\n'),
        ].join(),
      ),
    );
    expect(match.details, [(place: '', round: '1'), (place: '', round: '2')]);
  });

  test("a course's line is its title alone, without its chapter's name", () {
    String line(String chapter, String title) =>
        '[Event "$chapter"]\n[White "$title"]\n[Black "?"]\n[Result "*"]\n\n'
        '1. d4 *\n\n';
    final course = GameListing.of(
      _lines(
        [
          line('Quickstarter', '5.Be2 6.Be3 #1'),
          line('Quickstarter', '5.Be2 6.Be3 #2'),
          line('Exchange', 'Exchange #1'),
          line('Exchange', 'Exchanges'),
        ].join(),
      ),
    );
    expect(course.rows.map((row) => row.shortTitle), [
      '5.Be2 6.Be3 #1',
      '5.Be2 6.Be3 #2',
      '#1',
      'Exchanges',
    ]);
    expect(course.rows[2].title, 'Exchange #1');
  });

  test("a course's titles are not turned round as players' names are", () {
    String line(String chapter, String title) =>
        '[Event "Course"]\n[White "$chapter"]\n[Black "$title"]\n'
        '[Result "*"]\n\n1. e4 *\n\n';
    final course = GameListing.of(
      _lines(
        [
          line('Sicilian, Najdorf', 'English Attack, Old'),
          line('Sicilian, Najdorf', 'Adams Attack'),
          line('Sicilian, Kan', '?'),
        ].join(),
      ),
    );
    expect(course.rows.map((row) => row.fullTitle), [
      'English Attack, Old',
      'Adams Attack',
      'Sicilian, Kan',
    ]);
    expect(course.rows.first.shortTitle, 'English Attack, Old');
  });

  test('a broadcast split by its boards is one event on every row', () {
    final said = GameListing.of(
      _lines(
        [
          game('A, B', 'C, D', '[Event "Final - Boards 1-24"]\n'),
          game('E, F', 'G, H', '[Event "Final - Boards 25-48"]\n'),
        ].join(),
      ),
    );
    expect(said.details, isEmpty);
  });

  test('a search finds a player as the row names them', () {
    final said = GameListing.of(
      _lines(
        game('Ivanov, Boris', 'Ivanov, Igor', '[Event "Cup"]\n') +
            game('Ivanov, Igor', 'Petrov, Ivan', '[Event "Cup"]\n'),
      ),
    );
    expect(said.rows.last.shortTitle, 'Ivanov I – Petrov');
    expect(said.searchTexts.last, contains('ivanov i – petrov'));
    expect(said.searchTexts.last, contains('igor ivanov'));
    expect(said.searchTexts.last, contains('ivanov, igor'));
  });
}
