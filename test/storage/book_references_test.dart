import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/storage/book_list.dart';
import 'package:chess_auto_prep/storage/book_references.dart';
import 'package:chess_auto_prep/storage/operation_participants.dart';
import 'package:chess_auto_prep/storage/reference_change.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const root = '/Documents/repertoires';
const chapter = '$root/Course/Main.pgn';
const change = SectionRename(path: chapter, from: 'A', to: 'B');

Map<String, Object?> fixture() => decoded(
  jsonEncode({
    'version': 1,
    'active': 'book',
    'future': {
      'deep': [true, null, 17],
    },
    'books': [
      {
        'id': 'book',
        'name': 'Event',
        'future': [3, 2, 1],
        'repertoires': ['Course'],
        'chapters': [
          {
            'path': 'Course/Main.pgn',
            'section': 'A',
            'future': {'notes': 'keep'},
          },
          {'path': 'Course/Main.pgn', 'section': null},
          {'path': 'Course/Main.pgn', 'section': 'Other'},
          {'path': 'Else/Main.pgn', 'section': 'A'},
        ],
      },
      {'id': 'other', 'name': 'Other', 'repertoires': [], 'chapters': []},
    ],
  }),
);

List<Object?> books(Map<String, Object?> value) =>
    value['books'] as List<Object?>;
Map<String, Object?> firstBook(Map<String, Object?> value) =>
    books(value).first as Map<String, Object?>;
List<Object?> selectors(Map<String, Object?> value) =>
    firstBook(value)['chapters'] as List<Object?>;
Map<String, Object?> selector(Map<String, Object?> value, [int at = 0]) =>
    selectors(value)[at] as Map<String, Object?>;

String? rename(String? value, [List<SectionRename> changes = const [change]]) =>
    renameBookReferences(value, repertoireRoot: root, changes: changes);
Map<String, Object?> decoded(String text) =>
    jsonDecode(text) as Map<String, Object?>;

