import 'package:chess_auto_prep/chess/book/book_check.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/chess/tactics/mistake_counts.dart';
import 'package:chess_auto_prep/chess/tactics/time_class.dart';
import 'package:chess_auto_prep/features/my_games/book_words.dart';
import 'package:chess_auto_prep/features/my_games/game_book.dart';
import 'package:chess_auto_prep/storage/book_file.dart';
import 'package:chess_auto_prep/storage/book_list.dart';
import 'package:chess_auto_prep/storage/book_snapshot.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/workspace/book/books.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_shelf.dart'
    show BookFileRef;
import 'package:flutter_test/flutter_test.dart';

import '../../support/book_fixture.dart';
import '../../support/scripted_files.dart';
import '../../support/scripted_store.dart';

final class _UnreadableBooks extends Fake implements BookStore {
  bool unavailable = true;

  @override
  Future<BookSnapshot> snapshot() async {
    if (unavailable) throw StateError('read failed');
    return BookSnapshot(
      value: const BookList(
        active: 'black',
        books: [
          Book(id: 'black', name: 'Black', repertoires: {'Najdorf'}),
        ],
      ),
    );
  }
}

void main() {
  late BookFixture fixture;

  setUp(() => fixture = BookFixture());
  tearDown(() => fixture.dispose());

  Future<BookChecked> watched() async {
    fixture.book.watch();
    await pumpEventQueue();
    return fixture.book.state as BookChecked;
  }

  test('an unavailable active book withholds game verdicts', () async {
    final store = _UnreadableBooks();
    final books = Books(store: store, root: '/repertoires');
    addTearDown(books.dispose);
    await books.load();
    expect(books.problem, isNotNull);
    final book = GameBook(
      accounts: fixture.accounts,
      cache: fixture.cache,
      shelf: fixture.shelf,
      books: books,
      settings: fixture.settings,
      mistakes: fixture.mistakes,
      readMistakes: () async {},
    );
    addTearDown(book.dispose);
    book.watch();
    await pumpEventQueue();
    expect(book.state, isNot(isA<BookChecked>()));
    expect(book.problem, isNotNull);

    store.unavailable = false;
    await books.load();
    await pumpEventQueue();
    expect(book.state, isA<BookChecked>());
    expect(books.includes(sicilianRef), isFalse);
  });

  test('reads nothing until a pane is watching', () async {
    fixture.book.recheck();
    await pumpEventQueue();
    expect(fixture.book.state, isA<BookReading>());
    expect(fixture.files.listings, 0);
  });

  test(
    'checks every saved game, newest first, from the user\'s side',
    () async {
      final checked = await watched();
      expect(
        [for (final c in checked.games) verdictLine(c)],
        [
          'Not in your book: 2...Nc6',
          'You left book: 2.Nc3 (book 2.Nf3)',
          'Book ended after 3...cxd4',
          'You left book: 2.Nc3 (book 2.Nf3)',
          'Another opening',
        ],
      );
      final black = checked.games[2];
      expect(black.site, GameSite.lichess);
      expect(black.file, fixture.gamesFile);
      expect(black.game.index, 2);
      expect(black.moment, 6);
    },
  );

  test('a game the review counted shows its counts; others none', () async {
    const counts = MistakeCounts(blunders: 1, inaccuracies: 3);
    fixture.mistakes.value = {'lichess_game0005': counts};
    final checked = await watched();
    expect(fixture.countReads, 1, reason: 'a pane coming up reads the set');
    expect(checked.games.first.game.id, 'lichess_game0005');
    expect(fixture.book.mistakesOf(checked.games.first), counts);
    expect(fixture.book.mistakesOf(checked.games[1]), isNull);
  });

  test('new counts from the set reach the rows without reading the games '
      'or the set again', () async {
    final checked = await watched();
    final opens = fixture.store.opens;
    var heard = 0;
    fixture.book.addListener(() => heard++);
    const counts = MistakeCounts(mistakes: 2);
    fixture.mistakes.value = {'lichess_game0004': counts};
    expect(heard, 1);
    expect(fixture.book.mistakesOf(checked.games[1]), counts);
    await pumpEventQueue();
    expect(fixture.store.opens, opens);
    expect(fixture.countReads, 1);
  });

  test('only games of the chosen time controls are checked, and choosing '
      'others reads again', () async {
    fixture.dispose();
    fixture = BookFixture(
      games: [
        for (final (i, game) in savedGames.indexed)
          game.replaceFirst(
            '[Result',
            '[TimeControl "${i.isEven ? '60+0' : '600+0'}"]\n[Result',
          ),
      ],
    );
    await fixture.settings.update(
      Settings.defaults.copyWith(myGameSpeeds: {GameSpeed.rapid}),
    );
    expect((await watched()).games, hasLength(2));
    await fixture.settings.update(Settings.defaults);
    await pumpEventQueue();
    expect((fixture.book.state as BookChecked).games, hasLength(5));
  });

  test('groups the games that left the same way, most often first', () async {
    final checked = await watched();
    final mine = checked.waysOf(Deviation.mine);
    expect(mine, hasLength(1));
    expect(
      [for (final g in mine.single.games) g.game.date],
      ['2026.09.20', '2026.09.18'],
    );
    expect(checked.waysOf(Deviation.theirs).single.verdict.played, '2...Nc6');
    expect(checked.waysOf(Deviation.bookEnded).single.games, hasLength(1));
    expect(checked.ways.first, same(mine.single));
  });

  test('finds the game a file holds, and the ones either side of it', () async {
    final checked = await watched();
    final second = checked.games[1];
    expect(fixture.book.find(fixture.gamesFile, second.game.index), second);
    expect(fixture.book.find(fixture.gamesFile, 99), isNull);
    expect(
      fixture.book.step(fixture.gamesFile, second.game.index, 1),
      checked.games[2],
    );
    expect(
      fixture.book.step(fixture.gamesFile, checked.games.first.game.index, -1),
      isNull,
    );
  });

  test('the search narrows the list, and a step walks only the games it '
      'finds', () async {
    final checked = await watched();
    fixture.book.search(' NC3 ');
    expect(fixture.book.query, 'nc3');
    final shown = fixture.book.shown;
    expect([for (final c in shown) c.game.date], ['2026.09.20', '2026.09.18']);
    final file = fixture.gamesFile;
    expect(fixture.book.step(file, shown.first.game.index, 1), shown.last);
    expect(fixture.book.step(file, shown.last.game.index, 1), isNull);
    // From a game the search hides, a step goes to the nearest one it finds
    // that way.
    final hidden = checked.games[2];
    expect(fixture.book.step(file, hidden.game.index, -1), shown.first);
    expect(fixture.book.step(file, hidden.game.index, 1), shown.last);
    fixture.book.search('');
    expect(fixture.book.shown, checked.games);
  });

  test('a course file\'s chapter is read as its own book, and opens as '
      'that chapter', () async {
    const course =
        '// Color: White\n\n'
        '[Event "Sicilian"]\n[ChapterName "Open"]\n[Result "*"]\n\n'
        '1. e4 c5 2. Nf3 d6 3. d4 *\n\n'
        '[Event "Sicilian"]\n[ChapterName "Alapin"]\n[Result "*"]\n\n'
        '1. e4 c5 2. c3 d5 *\n';
    fixture.store.documents[sicilianRef] = Opened(
      course,
      scriptedRevision(course),
    );
    final open = ChapterRef.at(sicilianRef.path, section: 'Open');
    final alapin = ChapterRef.at(sicilianRef.path, section: 'Alapin');
    fixture.files.listing = Repertoires([
      RepertoireFolder(
        name: 'e4',
        path: '/repertoires/e4',
        modified: DateTime(2026),
        chapters: [open, alapin],
      ),
      folder('Najdorf', ['Main']),
    ]);
    final checked = await watched();
    // 2.Nc3 left both chapters, each of them one line through 1...c5.
    final left = checked.games[1].verdict as LeftBook;
    final byMove = {for (final move in left.book) move.label: move};
    expect(byMove.keys, unorderedEquals(['2.Nf3', '2.c3']));
    expect(byMove['2.Nf3']!.lines, 1);
    expect(byMove['2.Nf3']!.file.ref, open);
    expect(byMove['2.c3']!.lines, 1);
    expect(byMove['2.c3']!.file.ref, alapin);
    expect(byMove['2.c3']!.place.file.name, 'Alapin');
  });

  test('reads again when new games are saved while it is watched', () async {
    await watched();
    fixture.saveGames([
      ...savedGames,
      myGame('game0006', '2026.09.22', '1. e4 c5 2. Nf3 d6 3. d4'),
    ]);
    fixture.book.recheck();
    await pumpEventQueue();
    final checked = fixture.book.state as BookChecked;
    expect(checked.games, hasLength(6));
    expect(verdictLine(checked.games.first), 'In book to the end');
  });

  test('a changed repertoire changes the verdicts on the next read', () async {
    await watched();
    const withNc3 =
        '$whiteSicilian\n[Event "Sicilian"]\n[Result "*"]\n\n1. e4 c5 2. Nc3 *\n';
    fixture.store.documents[sicilianRef] = Opened(
      withNc3,
      scriptedRevision(withNc3),
    );
    fixture.book.recheck();
    await pumpEventQueue();
    final checked = fixture.book.state as BookChecked;
    expect(verdictLine(checked.games[1]), 'Book ended after 2.Nc3');
    expect(verdictLine(checked.games[3]), 'In book to the end');
    expect(checked.waysOf(Deviation.mine), isEmpty);
  });

  test(
    'with no book chosen the games are read against every repertoire',
    () async {
      fixture.books.activate(null);
      final checked = await watched();
      expect(checked.games, hasLength(5));
      expect(checked.games.any((g) => g.verdict is! NoBook), isTrue);
      expect(checked.ways, isNotEmpty);
    },
  );

  test('a game of a side the book has nothing for says so on the Book tab '
      'and not on its row', () async {
    final game = (await watched()).games.first;
    final checked = CheckedGame(
      file: game.file,
      site: game.site,
      game: game.game,
      verdict: const NoBook(),
    );
    expect(verdictLine(checked), isNotEmpty);
    expect(verdictTag(checked), ('', ''));
  });

  test('says so when no username is saved', () async {
    await fixture.accounts.setUsername(GameSite.lichess, null);
    fixture.book.watch();
    await pumpEventQueue();
    expect(fixture.book.state, isA<BookNoAccounts>());
  });

  test('a read overtaken by a later one is dropped', () async {
    var told = 0;
    fixture.book.addListener(() => told++);
    fixture.files.hold = true;
    fixture.book.watch();
    await pumpEventQueue();
    fixture.saveGames([savedGames.first]);
    fixture.book.recheck();
    await pumpEventQueue();
    fixture.files
      ..hold = false
      ..releaseAll();
    await pumpEventQueue();
    expect(told, 1);
    expect((fixture.book.state as BookChecked).games, hasLength(1));
  });
  test('an unreadable repertoire listing is a problem, not a book with '
      'nothing in it', () async {
    fixture.files.listing = const RepertoiresUnreadable('Permission denied');
    fixture.book.watch();
    await pumpEventQueue();
    expect(fixture.book.state, isA<BookReading>());
    expect(fixture.book.problem, contains('Permission denied'));

    // A later read that fails keeps the comparison it had.
    fixture.files.listing = Repertoires([
      folder('e4', ['Sicilian']),
      folder('Najdorf', ['Main']),
    ]);
    fixture.book.recheck();
    await pumpEventQueue();
    final before = fixture.book.state as BookChecked;
    fixture.files.listing = const RepertoiresUnreadable('Permission denied');
    fixture.book.recheck();
    await pumpEventQueue();
    expect(fixture.book.state, same(before));
    expect(fixture.book.problem, isNotNull);
  });

  test(
    'one unreadable saved-games file leaves out only its own account',
    () async {
      await fixture.accounts.setUsername(GameSite.chesscom, 'Me');
      fixture.store.documents[fixture.cache.refFor(GameSite.chesscom, 'Me')] =
          const Unreadable('not text');
      fixture.book.watch();
      await pumpEventQueue();
      final checked = fixture.book.state as BookChecked;
      expect(checked.games, hasLength(5));
      expect(checked.games.every((g) => g.site == GameSite.lichess), isTrue);
      expect(fixture.book.problem, 'Could not read your Chess.com games.');
    },
  );
}
