import 'package:chess_auto_prep/app/tab_names.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/props.dart';

void main() {
  test('a tab says its shortest name while no other reads alike', () {
    expect(
      tabNames([
        ['Openings', 'Study · Openings'],
        ['three', 'Viewer · three'],
        ['Bughouse'],
      ]),
      ['Openings', 'three', 'Bughouse'],
    );
  });

  test('two that would read alike say more, each as much as it takes', () {
    expect(
      tabNames([
        ['Openings', 'Study · Openings'],
        ['Openings', 'Viewer · Openings', 'June · Openings'],
        ['Openings', 'Viewer · Openings', 'July · Openings'],
        ['three', 'Viewer · three'],
      ]),
      ['Study · Openings', 'June · Openings', 'July · Openings', 'three'],
    );
  });

  test('two with nothing more to say read alike', () {
    expect(
      tabNames([
        ['A'],
        ['A'],
      ]),
      ['A', 'A'],
    );
  });

  test('what tells a name is after what others start with, or its number', () {
    const names = ['Defense Part 1', 'Defense Part 2', 'Slav', 'London 2026'];
    expect(
      [
        for (final (at, part) in tellingParts(names).indexed)
          names[at].substring(part),
      ],
      ['1', '2', 'Slav', '2026'],
    );
  });

  final ways = Generator<List<List<String>>>(
    (r) => [
      for (var tab = r.between(1, 8); tab > 0; tab--)
        [
          for (var way = r.between(1, 4); way > 0; way--)
            '$way${'abc'[r.nextInt(3)]}',
        ],
    ],
  );
  forAll(
    'each name is one of the tab’s own, and two alike are out of '
    'words',
    ways,
    (ways) {
      final names = tabNames(ways);
      for (final (at, name) in names.indexed) {
        expect(ways[at], contains(name));
        if (names.where((other) => other == name).length > 1) {
          expect(name, ways[at].last);
        }
      }
    },
  );
}
