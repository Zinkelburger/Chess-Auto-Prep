import 'dart:io';

import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/features/library/library.dart';
import 'package:chess_auto_prep/features/library/library_state.dart';
import 'package:chess_auto_prep/storage/chapter_directory.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/chapter_tree.dart';
import 'package:chess_auto_prep/storage/deleted_chapters.dart';
import 'package:chess_auto_prep/storage/pgn_file_store.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/library_fixture.dart';

/// The library against real files: create a repertoire, add a chapter, rename
/// it, move it, delete it, and check the chapter PGNs and the training rows
/// that name them end up where they should.
void main() {
  late Directory documents;
  late Directory support;
  late Library library;
  late DocumentSession session;
  late DocumentSaver saver;

  String at(String relative) => p.join(documents.path, relative);

  bool exists(String relative) => File(at(relative)).existsSync();

  String reviews() => File(at('repertoire_reviews.csv')).readAsStringSync();

  /// A review row naming [chapter], as the trainer writes it.
  String review(String chapter, String line) =>
      '"${at(chapter)}",$line,Main,2.50,1.00,2026-09-20T00:00:00.000Z,good,,'
      '1,0,false';

  const reviewsHeader =
      'repertoire_id,line_id,line_name,difficulty,interval_days,due_utc,'
      'last_rating,last_reviewed_utc,pass_count,fail_count,excluded';

  /// One review row naming [chapter], as the trainer would leave it.
  void trainOn(String chapter) => File(
    at('repertoire_reviews.csv'),
  ).writeAsStringSync('$reviewsHeader\n${review(chapter, 'line_1')}\n');

  RepertoireFolder named(String name) =>
      library.repertoires.firstWhere((folder) => folder.name == name);

  ChapterRef chapter(String repertoire, String name) =>
      named(repertoire).chapters.firstWhere((c) => c.name == name);

  setUp(() async {
    documents = await Directory.systemTemp.createTemp('v2-library-');
    support = await Directory.systemTemp.createTemp('v2-library-support-');
    final root = p.join(documents.path, 'repertoires');
    final store = PgnFileStore(documents: documents, support: support);
    saver = DocumentSaver(store, delay: Duration.zero);
    session = DocumentSession(store, saver);
    final files = ChapterDirectory(Directory(root), recovery: store.recovery);
    library = libraryOver(files, store, session, saver, root: root);
    await library.refresh();
  });

  tearDown(() async {
    library.dispose();
    session.dispose();
    saver.dispose();
    await documents.delete(recursive: true);
    await support.delete(recursive: true);
  });

  test('a damaged recovery note does not stop an import', () async {
    final note = File(p.join(support.path, 'relocation-writes', 'bad.json'));
    await note.parent.create(recursive: true);
    await note.writeAsString('{');
    final result = await library.importText(
      '[Event "Study"]\n\n1. e4 *\n',
      name: 'Study',
    );
    expect(result, isA<LibraryAdded>());
    expect(File((result as LibraryAdded).first.path).existsSync(), isTrue);
    // Nothing is deleted: the import's access saw a note nobody had looked
    // at yet, and set it aside since it cannot be read.
    expect(await note.exists(), isFalse);
    final kept = Directory(
      p.join(support.path, 'recovery-quarantine'),
    ).listSync(recursive: true).whereType<File>();
    expect(kept.map((file) => file.readAsStringSync()), ['{']);
  });

  test('a new repertoire is a folder with one chapter in it', () async {
    expect(
      await library.createRepertoire('Benoni', Side.black),
      isA<LibraryAdded>(),
    );
    expect(
      File(at('repertoires/Benoni/Main.pgn')).readAsStringSync(),
      startsWith('// Benoni\n// Color: Black\n'),
    );
    expect(named('Benoni').chapters.single.name, 'Main');
  });

  test(
    'an imported study is one course file of chapters, with no staging left',
    () async {
      const study =
          '[Event "S: A"]\n[ChapterName "A"]\n\n1. e4 e5 (1... c5) *\n\n'
          '[Event "S: B"]\n[ChapterName "B"]\n\n1. d4 d5 *\n';
      final result = await library.importText(study, name: 'Study');
      expect(result, isA<LibraryAdded>());
      final first = (result as LibraryAdded).first;
      expect(first.path, at('repertoires/Study/Study.pgn'));
      expect(first.section, 'A');
      expect(
        File(at('repertoires/Study/Study.pgn')).readAsStringSync(),
        contains('1. e4 c5 *'),
      );
      expect(
        Directory(at('repertoires'))
            .listSync()
            .map((entry) => p.basename(entry.path))
            .where((name) => name.startsWith('.')),
        isEmpty,
      );
      expect(named('Study').chapters.map((c) => c.name), ['A', 'B']);
    },
  );

  test('a renamed chapter takes its training rows with it', () async {
    await library.createRepertoire('Benoni', Side.black);
    await library.createChapter(named('Benoni'), 'Modern');
    trainOn('repertoires/Benoni/Modern.pgn');
    expect(
      await library.renameChapter(chapter('Benoni', 'Modern'), 'Modern Benoni'),
      isA<LibraryDone>(),
    );
    expect(exists('repertoires/Benoni/Modern Benoni.pgn'), isTrue);
    expect(exists('repertoires/Benoni/Modern.pgn'), isFalse);
    expect(reviews(), contains(at('repertoires/Benoni/Modern Benoni.pgn')));
  });

  List<String> chaptersOf(String name) => [
    for (final chapter in named(name).chapters) chapter.name,
  ];

  test('a new chapter comes below the others, and one renamed keeps its '
      'place', () async {
    await library.createRepertoire('Benoni', Side.black);
    await library.createChapter(named('Benoni'), 'Zeta');
    await library.createChapter(named('Benoni'), 'Alpha');
    expect(chaptersOf('Benoni'), ['Main', 'Zeta', 'Alpha']);
    await library.renameChapter(chapter('Benoni', 'Main'), 'Zz');
    expect(chaptersOf('Benoni'), ['Zz', 'Zeta', 'Alpha']);
    // A name already taken moves nothing.
    expect(
      await library.createChapter(named('Benoni'), 'Zeta'),
      isA<LibraryNameTaken>(),
    );
    expect(chaptersOf('Benoni'), ['Zz', 'Zeta', 'Alpha']);
  });

  test('chapters stay in the order they are put, over a rename and a '
      'restart, and one moved in comes last', () async {
    await library.createRepertoire('Benoni', Side.black);
    await library.createChapter(named('Benoni'), 'Modern');
    await library.createChapter(named('Benoni'), 'Czech');
    final now = named('Benoni');
    expect(
      await library.arrangeChapters(now, now.chapters.reversed.toList()),
      isA<LibraryDone>(),
    );
    expect(chaptersOf('Benoni'), ['Czech', 'Modern', 'Main']);
    await library.renameRepertoire(named('Benoni'), 'Old Benoni');
    await library.createRepertoire('Sidelines', Side.black);
    await library.createChapter(named('Sidelines'), 'Alapin');
    await library.moveChapter(
      chapter('Sidelines', 'Alapin'),
      named('Old Benoni'),
    );
    await library.refresh();
    expect(chaptersOf('Old Benoni'), ['Czech', 'Modern', 'Main', 'Alapin']);
  });

  test('an order that cannot be read lists the chapters by name, and is kept '
      'aside when a new one is written', () async {
    await library.createRepertoire('Benoni', Side.black);
    await library.createChapter(named('Benoni'), 'Alpha');
    final file = File(at('repertoires/Benoni/.chapter-order.json'))
      ..writeAsStringSync('not an order');
    await library.refresh();
    expect(chaptersOf('Benoni'), ['Alpha', 'Main']);
    final now = named('Benoni');
    await library.arrangeChapters(now, now.chapters.reversed.toList());
    expect(chaptersOf('Benoni'), ['Main', 'Alpha']);
    expect(file.readAsStringSync(), contains('"Main.pgn"'));
    final kept = Directory(
      p.join(support.path, 'recovery-quarantine'),
    ).listSync(recursive: true).whereType<File>();
    expect(kept.map((file) => file.readAsStringSync()), ['not an order']);
  });

  test('the chapters of a course file are ordered too', () async {
    File(at('repertoires/Course/Course.pgn'))
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '// Color: White\n\n'
        '[Event "Ruy"]\n[ChapterName "Open games"]\n\n1. e4 e5 *\n\n'
        '[Event "Alapin"]\n[ChapterName "Sicilian"]\n\n1. e4 c5 *\n',
      );
    await library.refresh();
    final now = named('Course');
    await library.arrangeChapters(now, now.chapters.reversed.toList());
    expect(chaptersOf('Course'), ['Sicilian', 'Open games']);
    await library.renameChapter(chapter('Course', 'Sicilian'), 'Anti-Sicilian');
    expect(chaptersOf('Course'), ['Anti-Sicilian', 'Open games']);
  });

  test('a chapter moved to another repertoire keeps its rows', () async {
    await library.createRepertoire('Benoni', Side.black);
    await library.createChapter(named('Benoni'), 'Modern');
    trainOn('repertoires/Benoni/Modern.pgn');
    await library.createRepertoire('Sidelines', Side.black);
    expect(
      await library.moveChapter(
        chapter('Benoni', 'Modern'),
        named('Sidelines'),
      ),
      isA<LibraryDone>(),
    );
    expect(exists('repertoires/Sidelines/Modern.pgn'), isTrue);
    expect(reviews(), contains(at('repertoires/Sidelines/Modern.pgn')));
  });

  group('a chapter in a chapter', () {
    /// Benoni: Main, and Modern with `7. Nf3` in it, which holds `7... Bg7`.
    Future<void> nested() async {
      await library.createRepertoire('Benoni', Side.black);
      await library.createChapter(named('Benoni'), 'Modern');
      await library.createChapter(
        named('Benoni'),
        '7. Nf3',
        inside: chapter('Benoni', 'Modern'),
        rootMoves: ['d4'],
      );
      await library.createChapter(
        named('Benoni'),
        '7... Bg7',
        inside: chapter('Benoni', '7. Nf3'),
      );
    }

    /// Every chapter with how deep it is.
    List<(String, int)> treeOf(String name) => [
      for (final node in ChapterTree.of(
        named(name).path,
        named(name).chapters,
      ).all)
        (node.ref.name, node.depth),
    ];

    test('several are made at once, in their order; a name taken keeps '
        'only its own back', () async {
      await nested();
      final result = await library.createChapters(named('Benoni'), [
        (name: '7. e4', rootMoves: ['e4']),
        (name: '7. Nf3', rootMoves: ['d4']),
        (name: '7. g3', rootMoves: ['g3']),
      ], inside: chapter('Benoni', 'Modern'));
      expect(result, isA<LibraryNameTaken>());
      expect(treeOf('Benoni'), [
        ('Main', 0),
        ('Modern', 0),
        ('7. Nf3', 1),
        ('7... Bg7', 2),
        ('7. e4', 1),
        ('7. g3', 1),
      ]);
    });

    test('is a file in the folder with its name, to any depth', () async {
      await nested();
      expect(exists('repertoires/Benoni/Modern/7. Nf3/7... Bg7.pgn'), isTrue);
      final made = File(at('repertoires/Benoni/Modern/7. Nf3.pgn'));
      expect(
        made.readAsStringSync(),
        allOf(contains('// Color: Black'), contains('// Root: 1. d4')),
      );
      expect(treeOf('Benoni'), [
        ('Main', 0),
        ('Modern', 0),
        ('7. Nf3', 1),
        ('7... Bg7', 2),
      ]);
      expect(chapter('Benoni', '7... Bg7').repertoire, 'Benoni');
      expect(
        chapter('Benoni', '7... Bg7').fullName,
        'Modern › 7. Nf3 › 7... Bg7',
      );
    });

    test('may be called what one elsewhere is', () async {
      await nested();
      expect(
        await library.createChapter(
          named('Benoni'),
          '7. Nf3',
          inside: chapter('Benoni', 'Main'),
        ),
        isA<LibraryAdded>(),
      );
      expect(treeOf('Benoni').take(2), [('Main', 0), ('7. Nf3', 1)]);
    });

    test('goes along, with its training, when the one it is in is renamed or '
        'moved', () async {
      await nested();
      trainOn('repertoires/Benoni/Modern/7. Nf3.pgn');
      await session.open(chapter('Benoni', '7. Nf3'));
      expect(
        await library.renameChapter(chapter('Benoni', 'Modern'), 'Old'),
        isA<LibraryDone>(),
      );
      expect(exists('repertoires/Benoni/Modern/7. Nf3.pgn'), isFalse);
      expect(reviews(), contains(at('repertoires/Benoni/Old/7. Nf3.pgn')));
      expect(session.source?.path, at('repertoires/Benoni/Old/7. Nf3.pgn'));
      expect(treeOf('Benoni'), [
        ('Main', 0),
        ('Old', 0),
        ('7. Nf3', 1),
        ('7... Bg7', 2),
      ]);

      await library.createRepertoire('Sidelines', Side.black);
      expect(
        await library.moveChapter(chapter('Benoni', 'Old'), named('Sidelines')),
        isA<LibraryDone>(),
      );
      expect(treeOf('Benoni'), [('Main', 0)]);
      expect(treeOf('Sidelines'), [
        ('Main', 0),
        ('Old', 0),
        ('7. Nf3', 1),
        ('7... Bg7', 2),
      ]);
    });

    test('a name its folder cannot take leaves both where they were', () async {
      await nested();
      // A chapter of a folder no chapter has the name of.
      File(at('repertoires/Benoni/Old/6. e4.pgn'))
        ..createSync(recursive: true)
        ..writeAsStringSync('// Color: Black\n');
      await library.refresh();
      expect(
        await library.renameChapter(chapter('Benoni', 'Modern'), 'Old'),
        isA<LibraryNameTaken>(),
      );
      expect(treeOf('Benoni'), [
        ('Main', 0),
        ('Modern', 0),
        ('7. Nf3', 1),
        ('7... Bg7', 2),
        ('6. e4', 0),
      ]);
    });

    test('is put into another, beside one and back at the top', () async {
      await nested();
      Future<LibraryResult> place(
        String name, {
        String? inside,
        String? beside,
        bool after = true,
      }) => library.placeChapter(
        named('Benoni'),
        chapter('Benoni', name),
        inside: inside == null ? null : chapter('Benoni', inside),
        beside: beside == null ? null : chapter('Benoni', beside),
        after: after,
      );

      expect(await place('7. Nf3', beside: 'Main'), isA<LibraryDone>());
      expect(treeOf('Benoni'), [
        ('Main', 0),
        ('7. Nf3', 0),
        ('7... Bg7', 1),
        ('Modern', 0),
      ]);
      expect(
        await place(
          'Modern',
          inside: '7. Nf3',
          beside: '7... Bg7',
          after: false,
        ),
        isA<LibraryDone>(),
      );
      expect(treeOf('Benoni'), [
        ('Main', 0),
        ('7. Nf3', 0),
        ('Modern', 1),
        ('7... Bg7', 1),
      ]);
      // Only the order, with every file where it is.
      expect(
        await place('7. Nf3', beside: 'Main', after: false),
        isA<LibraryDone>(),
      );
      expect(chaptersOf('Benoni'), ['7. Nf3', 'Modern', '7... Bg7', 'Main']);
      expect(
        await place('7. Nf3', inside: '7... Bg7'),
        isA<LibraryRefused>(),
        reason: 'a chapter does not go into what is in it',
      );
    });

    test('is deleted with the one it is in, and comes back', () async {
      await nested();
      expect(
        await library.deleteChapter(chapter('Benoni', 'Modern')),
        isA<LibraryDone>(),
      );
      expect(treeOf('Benoni'), [('Main', 0)]);
      final gone = (await library.deleted() as DeletedChapters).chapters;
      expect(
        {for (final each in gone) (each.repertoire, each.name)},
        {
          ('Benoni', 'Modern'),
          ('Benoni › Modern', '7. Nf3'),
          ('Benoni › Modern › 7. Nf3', '7... Bg7'),
        },
      );
      for (final each in gone) {
        expect(await library.restoreChapter(each), isA<LibraryDone>());
      }
      expect(treeOf('Benoni').map((it) => it.$2), [0, 0, 1, 2]);
    });

    test('of a course file follows that chapter\u2019s name', () async {
      File(at('repertoires/Course/Course.pgn'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '// Color: White\n\n'
          '[Event "Ruy"]\n[ChapterName "Ruy: main?"]\n\n1. e4 e5 *\n\n'
          '[Event "Alapin"]\n[ChapterName "Sicilian"]\n\n1. e4 c5 *\n',
        );
      await library.refresh();
      await library.createChapter(
        named('Course'),
        'Cozio',
        inside: chapter('Course', 'Ruy: main?'),
      );
      const deep = [('Ruy: main?', 0), ('Cozio', 1), ('Sicilian', 0)];
      expect(treeOf('Course'), deep);
      expect(
        await library.renameChapter(chapter('Course', 'Ruy: main?'), 'Spanish'),
        isA<LibraryDone>(),
      );
      expect(treeOf('Course'), [('Spanish', 0), ('Cozio', 1), ('Sicilian', 0)]);
    });

    test('a place its name is taken in leaves the order as it was', () async {
      await nested();
      await library.createChapter(named('Benoni'), '7. Nf3');
      await library.createChapter(named('Benoni'), 'Czech');
      final before = treeOf('Benoni');
      final top = named('Benoni').chapters.firstWhere(
        (c) => c.path == at('repertoires/Benoni/7. Nf3.pgn'),
      );
      expect(
        await library.placeChapter(
          named('Benoni'),
          top,
          inside: chapter('Benoni', 'Modern'),
        ),
        isA<LibraryNameTaken>(),
      );
      expect(treeOf('Benoni'), before);
    });

    test('goes along to the name of one deleted with its own', () async {
      await nested();
      trainOn('repertoires/Benoni/Modern/7. Nf3.pgn');
      await library.createChapter(named('Benoni'), 'Old');
      await library.createChapter(
        named('Benoni'),
        '6. e4',
        inside: chapter('Benoni', 'Old'),
      );
      await library.deleteChapter(chapter('Benoni', 'Old'));
      await session.open(chapter('Benoni', '7. Nf3'));
      expect(
        await library.renameChapter(chapter('Benoni', 'Modern'), 'Old'),
        isA<LibraryDone>(),
      );
      expect(treeOf('Benoni'), [
        ('Main', 0),
        ('Old', 0),
        ('7. Nf3', 1),
        ('7... Bg7', 2),
      ]);
      expect(reviews(), contains(at('repertoires/Benoni/Old/7. Nf3.pgn')));
      expect(session.source?.path, at('repertoires/Benoni/Old/7. Nf3.pgn'));
      final gone = (await library.deleted() as DeletedChapters).chapters;
      expect({for (final each in gone) each.name}, {'Old', '6. e4'});
    });

    /// A course file with lines of no chapter, which are called after it, and
    /// the chapters `Ruy`, with `Cozio` in it, and `Alapin`.
    Future<void> course() async {
      File(at('repertoires/Course/Course.pgn'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '// Color: White\n\n'
          '[Event "Intro"]\n\n1. d4 *\n\n'
          '[Event "Ruy"]\n[ChapterName "Ruy"]\n\n1. e4 e5 *\n\n'
          '[Event "Alapin"]\n[ChapterName "Alapin"]\n\n1. e4 c5 *\n',
        );
      await library.refresh();
      await library.createChapter(
        named('Course'),
        'Cozio',
        inside: chapter('Course', 'Ruy'),
      );
    }

    test('of a course file stays when the lines of no chapter go', () async {
      await course();
      expect(
        await library.deleteChapter(chapter('Course', 'Course')),
        isA<LibraryDone>(),
      );
      expect(treeOf('Course'), [('Ruy', 0), ('Cozio', 1), ('Alapin', 0)]);
    });

    test('a course file renamed keeps its chapters in their order', () async {
      await course();
      final now = named('Course');
      await library.arrangeChapters(now, now.chapters.reversed.toList());
      expect(treeOf('Course'), [
        ('Alapin', 0),
        ('Ruy', 0),
        ('Cozio', 1),
        ('Course', 0),
      ]);
      expect(
        await library.renameChapter(chapter('Course', 'Course'), 'Intro'),
        isA<LibraryDone>(),
      );
      expect(treeOf('Course'), [
        ('Alapin', 0),
        ('Ruy', 0),
        ('Cozio', 1),
        ('Intro', 0),
      ]);
    });

    test('of a repertoire stays when a file beside it with its name is '
        'deleted or moved', () async {
      await nested();
      await library.createRepertoire('Sidelines', Side.black);
      final before = treeOf('Benoni');
      final file = File(at('repertoires/Benoni.pgn'))
        ..writeAsStringSync('// Color: Black\n[Event "A"]\n\n1. e4 e5 *\n');
      ChapterRef single() => library.repertoires
          .expand((folder) => folder.chapters)
          .firstWhere((chapter) => chapter.path == file.path);
      List<(String, int)> folderTree() {
        final folder = library.repertoires.firstWhere(
          (folder) => folder.path == at('repertoires/Benoni'),
        );
        return [
          for (final node in ChapterTree.of(folder.path, folder.chapters).all)
            (node.ref.name, node.depth),
        ];
      }

      await library.refresh();
      expect(
        await library.moveChapter(single(), named('Sidelines')),
        isA<LibraryDone>(),
      );
      expect(folderTree(), before);
      file.writeAsStringSync('// Color: Black\n[Event "A"]\n\n1. e4 e5 *\n');
      await library.refresh();
      expect(await library.deleteChapter(single()), isA<LibraryDone>());
      expect(folderTree(), before);
    });

    test('of a repertoire that is one file gets a folder', () async {
      File(at('repertoires/Italian.pgn'))
        ..createSync(recursive: true)
        ..writeAsStringSync('// Color: Black\n[Event "A"]\n\n1. e4 e5 *\n');
      await library.refresh();
      expect(
        await library.createChapter(
          named('Italian'),
          'Ruy',
          inside: named('Italian').chapters.single,
        ),
        isA<LibraryAdded>(),
      );
      expect(treeOf('Italian'), [('Italian', 0), ('Ruy', 1)]);
    });
  });

  test('a chapter with only an introduction starts elsewhere', () async {
    await library.createRepertoire('Ruy', Side.black);
    final main = chapter('Ruy', 'Main');
    File(main.path).writeAsStringSync(
      '// Color: Black\n\n[Event "Words"]\n[Result "*"]\n\n{Why} *\n',
    );
    expect(await library.startChapter(main, ['d4']), isA<LibraryDone>());
    await session.open(main);
    final tree = session.chapter!.tree;
    expect(tree.rootComment, 'Why');
    expect(tree.rootFen.whiteToMove, isFalse);
  });

  test('a chapter starts elsewhere, where its lines go', () async {
    await library.createRepertoire('Ruy', Side.black);
    final main = chapter('Ruy', 'Main');
    expect(
      await library.startChapter(main, ['e4', 'e5', 'Nf3']),
      isA<LibraryDone>(),
    );
    expect(
      File(main.path).readAsStringSync(),
      contains('// Color: Black\n// Root: 1. e4 e5 2. Nf3\n'),
    );
    expect(chapter('Ruy', 'Main').heading.rootMoves, ['e4', 'e5', 'Nf3']);

    await library.importText('[Event "A"]\n\n1. e4 e5 2. Nf3 *\n', name: 'A');
    final lines = named('A').chapters.single;
    await session.open(lines);
    expect(await library.startChapter(lines, ['e4', 'e5']), isA<LibraryDone>());
    expect(session.cursor.value, NodePath.of([0, 0]));
    expect(await library.startChapter(lines, ['d4']), isA<LibraryFailure>());
    await saver.flush();
    await session.open(chapter('Ruy', 'Main'));
    await session.open(lines);
    expect(
      session.cursor.value,
      NodePath.of([0, 0]),
      reason: 'it opens where it starts',
    );
  });

  test('a chapter added to a single-file repertoire gets a folder', () async {
    File(at('repertoires/Italian.pgn'))
      ..createSync(recursive: true)
      ..writeAsStringSync('// Color: Black\n[Event "Main"]\n\n1. e4 e5 *\n');
    trainOn('repertoires/Italian.pgn');
    await library.refresh();
    final added = await library.createChapter(named('Italian'), 'Ruy');
    expect(added, isA<LibraryAdded>());
    expect(exists('repertoires/Italian/Italian.pgn'), isTrue);
    expect(exists('repertoires/Italian/Ruy.pgn'), isTrue);
    expect(exists('repertoires/Italian.pgn'), isFalse);
    expect(reviews(), contains(at('repertoires/Italian/Italian.pgn')));
    expect(
      File(at('repertoires/Italian/Ruy.pgn')).readAsStringSync(),
      contains('Color: Black'),
    );
  });

  test('a chapter moved into a single-file repertoire lands', () async {
    File(at('repertoires/Italian.pgn'))
      ..createSync(recursive: true)
      ..writeAsStringSync('// Color: Black\n[Event "Main"]\n\n1. e4 e5 *\n');
    await library.createRepertoire('Benoni', Side.black);
    await library.createChapter(named('Benoni'), 'Modern');
    await library.refresh();
    expect(
      await library.moveChapter(chapter('Benoni', 'Modern'), named('Italian')),
      isA<LibraryDone>(),
    );
    expect(exists('repertoires/Italian/Modern.pgn'), isTrue);
    expect(exists('repertoires/Italian/Italian.pgn'), isTrue);
  });

  test('a deleted repertoire is in recovery, rows and all', () async {
    await library.createRepertoire('Sidelines', Side.black);
    await library.createChapter(named('Sidelines'), 'Modern');
    trainOn('repertoires/Sidelines/Modern.pgn');
    expect(
      await library.deleteRepertoire(named('Sidelines')),
      isA<LibraryDone>(),
    );
    expect(
      Directory(at('repertoires/Sidelines/.cap-pgn-history')).listSync(),
      hasLength(2),
    );
    // A folder with no chapters left is not a repertoire any more.
    expect(library.repertoires, isEmpty);
    // The rows followed the chapter into recovery, so restoring it restores
    // its schedule with it.
    expect(reviews(), contains('.cap-pgn-history'));
  });

  Future<List<DeletedChapter>> deletedChapters() async =>
      (await library.deleted() as DeletedChapters).chapters;

  test('a deleted root-level repertoire appears in Deleted chapters', () async {
    final file = File(at('repertoires/French.pgn'))
      ..createSync(recursive: true)
      ..writeAsStringSync('[Event "French"]\n\n1. e4 e6 *\n');
    await library.refresh();

    expect(await library.deleteRepertoire(named('French')), isA<LibraryDone>());
    expect(file.existsSync(), isFalse);
    final deleted = await deletedChapters();
    expect(deleted.map((chapter) => chapter.restoredAs()), [file.path]);
  });

  for (final extension in ['pgn', 'PgN']) {
    test(
      'a deleted chapter is restored under its own extension (.$extension)',
      () async {
        final file = File(at('repertoires/Italian.$extension'));
        const text = '[Event "Italian"]\n\n1. e4 e5 *\n';
        await file.writeAsString(text);
        await library.refresh();
        final loose = named('Italian').chapters.single;
        expect(await library.deleteChapter(loose), isA<LibraryDone>());
        expect(await file.exists(), isFalse);
        final chapters = await deletedChapters();
        expect(chapters.map((entry) => entry.restoredAs()), [file.path]);
        expect(
          await library.restoreChapter(chapters.single),
          isA<LibraryDone>(),
        );
        expect(await file.readAsString(), text);
      },
    );
  }

  test('a top-level restore requires a free repertoire name', () async {
    const original = '[Event "French"]\n\n1. e4 e6 *\n';
    final file = File(at('repertoires/French.pgn'))
      ..createSync(recursive: true)
      ..writeAsStringSync(original);
    await library.refresh();
    await library.deleteRepertoire(named('French'));
    final gone = (await deletedChapters()).single;
    await library.createRepertoire('FRENCH', Side.black);
    final replacement = File(named('FRENCH').chapters.single.path);
    final bytes = replacement.readAsBytesSync();

    expect(await library.restoreChapter(gone), isA<LibraryNameTaken>());
    expect(file.existsSync(), isFalse);
    expect(File(gone.path).readAsStringSync(), original);

    expect(
      await library.restoreChapter(gone, name: 'Recovered'),
      isA<LibraryDone>(),
    );
    expect(File(named('Recovered').path).readAsStringSync(), original);
    expect(replacement.readAsBytesSync(), bytes);
    expect(await deletedChapters(), isEmpty);
  });

  test(
    'a deleted repertoire comes back chapter by chapter, rows and all',
    () async {
      await library.createRepertoire('Sidelines', Side.black);
      await library.createChapter(named('Sidelines'), 'Modern');
      trainOn('repertoires/Sidelines/Modern.pgn');
      await library.deleteRepertoire(named('Sidelines'));
      final gone = await deletedChapters();
      expect(gone.map((c) => c.name), unorderedEquals(['Main', 'Modern']));
      expect(gone.every((c) => c.repertoire == 'Sidelines'), isTrue);

      for (final chapter in gone) {
        expect(await library.restoreChapter(chapter), isA<LibraryDone>());
      }
      expect(named('Sidelines').chapters.map((c) => c.name), [
        'Main',
        'Modern',
      ]);
      expect(
        File(at('repertoires/Sidelines/Modern.pgn')).readAsStringSync(),
        startsWith('// Modern\n'),
      );
      expect(reviews(), contains(at('repertoires/Sidelines/Modern.pgn')));
      expect(reviews(), isNot(contains('.cap-pgn-history')));
      expect(await deletedChapters(), isEmpty);
    },
  );

  test('a deleted repertoire takes its course file to recovery once', () async {
    final folder = Directory(at('repertoires/Course'))
      ..createSync(recursive: true);
    File(p.join(folder.path, 'Course.pgn')).writeAsStringSync(
      '// Color: White\n\n'
      '[Event "Ruy"]\n[ChapterName "Open games"]\n\n1. e4 e5 2. Nf3 *\n\n'
      '[Event "Alapin"]\n[ChapterName "Sicilian"]\n\n1. e4 c5 2. c3 *\n',
    );
    File(
      p.join(folder.path, 'Zeta.pgn'),
    ).writeAsStringSync('// Zeta\n// Color: White\n\n');
    await library.refresh();
    expect(named('Course').chapters.map((c) => c.name), [
      'Open games',
      'Sicilian',
      'Zeta',
    ]);

    expect(await library.deleteRepertoire(named('Course')), isA<LibraryDone>());
    expect(library.repertoires, isEmpty);
    expect(
      (await deletedChapters()).map((c) => c.name),
      unorderedEquals(['Course', 'Zeta']),
    );
  });

  test(
    'an import named like a deleted repertoire takes the next name',
    () async {
      await library.createRepertoire('Sidelines', Side.black);
      await library.deleteRepertoire(named('Sidelines'));
      // The folder stays, holding the chapter's recovery copy, and a folder
      // with no chapter in it is not listed.
      expect(Directory(at('repertoires/Sidelines')).existsSync(), isTrue);
      expect(library.repertoires, isEmpty);

      final result = await library.importText(
        '[Event "x"]\n\n1. e4 e5 *\n',
        name: 'Sidelines',
      );
      expect(result, isA<LibraryAdded>());
      expect(
        p.dirname((result as LibraryAdded).first.path),
        at('repertoires/Sidelines (2)'),
      );
      expect(named('Sidelines (2)').chapters, hasLength(1));
      expect(await deletedChapters(), hasLength(1), reason: 'still restorable');
    },
  );

  test('a restore never replaces a chapter of the same name', () async {
    await library.createRepertoire('Benoni', Side.black);
    await library.createChapter(named('Benoni'), 'Modern');
    await library.deleteChapter(chapter('Benoni', 'Modern'));
    await library.createChapter(named('Benoni'), 'Modern');
    File(at('repertoires/Benoni/Modern.pgn')).writeAsStringSync('// New\n');
    final gone = (await deletedChapters()).single;

    expect(await library.restoreChapter(gone), isA<LibraryNameTaken>());
    expect(
      File(at('repertoires/Benoni/Modern.pgn')).readAsStringSync(),
      '// New\n',
    );
    expect(
      await library.restoreChapter(gone, name: 'Modern (restored)'),
      isA<LibraryDone>(),
    );
    expect(
      File(at('repertoires/Benoni/Modern (restored).pgn')).readAsStringSync(),
      startsWith('// Modern\n'),
    );
    expect(await deletedChapters(), isEmpty);
  });

  /// A repertoire as generation leaves it: two chapters, the raw-game sidecar
  /// written beside one of them, and the bundle folder under it.
  Future<void> generatedRepertoire() async {
    await library.createRepertoire('Benoni', Side.black);
    await library.createChapter(named('Benoni'), 'Modern');
    File(at('repertoires/Benoni/Modern_raw_games.pgn'))
      ..createSync()
      ..writeAsStringSync('[Event "?"]\n\n1. d4 *\n');
    Directory(at('repertoires/Benoni/.cap-generation')).createSync();
    File(
      at('repertoires/Benoni/.cap-generation/run.json'),
    ).writeAsStringSync('{}');
    await library.refresh();
  }

  test('a renamed repertoire takes everything in it', () async {
    await generatedRepertoire();
    trainOn('repertoires/Benoni/Main.pgn');
    expect(
      await library.renameRepertoire(named('Benoni'), 'Modern Benoni'),
      isA<LibraryDone>(),
    );
    expect(exists('repertoires/Modern Benoni/Main.pgn'), isTrue);
    expect(exists('repertoires/Modern Benoni/Modern.pgn'), isTrue);
    expect(exists('repertoires/Modern Benoni/Modern_raw_games.pgn'), isTrue);
    expect(
      File(
        at('repertoires/Modern Benoni/.cap-generation/run.json'),
      ).existsSync(),
      isTrue,
    );
    // Nothing of the old folder is left, not even the folder.
    expect(Directory(at('repertoires/Benoni')).existsSync(), isFalse);
  });

  test('the training rows of every chapter follow the folder', () async {
    await generatedRepertoire();
    File(at('repertoire_reviews.csv')).writeAsStringSync(
      '$reviewsHeader\n'
      '${review('repertoires/Benoni/Main.pgn', 'line_1')}\n'
      '${review('repertoires/Benoni/Modern.pgn', 'line_2')}\n',
    );
    expect(
      await library.renameRepertoire(named('Benoni'), 'Modern Benoni'),
      isA<LibraryDone>(),
    );
    expect(reviews(), contains(at('repertoires/Modern Benoni/Main.pgn')));
    expect(reviews(), contains(at('repertoires/Modern Benoni/Modern.pgn')));
    expect(reviews(), isNot(contains(at('repertoires/Benoni/'))));
  });

  test('a repertoire rename onto a folder in use replaces nothing', () async {
    await library.createRepertoire('Benoni', Side.black);
    await library.createRepertoire('Sidelines', Side.white);
    // The list has both, so this is refused before it reaches the disk; the
    // store refuses it again if it ever gets there.
    expect(
      await library.renameRepertoire(named('Benoni'), 'Sidelines'),
      isA<LibraryNameTaken>(),
    );
    expect(
      File(at('repertoires/Sidelines/Main.pgn')).readAsStringSync(),
      contains('// Color: White'),
    );
    expect(exists('repertoires/Benoni/Main.pgn'), isTrue);
  });

  test('the open chapter autosaves to its renamed folder', () async {
    await library.createRepertoire('Benoni', Side.black);
    expect(
      await session.open(chapter('Benoni', 'Main')),
      isA<DocumentOpened>(),
    );
    expect(
      await library.renameRepertoire(named('Benoni'), 'Modern Benoni'),
      isA<LibraryDone>(),
    );
    expect(session.source?.path, at('repertoires/Modern Benoni/Main.pgn'));
    session.playMove('d2d4');
    await saver.flush();
    expect(
      File(at('repertoires/Modern Benoni/Main.pgn')).readAsStringSync(),
      contains('d4'),
    );
  });

  test('a repertoire whose name is taken is refused', () async {
    await library.createRepertoire('Benoni', Side.white);
    expect(
      await library.createRepertoire('Benoni', Side.white),
      isA<LibraryNameTaken>(),
    );
    expect(Directory(at('repertoires')).listSync(), hasLength(1));
  });
}
