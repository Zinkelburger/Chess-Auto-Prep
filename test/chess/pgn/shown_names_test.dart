import 'package:chess_auto_prep/chess/pgn/shown_names.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a file', () {
    test('is called by its title, with the rest of its name apart', () {
      expect(
        fileTitle("LTR King's Indian Defense Part 2 - Gawain Jones (2).pgn"),
        (title: "King's Indian Defense Part 2", rest: 'Gawain Jones'),
      );
      expect(
        fileTitle('63rd TCh-ITA Final Rapid Playoff 2026 - Boards 1-24.pgn'),
        (title: '63rd TCh-ITA Final Rapid Playoff 2026', rest: 'Boards 1-24'),
      );
      expect(fileTitle('Carlsen.pgn'), (title: 'Carlsen', rest: ''));
    });

    test('loses the marks of a copy and the underscores of a download', () {
      for (final name in [
        'My games (3).PGN',
        'My games - Copy.pgn',
        'My games copy 2.pgn',
        'My games - Copy (2).pgn',
        'My_games.pgn',
      ]) {
        expect(fileTitle(name).title, 'My games', reason: name);
      }
      expect(fileTitle('twic1500 (2026).pgn').title, 'twic1500 (2026)');
      expect(fileTitle('(2).pgn').title, '(2)');
    });

    test('keeps the mark where another file has the name without it', () {
      expect(fileTitles(['games.pgn', 'games (2).pgn', 'other (2).pgn']), [
        (title: 'games', rest: ''),
        (title: 'games (2)', rest: ''),
        (title: 'other', rest: ''),
      ]);
      // The same name in two folders is told apart by the folder.
      expect(fileTitles(['games (2).pgn', 'games (2).pgn']).toSet(), {
        (title: 'games', rest: ''),
      });
    });

    test('keeps a part, a volume or a year after its dash in its title', () {
      for (final name in [
        "King's Gambit - Part 2",
        'Carlsen - Nakamura 2024',
        '2024-10-01 - Club night 3',
      ]) {
        expect(fileTitle('$name.pgn'), (title: name, rest: ''));
      }
    });

    test('that another differs from only by its underscores keeps them', () {
      expect(fileTitles(['My_games.pgn', 'My games.pgn']), [
        (title: 'My_games', rest: ''),
        (title: 'My games', rest: ''),
      ]);
    });

    test('is cut after the words others start with too', () {
      expect(
        sharedStarts([
          'Defense Part 1',
          'Carlsen',
          'Defense Part 2',
          'Defense',
        ]),
        ['Defense Part '.length, 0, 'Defense Part '.length, 0],
      );
      expect(sharedStarts(['Part 1', 'Part 1', 'Part 2']), [5, 5, 5]);
    });
  });

  group('a player', () {
    test('is called by the surname, whichever way the file writes it', () {
      final names = PlayerNames(['Edvardsen,R', 'Carlsen,Magnus']);
      expect(names.short('Edvardsen,R'), 'Edvardsen');
      expect(names.short('Carlsen,Magnus'), 'Carlsen');
      expect(names.short('GM Carlsen, Magnus'), 'Carlsen');
      expect(names.short('Garcia Martinez, Luis Alberto'), 'Garcia Martinez');
      expect(names.short('Sychev, Aleksandr Vladimirovich'), 'Sychev');
    });

    test('has a letter, or the first name, only where two share a surname', () {
      final names = PlayerNames([
        'Marin, Mihail',
        'Marin, Ana',
        'Polgar, Zsuzsa',
        'Polgar, Zsofia',
        'Kasparov, Gary',
        'Kasparov, Garry',
        'Carlsen,M',
        'Carlsen, Magnus',
      ]);
      expect(names.short('Marin, Ana'), 'Marin A');
      expect(names.short('Marin, Mihail'), 'Marin M');
      expect(names.short('Polgar, Zsofia'), 'Polgar Zsofia');
      // One person, spelled two ways or cut short.
      expect(names.short('Kasparov, Gary'), 'Kasparov');
      expect(names.short('Carlsen,M'), 'Carlsen');
    });

    test('is told from another whose first name starts alike', () {
      final names = PlayerNames([
        'Ivanov, Alexander',
        'Ivanov, Alexey',
        'Ivanov, Alexei',
        'Ivanov, A',
        'Li, Chao a',
        'Li, Chao b',
        'Garcia, Luis Alberto',
        'Garcia, L.A.',
      ]);
      expect(names.short('Ivanov, Alexander'), 'Ivanov Alexander');
      expect(names.short('Ivanov, Alexei'), 'Ivanov Alexei');
      expect(names.short('Ivanov, A'), 'Ivanov A', reason: 'either of them');
      expect(names.short('Li, Chao a'), 'Li Chao a');
      expect(names.short('Li, Chao b'), 'Li Chao b');
      expect(names.short('Garcia, L.A.'), 'Garcia');
    });

    test('never has the name of who they played', () {
      final names = PlayerNames(['Ivanova, Maria', 'Ivanova, Marina']);
      expect(names.pairing('Ivanova, Maria', 'Ivanova, Marina'), (
        'Ivanova Maria',
        'Ivanova Marina',
      ));
      expect(names.pairing('Me', 'Me'), ('Me', 'Me'));
    });

    test('has Jr. or III after the name, not for a first one', () {
      final names = PlayerNames(const []);
      for (final name in ['Jones, Jr.', 'Byrne, III']) {
        expect(names.short(name), name);
        expect(spokenName(name), name);
      }
      expect(spokenName('Smith, John Jr.'), 'John Smith Jr.');
      expect(spokenName('Smith, J. III'), 'J. Smith III');
    });

    test('whose surname nothing tells is left as written, and so is a line '
        'that is no name', () {
      final names = PlayerNames(const []);
      for (final name in [
        'DrNykterstein',
        'Duke Karl / Count Isouard',
        '5.Be2, 6.Be3 #1',
        'Smith, J., Jr',
      ]) {
        expect(names.short(name), name);
        expect(spokenName(name), name);
      }
    });

    test('is named in full the way the name is said', () {
      expect(spokenName('Carlsen,Magnus'), 'Magnus Carlsen');
      expect(spokenName('Edvardsen,R'), 'R. Edvardsen');
    });
  });

  test('an event loses its boards', () {
    expect(shownEvent('Final 2026 - Boards 1-24'), 'Final 2026');
    expect(shownEvent('Chessboards 2024'), 'Chessboards 2024');
    expect(shownEvent('Troll Masters'), 'Troll Masters');
  });
}
