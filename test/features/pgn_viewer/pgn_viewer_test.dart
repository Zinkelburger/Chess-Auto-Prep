import 'package:chess_auto_prep/chess/pgn/game_listing.dart';
import 'package:chess_auto_prep/features/pgn_viewer/pgn_viewer.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/recent_pgn_files.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/viewer_fixture.dart';

/// A recent list kept the way the preferences keep it: a read answers the
/// last list written, whoever wrote it.
final class _KeptRecentFiles implements RecentFiles {
  _KeptRecentFiles(this.paths);

  List<String> paths;

  @override
  Future<RecentFilesRead> load() async => RecentFilesListed(List.of(paths));

  @override
  Future<bool> save(List<String> paths) async {
    this.paths = List.of(paths);
    return true;
  }
}

void main() {
  late ViewerFixture fixture;

  tearDown(() => fixture.dispose());

  test(
    'an opened file lists its games and is at the top of the recents',
    () async {
      fixture = await viewerOver(
        threeGameFile,
        recent: const RecentFilesListed(['/Documents/pgn_collections/old.pgn']),
      );
      await fixture.viewer.loadRecent();
      await fixture.open();
      final viewer = fixture.viewer;
      expect(viewer.file, fixture.ref);
      expect(viewer.current, 0);
      expect(viewer.games.map((game) => game.title), [
        'Carlsen, Magnus – Nakamura, Hikaru',
        'Ding, Liren – Giri, Anish',
        'Club night',
      ]);
      expect(viewer.recent.paths, [
        fixture.ref.path,
        '/Documents/pgn_collections/old.pgn',
      ]);
      expect(fixture.recent.saved.single, viewer.recent.paths);
    },
  );

  test(
    'games with movetext results stay out of player-name chapters',
    () async {
      fixture = await viewerOver(
        [
          for (final player in ['Alice', 'Alice', 'Bob'])
            '[Event "Club"]\n[White "$player"]\n[Black "Sam"]\n\n1. e4 1-0',
        ].join('\n\n'),
      );
      await fixture.open();
      expect(fixture.viewer.chapters, isEmpty);
      expect(fixture.viewer.games.map((game) => game.title), [
        'Alice – Sam',
        'Alice – Sam',
        'Bob – Sam',
      ]);
    },
  );

  test(
    'result search uses the listed marker and respects an explicit Result tag',
    () async {
      fixture = await viewerOver(
        '[Event "One"]\n\n1. e4 1-0\n\n'
        '[Event "Two"]\n\n1. c4 1/2-1/2\n\n'
        '[Event "Three"]\n[Result "*"]\n\n1. d4 1-0',
      );
      await fixture.open();
      final viewer = fixture.viewer;
      expect(viewer.games.map((g) => g.result), ['1-0', '½-½', '']);
      viewer.search('1-0');
      expect(viewer.gameOrder, [0]);
      for (final draw in ['½-½', '1/2-1/2']) {
        viewer.search(draw);
        expect(viewer.gameOrder, [1]);
      }
    },
  );

  test('a file opened again moves to the top rather than in twice', () async {
    fixture = await viewerOver(threeGameFile);
    await fixture.open();
    await fixture.viewer.opened(fixture.ref);
    expect(fixture.viewer.recent.paths, [fixture.ref.path]);
  });

  test('the recent list keeps ten files', () async {
    fixture = await viewerOver(
      threeGameFile,
      recent: RecentFilesListed([for (var i = 0; i < 10; i++) '/r/$i.pgn']),
    );
    await fixture.viewer.loadRecent();
    await fixture.open();
    expect(fixture.viewer.recent.paths.length, 10);
    expect(fixture.viewer.recent.paths.first, fixture.ref.path);
    expect(fixture.viewer.recent.paths, isNot(contains('/r/9.pgn')));
  });

  test('next and previous walk the games without reading the file', () async {
    fixture = await viewerOver(threeGameFile);
    await fixture.open();
    final viewer = fixture.viewer;
    final session = fixture.session;
    session.nextGame();
    expect(viewer.current, 1);
    expect(session.cursor.value.isRoot, isTrue);
    expect(session.tree?.children.single.san, 'd4');
    session.nextGame();
    session.nextGame();
    expect(viewer.current, 2, reason: 'there is no game past the last');
    session.previousGame();
    expect(viewer.current, 1);
    expect(session.source, fixture.ref);
  });

  test('moving to another game is told to the list, which marks it', () async {
    fixture = await viewerOver(threeGameFile);
    await fixture.open();
    var told = 0;
    fixture.viewer.addListener(() => told++);
    fixture.session.nextGame();
    expect(told, greaterThan(0));
    expect(fixture.viewer.current, 1);
    expect(fixture.viewer.games.length, 3);
  });

  test('a file opened before the recent list was read adds to the list '
      'rather than replacing it', () async {
    fixture = await viewerOver(
      threeGameFile,
      recent: const RecentFilesListed(['/Documents/pgn_collections/old.pgn']),
    );
    await fixture.open();
    final kept = [fixture.ref.path, '/Documents/pgn_collections/old.pgn'];
    expect(fixture.recent.saved.single, kept);
    expect(fixture.viewer.recent.paths, kept);
  });

  test('a recent list that cannot be read is not written over', () async {
    fixture = await viewerOver(
      threeGameFile,
      recent: const RecentFilesUnreadable('no preferences'),
    );
    await fixture.open();
    expect(fixture.recent.saved, isEmpty);
    expect(fixture.viewer.problem, 'The recent files could not be read.');
    expect(fixture.viewer.recent.paths, [
      fixture.ref.path,
    ], reason: 'still shown');
  });

  test('two files opened one straight after the other both stay', () async {
    fixture = await viewerOver(threeGameFile);
    final kept = _KeptRecentFiles(['/Documents/pgn_collections/old.pgn']);
    final viewer = PgnViewer(
      recent: kept,
      picker: fixture.picker,
      import: fixture.import,
      settings: fixture.settings,
      session: fixture.session,
      filter: fixture.filter,
      collections: collectionsRoot,
    );
    addTearDown(viewer.dispose);
    final other = collectionRef('other');
    await Future.wait([viewer.opened(fixture.ref), viewer.opened(other)]);
    final expected = [
      other.path,
      fixture.ref.path,
      '/Documents/pgn_collections/old.pgn',
    ];
    expect(kept.paths, expected);
    expect(viewer.recent.paths, expected);
  });

  test('the search narrows the games and keeps their file positions', () async {
    fixture = await viewerOver(threeGameFile);
    await fixture.open();
    fixture.viewer.search('giri');
    expect(fixture.viewer.visible.map((row) => row.$1), [1]);
    fixture.viewer.search('tata');
    expect(fixture.viewer.visible.map((row) => row.$1), [0, 1]);
    fixture.viewer.search('');
    expect(fixture.viewer.visible.length, 3);
  });

  test('a draw is found by either spelling of its result', () async {
    fixture = await viewerOver(
      '[Event "One"]\n[Result "1-0"]\n\n1. e4 1-0\n\n'
      '[Event "Two"]\n[Result "1/2-1/2"]\n\n1. c4 1/2-1/2',
    );
    await fixture.open();
    final viewer = fixture.viewer;
    expect(viewer.games.map((g) => g.result), ['1-0', '½-½']);
    for (final draw in ['½-½', '1/2-1/2']) {
      viewer.search(draw);
      expect(viewer.gameOrder, [1], reason: draw);
    }
  });

  test(
    'the viewer lets go of a file the workspace has moved on from',
    () async {
      fixture = await viewerOver(threeGameFile);
      await fixture.open();
      final other = ChapterRef.at('/Documents/repertoires/KID/Main.pgn');
      fixture.store.documents[other] = fixture.store.documents[fixture.ref]!;
      await fixture.session.open(other);
      expect(fixture.viewer.file, isNull);
      expect(fixture.viewer.games, isEmpty);
      expect(fixture.viewer.current, isNull);
    },
  );

  test('a file gone back to with its games unchanged is listed as it was, '
      'not summarised again', () async {
    fixture = await viewerOver(threeGameFile);
    await fixture.open();
    final rows = fixture.viewer.games;
    expect(rows, hasLength(3));

    await fixture.session.showAnalysisBoard();
    expect(fixture.viewer.games, isEmpty);
    await fixture.open(game: 1);
    expect(fixture.viewer.games, same(rows));
    expect(fixture.viewer.current, 1);
  });

  test('a document another mode opened is not listed until the viewer opens '
      'it', () async {
    fixture = await viewerOver(threeGameFile);
    await fixture.session.open(fixture.ref, game: 0);
    final lines = fixture.session.chapter!.lines;
    expect(GameListing.madeFor(lines), isNull);
    expect(fixture.viewer.games, isEmpty);
    await fixture.viewer.opened(fixture.ref);
    expect(fixture.viewer.games, hasLength(3));
    expect(fixture.viewer.visible, hasLength(3));
  });

  test('closing the file empties the list', () async {
    fixture = await viewerOver(threeGameFile);
    await fixture.open();
    fixture.session.closed();
    fixture.viewer.closed();
    expect(fixture.viewer.file, isNull);
    expect(fixture.viewer.games, isEmpty);
  });

  test('the recent list that could not be read or kept says so', () async {
    fixture = await viewerOver(
      threeGameFile,
      recent: const RecentFilesUnreadable('no preferences'),
    );
    await fixture.viewer.loadRecent();
    expect(fixture.viewer.problem, 'The recent files could not be read.');
    fixture.recent.listing = const RecentFilesListed([]);
    await fixture.viewer.loadRecent();
    expect(fixture.viewer.problem, isNull);
    fixture.recent.accepting = false;
    await fixture.open();
    expect(fixture.viewer.problem, 'The recent files list was not saved.');
    expect(fixture.viewer.recent.paths, [
      fixture.ref.path,
    ], reason: 'still shown');
  });

  test('the file dialog starts beside the open file, else the last one, '
      'else in the collections folder', () async {
    fixture = await viewerOver(
      threeGameFile,
      recent: const RecentFilesListed(['/home/me/Downloads/twic.pgn']),
    );
    await fixture.viewer.browse();
    await fixture.viewer.loadRecent();
    await fixture.viewer.browse();
    await fixture.open();
    await fixture.viewer.browse();
    expect(fixture.picker.startedIn, [
      collectionsRoot,
      '/home/me/Downloads',
      collectionsRoot,
    ]);
  });

  test(
    'an edit to one game keeps the list and the game on the board',
    () async {
      fixture = await viewerOver(threeGameFile);
      await fixture.open();
      fixture.viewer.showGame(2);
      fixture.session.cursor.forward();
      fixture.session.playMove('e7e5');
      await fixture.saver.flush();
      expect(fixture.onDisk, contains('1. c4 e5 *'));
      expect(fixture.viewer.current, 2);
      expect(fixture.viewer.games.length, 3);
    },
  );

  test('a file outside Documents is opened as its copy inside', () async {
    fixture = await viewerOver(threeGameFile);
    fixture.import.copyTo = '/Documents/pgn_collections/course.pgn';
    final ref = await fixture.viewer.fileFor('/home/me/Downloads/course.pgn');
    expect(ref?.path, '/Documents/pgn_collections/course.pgn');
    expect(fixture.import.asked, ['/home/me/Downloads/course.pgn']);
    expect(fixture.viewer.problem, isNull);
  });

  test('a file already inside Documents is opened where it is', () async {
    fixture = await viewerOver(threeGameFile);
    final ref = await fixture.viewer.fileFor(fixture.ref.path);
    expect(ref, fixture.ref);
  });

  test('a copy that could not be made opens nothing and says why', () async {
    fixture = await viewerOver(threeGameFile);
    final ref = await fixture.viewer.fileFor('/home/me/Downloads/course.pgn');
    expect(ref, isNull);
    expect(
      fixture.viewer.problem,
      'Could not copy course.pgn into your Documents: no room',
    );
  });

  test('a copy that failed is said until a file opens or the recent files '
      'are read again', () async {
    fixture = await viewerOver(threeGameFile);
    const outside = '/home/me/Downloads/course.pgn';
    await fixture.viewer.fileFor(outside);
    expect(fixture.viewer.problem, isNotNull);
    await fixture.open();
    expect(fixture.viewer.problem, isNull);
    await fixture.viewer.fileFor(outside);
    expect(fixture.viewer.problem, isNotNull);
    await fixture.viewer.loadRecent();
    expect(fixture.viewer.problem, isNull);
  });

  test('the dialog answers the file to open, through the same door', () async {
    fixture = await viewerOver(threeGameFile);
    fixture.picker.answer = '/home/me/Downloads/new.pgn';
    fixture.import.copyTo = '/Documents/pgn_collections/new.pgn';
    final ref = await fixture.viewer.browse();
    expect(ref?.path, '/Documents/pgn_collections/new.pgn');
    fixture.picker.answer = null;
    expect(await fixture.viewer.browse(), isNull);
  });

  test('a folder is named from home down when it is under it', () async {
    fixture = await viewerOver(threeGameFile);
    // These fixtures put Documents at the root, which is not a home, so
    // the folder is left whole; a viewer over a real home shortens it.
    expect(
      fixture.viewer.folderShown('/Documents/pgn_collections/a.pgn'),
      '/Documents/pgn_collections',
    );
    final homed = PgnViewer(
      recent: fixture.recent,
      picker: fixture.picker,
      import: fixture.import,
      settings: fixture.settings,
      session: fixture.session,
      filter: fixture.filter,
      collections: '/home/me/Documents/pgn_collections',
    );
    addTearDown(homed.dispose);
    expect(
      homed.folderShown('/home/me/Documents/pgn_collections/a.pgn'),
      'Documents/pgn_collections',
    );
    expect(homed.folderShown('/mnt/usb/a.pgn'), '/mnt/usb');
  });

  test('with copying switched off, a file outside opens where it is', () async {
    fixture = await viewerOver(threeGameFile);
    await fixture.settings.update(
      fixture.settings.value.copyWith(copyFilesIntoDocuments: false),
    );
    final ref = await fixture.viewer.fileFor('/home/me/Downloads/course.pgn');
    expect(ref?.path, '/home/me/Downloads/course.pgn');
    expect(fixture.import.asked, isEmpty);
  });
}
