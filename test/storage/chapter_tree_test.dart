// Which chapter each chapter file is in, read off the folders they are in.

import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/chapter_tree.dart';
import 'package:flutter_test/flutter_test.dart';

const _root = '/docs/repertoires/Ruy';

ChapterRef _at(String path, [String? section]) =>
    ChapterRef.at('$_root/$path.pgn', section: section);

List<(String, int)> _tree(List<ChapterRef> listed) => [
  for (final node in ChapterTree.of(_root, listed).all)
    (node.ref.name, node.depth),
];

void main() {
  test('chapters follow the one whose folder they are in, each level in the '
      'order listed', () {
    expect(
      _tree([
        _at('Cozio/b'),
        _at('Main'),
        _at('Cozio/a/deep'),
        _at('Cozio'),
        _at('Cozio/a'),
      ]),
      [('Main', 0), ('Cozio', 0), ('b', 1), ('a', 1), ('deep', 2)],
    );
  });

  test('a folder no chapter has the name of leaves its chapters where the '
      'nearest one is', () {
    expect(_tree([_at('Main'), _at('Old/x'), _at('Main/gone/y')]), [
      ('Main', 0),
      ('y', 1),
      ('x', 0),
    ]);
  });

  test('a chapter of a course file has a folder in the one of the file', () {
    final ruy = _at('Course', 'Ruy: 3...a6?');
    expect(chapterFolder(ruy), '$_root/Course/Ruy_ 3...a6_');
    expect(
      _tree([ruy, _at('Course', 'Rest'), _at('Course/Ruy_ 3...a6_/4. Ba4')]),
      [('Ruy: 3...a6?', 0), ('4. Ba4', 1), ('Rest', 0)],
    );
  });

  test('a chapter however deep is of the repertoire, and its full name says '
      'what it is in', () {
    final deep = _at('Cozio/4. d4/5. c3');
    expect(deep.repertoire, 'Ruy');
    expect(deep.fullName, 'Cozio › 4. d4 › 5. c3');
    expect(_at('Main').fullName, 'Main');
    expect(ChapterRef.at('/home/me/studies/Rooks.pgn').repertoire, 'studies');
    expect(ChapterRef.at('/home/me/studies/Rooks.pgn').fullName, 'Rooks');
  });
}
