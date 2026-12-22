// Which names of a master games database could be a player of the directory,
// as TWIC, imported files and broadcasts write them.
import 'package:chess_auto_prep/chess/players/master_names.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  void check(NameMatch match, Map<String, List<String>> pairs) {
    pairs.forEach((asked, written) {
      for (final name in written) {
        test('$asked is ${match.name} in $name', () {
          expect(matchName(asked, name), match);
          expect(matchName(name, asked), match, reason: 'either way round');
        });
      }
    });
  }

  group('written whole, in any order or spelling:', () {
    check(NameMatch.exact, {
      'Magnus Carlsen': ['Carlsen, Magnus', 'carlsen,magnus', 'Magnus Carlsen'],
      'Carlsen,M': ['Carlsen,M', 'Carlsen, M.'],
      'Ding Liren': ['Ding, Liren', 'Ding Liren'],
      'Jorden van Foreest': ['Van Foreest, Jorden', 'van Foreest,Jorden'],
      'Maxime Vachier-Lagrave': ['Vachier-Lagrave, Maxime'],
      'Boris Spassky': ['Spassky, Boris V', 'Spassky,Boris Vasilievich'],
      'Jan Müller': ['Mueller, Jan', 'Muller, Jan', 'Müller, Jan'],
      'Radosław Wojtaszek': ['Wojtaszek, Radoslaw'],
      "Conor O'Donnell": ['ODonnell, Conor', 'O’Donnell, Conor'],
      'Ushenina': ['Ushenina'],
    });
  });

  group('an initial or a short form leaves it open:', () {
    check(NameMatch.possible, {
      'Magnus Carlsen': ['Carlsen,M', 'Carlsen,Ma', 'Carlsen'],
      'Jan Müller': ['Mueller,J'],
      'Maxime Vachier-Lagrave': ['Vachier Lagrave,M'],
      'Dmitry Andreikin': ['Andreikin,D'],
    });
  });

  group('somebody else:', () {
    check(NameMatch.none, {
      'Magnus Carlsen': ['Carlsen, Henrik', 'Carlsen,H', 'Carlsson,M', ''],
      'Li Chao': ['Lindgren,C'],
      'Jan Müller': ['Miller, Jan'],
      '': ['Carlsen,M'],
    });
  });

  test('a name that fits starts with one of these', () {
    expect(firstLettersOf('Magnus Carlsen'), containsAll(['m', 'c', 'ç', 'Č']));
    expect(firstLettersOf('Magnus Carlsen'), isNot(contains('s')));
    expect(firstLettersOf("O'Donnell, Conor"), containsAll(['o', 'Ö', "'"]));
    expect(firstLettersOf('Aesir, Jan'), containsAll(['a', 'æ', 'Ä']));
    expect(firstLettersOf('Carlsen'), isNull, reason: 'any given names fit');
    expect(firstLettersOf(' , '), isEmpty);
  });
}
