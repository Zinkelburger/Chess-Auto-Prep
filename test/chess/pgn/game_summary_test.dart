import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_summary.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/viewer_fixture.dart';

void main() {
  final lines = parseChapter(name: 'games', text: threeGameFile).lines;

  test('a game is named by its players, with its result and setting', () {
    final game = summarizeGame(lines[0], index: 0);
    expect(game.title, 'Carlsen, Magnus – Nakamura, Hikaru');
    expect(game.result, '1-0');
    expect(game.setting, 'Tata Steel · 2024');
  });

  test('what tells a game apart is its year, event, round and opening', () {
    GameSummary of(String tags) => summarizeGame(
      parseChapter(
        name: 'x',
        text: '$tags[White "Karpov"]\n[Black "Kasparov"]\n\n1. e4 *\n',
      ).lines.single,
      index: 0,
    );
    final game = of(
      '[Event "Wch"]\n[Date "1985.09.03"]\n[Round "1"]\n[ECO "E20"]\n',
    );
    expect(game.detail, '1985 · Wch · round 1');
    expect(game.eco, 'E20');
    expect(game.shortTitle, 'Karpov – Kasparov');
    expect(game.searchText, contains('round 1 e20'));
    final bare = of('[Event "?"]\n[Round "-"]\n[ECO "?"]\n');
    expect((bare.detail, bare.eco), ('', ''));
  });

  test('a short title has the surnames, a full one the names as they are '
      'said', () {
    final game = summarizeGame(lines[0], index: 0);
    expect(game.shortTitle, 'Carlsen – Nakamura');
    expect(game.fullTitle, 'Magnus Carlsen – Hikaru Nakamura');
    final handles = parseChapter(
      name: 'x',
      text:
          '[Event "?"]\n[White "DrNykterstein"]\n[Black "Smith, J., Jr"]\n\n1. e4 *\n',
    ).lines.single;
    expect(
      summarizeGame(handles, index: 0).shortTitle,
      'DrNykterstein – Smith, J., Jr',
    );
  });

  test('a heading says the year once and no boards', () {
    GameSummary of(String event) => summarizeGame(
      parseChapter(
        name: 'x',
        text:
            '[Event "$event"]\n[Date "2026.05.01"]\n[White "A"]\n'
            '[Black "B"]\n\n1. e4 *\n',
      ).lines.single,
      index: 0,
    );
    expect(of('Final 2026 - Boards 1-24').shownSetting, 'Final 2026');
    expect(of('Troll Masters').shownSetting, 'Troll Masters · 2026');
  });

  test('a draw reads as halves', () {
    expect(summarizeGame(lines[1], index: 1).result, '½-½');
  });

  test('unknown players, an unknown date and no result are left out', () {
    final game = summarizeGame(lines[2], index: 2);
    expect(game.title, 'Club night');
    expect(game.result, '');
    expect(game.setting, '');
  });

  test('a game with no tags at all is named by its place in the file', () {
    final bare = parseChapter(
      name: 'x',
      text: '[Event "?"]\n\n1. e4 *\n',
    ).lines.single;
    expect(summarizeGame(bare, index: 4).title, 'Game 5');
  });

  test('one known player is the title on their own', () {
    final one = parseChapter(
      name: 'x',
      text: '[Event "Simul"]\n[White "Kasparov"]\n[Black "?"]\n\n1. e4 *\n',
    ).lines.single;
    final game = summarizeGame(one, index: 0);
    expect(game.title, 'Kasparov');
    expect(game.setting, 'Simul');
  });

  test('the search text holds the title, result and setting, lowercased', () {
    expect(
      summarizeGame(lines[0], index: 0).searchText,
      'carlsen, magnus – nakamura, hikaru '
      'magnus carlsen – hikaru nakamura carlsen – nakamura '
      '1-0 tata steel · 2024',
    );
  });

  test('a study chapter\'s own name is not shown as where it was played', () {
    final chapter = parseChapter(
      name: 'x',
      text:
          '[Event "Plane games: Chapter 1"]\n[StudyName "Plane games"]\n'
          '[White "Me"]\n[Black "Rival"]\n[Date "2026.10.20"]\n\n1. e4 *\n\n'
          '[Event "Club championship"]\n[StudyName "Plane games"]\n'
          '[White "Me"]\n[Black "Rival"]\n\n1. d4 *\n',
    );
    expect(summarizeGame(chapter.lines[0], index: 0).setting, '2026');
    expect(
      summarizeGame(chapter.lines[1], index: 1).setting,
      'Club championship',
    );
  });
}