void main() {
  String? relocate(
    String? text,
    String from,
    String to, {
    bool directory = false,
  }) => relocateBookReferences(
    text,
    repertoireRoot: root,
    from: from,
    to: to,
    directory: directory,
  );

  group('path relocation', () {
    test('absent books stay absent', () {
      expect(relocate(null, chapter, '$root/New.pgn'), isNull);
    });

    test(
      'file move preserves sections, duplicates, order and unknown metadata',
      () {
        final before = fixture();
        selectors(
          before,
        ).add({'path': 'Course/Main.pgn', 'section': 'A', 'unknown': 42});
        selectors(
          before,
        ).add({'path': 'Course/Main.pgn/Child.pgn', 'section': null});
        firstBook(before)['repertoires'] = [
          'Course',
          'Course/Main.pgn',
          'Course/Main.pgn/child',
        ];
        books(before).add({
          'id': 'book',
          'name': 'Duplicate',
          'chapters': [
            {
              'path': 'Course/Main.pgn',
              'opaque': ['x', true],
            },
          ],
        });
        final expected = decoded(jsonEncode(before));
        for (final book in books(expected).cast<Map<String, Object?>>()) {
          for (final selector
              in (book['chapters'] as List).cast<Map<String, Object?>>()) {
            if (selector['path'] == 'Course/Main.pgn') {
              selector['path'] = 'Other/Moved.pgn';
            }
          }
        }
        (firstBook(expected)['repertoires'] as List)[1] = 'Other/Moved.pgn';
        expect(
          decoded(
            relocate(jsonEncode(before), chapter, '$root/Other/Moved.pgn')!,
          ),
          expected,
        );
      },
    );

    test(
      'folder move maps descendants and exact selectors but respects boundaries',
      () {
        final before = fixture();
        firstBook(before)['repertoires'] = [
          'Course',
          'Course/Nested',
          'Course2',
          'Course/Nested',
        ];
        selectors(before).addAll([
          {'path': 'Course/Nested/Deep.pgn', 'section': 'Keep'},
          {'path': 'Course2/Main.pgn'},
          {'path': 'Course'},
        ]);
        final expected = decoded(jsonEncode(before));
        firstBook(expected)['repertoires'] = [
          'Archive/New',
          'Archive/New/Nested',
          'Course2',
          'Archive/New/Nested',
        ];
        for (final item in selectors(expected).cast<Map<String, Object?>>()) {
          final path = item['path'] as String;
          if (path == 'Course' || path.startsWith('Course/')) {
            item['path'] = 'Archive/New${path.substring('Course'.length)}';
          }
        }
        expect(
          decoded(
            relocate(
              jsonEncode(before),
              '$root/Course',
              '$root/Archive/New',
              directory: true,
            )!,
          ),
          expected,
        );
      },
    );

    for (final directory in [false, true]) {
      test(
        '${directory ? 'folder' : 'file'} quarantine and restore retain selectors away from a reused old path',
        () {
          final before = fixture();
          final from = directory ? '$root/Course' : chapter;
          final to = directory
              ? '$root/.cap-pgn-history/deleted-1/Course'
              : '$root/Course/.cap-pgn-history/deleted-1.pgn';
          final moved = relocate(
            jsonEncode(before),
            from,
            to,
            directory: directory,
          )!;
          final paths = selectors(
            decoded(moved),
          ).cast<Map<String, Object?>>().map((s) => s['path']).toList();
          expect(
            paths.take(3),
            everyElement(
              directory
                  ? '.cap-pgn-history/deleted-1/Course/Main.pgn'
                  : 'Course/.cap-pgn-history/deleted-1.pgn',
            ),
          );
          expect(paths, isNot(contains('Course/Main.pgn')));
          expect(
            decoded(relocate(moved, to, from, directory: directory)!),
            before,
          );
        },
      );
    }

    test(
      'unaffected JSON remains byte exact, including absent optional selectors',
      () {
        final original =
            '${const JsonEncoder.withIndent('    ').convert(fixture())}\n';
        expect(relocate(original, chapter, chapter), original);
        expect(
          relocate(
            original,
            '$root/Elsewhere',
            '$root/Elsewhere2',
            directory: true,
          ),
          original,
        );
        expect(
          relocate(original, '/Outside/A', '/Outside/B', directory: true),
          original,
        );
        const optional =
            '{ "version":1, "active":"missing", "books":[{"id":"b","name":"N","extra":7}]}';
        expect(relocate(optional, chapter, '$root/New.pgn'), optional);
      },
    );

    for (final paths in [
      (chapter, '/Outside/Main.pgn'),
      ('/Outside/Main.pgn', chapter),
      (chapter, '/Documents/repertoires-extra/Main.pgn'),
      (root, '$root/Renamed'),
      ('Course/Main.pgn', '$root/Moved.pgn'),
      (chapter, '$root/../Moved.pgn'),
      (chapter, '$root/Bad\\Name.pgn'),
      ('$root/Bad\\Name.pgn', chapter),
    ]) {
      test('unrepresentable or noncanonical mapping is refused: $paths', () {
        expect(
          () => relocate(jsonEncode(fixture()), paths.$1, paths.$2),
          throwsFormatException,
        );
      });
    }
  });

  test('missing books remains missing', () => expect(rename(null), isNull));

  test(
    'only the exact partial selector changes and unknown fields survive',
    () {
      final before = fixture();
      final expected = fixture();
      selector(expected)['section'] = 'B';
      expect(decoded(rename(jsonEncode(before))!), expected);
    },
  );

  test('matching duplicate selectors keep distinct unknown metadata', () {
    final before = fixture();
    selectors(
      before,
    ).add({'path': 'Course/Main.pgn', 'section': 'A', 'future': 42});
    final after = decoded(rename(jsonEncode(before))!);
    expect(selectors(after), hasLength(5));
    expect(selector(after)['section'], 'B');
    expect(selector(after, 4), {
      'path': 'Course/Main.pgn',
      'section': 'B',
      'future': 42,
    });
  });

  test('all books are rewritten without dropping duplicate ids', () {
    final before = fixture();
    books(before).add({
      'id': 'book',
      'name': 'Duplicate',
      'chapters': [
        {'path': 'Course/Main.pgn', 'section': 'A'},
      ],
    });
    final after = decoded(rename(jsonEncode(before))!);
    final last = books(after).last as Map<String, Object?>;
    expect((last['chapters'] as List).single, {
      'path': 'Course/Main.pgn',
      'section': 'B',
    });
    expect(books(after), hasLength(3));
  });

  test('whole-file and folder selectors are unaffected', () {
    final before = fixture();
    selector(before)['section'] = null;
    final text = '${const JsonEncoder.withIndent('    ').convert(before)}\n';
    expect(rename(text), text);
  });

  test('accepted renames apply in order, including repeats', () {
    final text = jsonEncode(fixture());
    final after = decoded(
      rename(text, [
        change,
        change,
        const SectionRename(path: chapter, from: 'B', to: 'C'),
      ])!,
    );
    expect(selector(after)['section'], 'C');
    expect(rename(rename(text)!), rename(text));
  });

  test('a roundtrip returns the exact original bytes', () {
    final text = '${const JsonEncoder.withIndent('    ').convert(fixture())}\n';
    expect(
      rename(text, [
        change,
        const SectionRename(path: chapter, from: 'B', to: 'A'),
      ]),
      text,
    );
  });

  test('no changes or unrelated paths preserve the exact raw text', () {
    final text = '${const JsonEncoder.withIndent('    ').convert(fixture())}\n';
    expect(rename(text, []), text);
    expect(
      rename(text, [
        const SectionRename(path: '$root/Another.pgn', from: 'A', to: 'B'),
      ]),
      text,
    );
    expect(
      rename(text, [
        const SectionRename(
          path: '/Outside/Course/Main.pgn',
          from: 'A',
          to: 'B',
        ),
      ]),
      text,
    );
    expect(
      rename(text, [
        const SectionRename(
          path: '/Documents/repertoires-extra/Course/Main.pgn',
          from: 'A',
          to: 'B',
        ),
      ]),
      text,
    );
  });

  test('absent optional selectors and stale active id are preserved', () {
    const text =
        '{ "version":1, "active":"missing", "books":[{"id":"b","name":"N","unknown":7}]}';
    expect(rename(text), text);
  });

  for (final text in [
    '',
    '{',
    'null',
    '[]',
    '{}',
    '{"books":[]}',
    '{"version":2,"books":[]}',
    '{"version":1,"books":{}}',
    '{"version":1,"books":[null]}',
    '{"version":1,"books":[],"active":4}',
  ]) {
    test('invalid book envelope is refused: $text', () {
      expect(() => rename(text), throwsFormatException);
      expect(
        () => relocate(text, chapter, '$root/Moved.pgn'),
        throwsFormatException,
      );
    });

    test('invalid books are never read outside the root: $text', () {
      expect(rename(text, []), text);
      expect(relocate(text, '/Outside/A', '/Outside/B'), text);
      expect(relocate(text, chapter, chapter), text);
    });
  }

  for (final field in [
    'id',
    'name',
    'repertoires',
    'folder',
    'chapters',
    'chapter',
    'path',
    'absolute',
    'escape',
    'backslash',
    'section',
  ]) {
    test('invalid $field is refused even when another selector matches', () {
      final before = fixture();
      final book = firstBook(before);
      switch (field) {
        case 'id':
          book.remove('id');
        case 'name':
          book['name'] = 1;
        case 'repertoires':
          book['repertoires'] = null;
        case 'folder':
          book['repertoires'] = ['Course', 1];
        case 'chapters':
          book['chapters'] = 'not a list';
        case 'chapter':
          selectors(before).add(7);
        case 'path':
          selectors(before).add({'section': 'A'});
        case 'absolute':
          selectors(before).add({'path': '/Course/Main.pgn', 'section': 'A'});
        case 'escape':
          selectors(before).add({'path': '../Course/Main.pgn', 'section': 'A'});
        case 'backslash':
          selectors(before).add({'path': r'Course\Main.pgn', 'section': 'A'});
        case 'section':
          selectors(before).add({'path': 'Course/Main.pgn', 'section': 1});
      }
      expect(() => rename(jsonEncode(before)), throwsFormatException);
      expect(
        () => relocate(jsonEncode(before), chapter, '$root/Moved.pgn'),
        throwsFormatException,
      );
      expect(
        relocate(jsonEncode(before), '/Outside/A', '/Outside/B'),
        jsonEncode(before),
      );
    });
  }

  test('text that is not JSON passes through moves outside the root', () {
    expect(relocate('not json', '/Outside/A', '/Outside/B'), 'not json');
    expect(
      rename('not json', [
        const SectionRename(path: '/Outside/Main.pgn', from: 'A', to: 'B'),
      ]),
      'not json',
    );
  });

  test('refused entries stay as they are while readable ones move', () {
    final bad = {'path': r'Folder/a\b.pgn', 'section': null};
    final text = jsonEncode({
      'version': 1,
      'books': [
        {
          'id': 'book',
          'name': 'Event',
          'repertoires': ['Course', '../Up'],
          'chapters': [
            bad,
            {'path': 'Course/Main.pgn', 'section': 'A'},
          ],
        },
        {
          'id': 'hand',
          'name': 42,
          'chapters': [
            {'path': 'Course/Main.pgn', 'section': null},
          ],
        },
      ],
    });
    expect(
      () => relocate(text, chapter, '$root/Course/Renamed.pgn'),
      throwsFormatException,
    );
    final errors = <FormatException>[];
    final after = decoded(
      relocateBookReferences(
        text,
        repertoireRoot: root,
        from: '$root/Course',
        to: '$root/Moved',
        directory: true,
        unreadable: errors.add,
      )!,
    );
    expect(errors, hasLength(1));
    expect(after, {
      'version': 1,
      'books': [
        {
          'id': 'book',
          'name': 'Event',
          'repertoires': ['Moved', '../Up'],
          'chapters': [
            bad,
            {'path': 'Moved/Main.pgn', 'section': 'A'},
          ],
        },
        {
          'id': 'hand',
          'name': 42,
          'chapters': [
            {'path': 'Moved/Main.pgn', 'section': null},
          ],
        },
      ],
    });
    for (final unknown in ['not json', '{"version":2,"books":[]}']) {
      expect(
        relocateBookReferences(
          unknown,
          repertoireRoot: root,
          from: chapter,
          to: '$root/Course/Renamed.pgn',
          directory: false,
          unreadable: (_) {},
        ),
        unknown,
      );
    }
  });

  test('a section rename told to leave what it cannot read does so, and '
      'renames the rest', () {
    final value = fixture();
    selectors(value).insert(0, {'path': '../Up.pgn', 'section': 'A'});
    books(value).insert(0, 'not a book');
    final text = jsonEncode(value);
    expect(() => rename(text), throwsFormatException);
    final errors = <FormatException>[];
    String? leniently(String? text) => renameBookReferences(
      text,
      repertoireRoot: root,
      changes: const [change],
      unreadable: errors.add,
    );
    final expected = decoded(text);
    final event = books(expected)[1] as Map<String, Object?>;
    final entry = (event['chapters'] as List<Object?>)[1];
    (entry as Map<String, Object?>)['section'] = 'B';
    expect(decoded(leniently(text)!), expected);
    expect(errors, hasLength(1));
    for (final unknown in ['not json', '{"version":2,"books":[]}']) {
      expect(leniently(unknown), unknown);
    }
    expect(errors, hasLength(3));
  });

  test('a name with a backslash is never a selector', () {
    expect(bookPath('/r', r'/r/Sicilian\Najdorf'), isNull);
    expect(bookPath('/r', r'/r/Folder/a\b.pgn'), isNull);
    expect(bookPath('/r', '/r/Folder/b.pgn'), 'Folder/b.pgn');
  }, skip: Platform.isWindows ? 'a backslash separates Windows paths' : false);

  test('decoding drops the selectors the reference transforms refuse', () {
    final list = BookList.decode(
      jsonEncode({
        'version': 1,
        'books': [
          {
            'id': 'b',
            'name': 'N',
            'repertoires': [r'Sicilian\Najdorf', 'Open', '../Up'],
            'chapters': [
              {'path': r'Folder/a\b.pgn', 'section': null},
              {'path': '/Absolute.pgn', 'section': null},
              {'path': 'Folder/b.pgn', 'section': 'A'},
            ],
          },
        ],
      }),
    );
    expect(list.books.single.repertoires, {'Open'});
    expect(list.books.single.chapters, {
      const BookChapter('Folder/b.pgn', 'A'),
    });
    expect(readBookDocument(list.encode()), isNotNull);
  });

  test('a newer books version is not decoded', () {
    expect(
      () => BookList.decode('{"version":2,"books":[]}'),
      throwsFormatException,
    );
    expect(BookList.decode('{"books":[]}').books, isEmpty);
  });

  test('a newer books version is left as it is by a move, not rewritten', () {
    final told = <FormatException>[];
    const newer =
        '{"version":2,"books":[{"id":"b","name":"B","repertoires":["Course"]}]}';
    expect(
      relocateBookReferences(
        newer,
        repertoireRoot: root,
        from: '$root/Course',
        to: '$root/Moved',
        directory: true,
        unreadable: told.add,
      ),
      newer,
    );
    expect(told, hasLength(1));
  });

  group('books.json on disk', () {
    late Directory folder;
    late String path;
    setUp(() async {
      folder = await Directory.systemTemp.createTemp('book-references-');
      path = p.join(folder.path, 'books.json');
    });
    tearDown(() => folder.delete(recursive: true));

    test('changed by another program since a move was planned keeps that '
        'change and still follows the move', () async {
      final before = jsonEncode(fixture());
      final after = relocate(
        before,
        '$root/Course',
        '$root/Moved',
        directory: true,
      );
      final changed = fixture();
      books(changed).add({
        'id': 'added',
        'name': 'Added',
        'repertoires': ['Course'],
        'chapters': [],
      });
      File(path).writeAsStringSync(jsonEncode(changed));
      await BookSelectors.moved(
        path,
        before: before,
        after: after,
        repertoireRoot: root,
        from: '$root/Course',
        to: '$root/Moved',
        directory: true,
        synchronize: (_) async {},
      ).follow();
      final written = decoded(File(path).readAsStringSync());
      expect(books(written), hasLength(3));
      expect((books(written).last as Map)['repertoires'], ['Moved']);
      expect(firstBook(written)['repertoires'], ['Moved']);
    });

    test('a section rename planned beside an entry this build refuses still '
        'follows into books changed since', () async {
      final value = fixture();
      selectors(value).add({'path': '../Up.pgn', 'section': 'A'});
      books(value).add('not a book');
      final before = jsonEncode(value);
      final after = renameBookReferences(
        before,
        repertoireRoot: root,
        changes: const [change],
        unreadable: (_) {},
      );
      firstBook(value)['name'] = 'Changed since';
      File(path).writeAsStringSync(jsonEncode(value));
      await RenamedSections(
        path,
        before: before,
        after: after,
        repertoireRoot: root,
        synchronize: (_) async {},
      ).follow();
      selector(value)['section'] = 'B';
      expect(decoded(File(path).readAsStringSync()), value);
    });

    test('a section rename leaves books that are no books document, and says '
        'it did not follow', () async {
      final before = jsonEncode(fixture());
      File(path).writeAsStringSync('damaged');
      await expectLater(
        RenamedSections(
          path,
          before: before,
          after: rename(before),
          repertoireRoot: root,
          synchronize: (_) async {},
        ).follow(),
        throwsA(isA<NotFollowed>()),
      );
      expect(File(path).readAsStringSync(), 'damaged');
    });

    test('a section rename finds no books.json it never saw and does not '
        'wait for one', () async {
      final before = jsonEncode(fixture());
      final references = RenamedSections(
        path,
        before: before,
        after: rename(before),
        repertoireRoot: root,
        synchronize: (_) async {},
      );
      await expectLater(references.follow(), throwsA(isA<NotFollowed>()));
    });
  });
}
