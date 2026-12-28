import 'package:chess_auto_prep/app/document_tabs.dart';
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/saved_place.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/pane_tabs.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';
import '../support/viewer_fixture.dart';
import '../support/window_fixture.dart';

/// The row of tabs under a player quicker than the disk, with people opened
/// in Players, and at a launch from settings some other version left.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  final games = collectionRef('Games');
  final more = collectionRef('More');
  void putGames(WindowFixture w) {
    for (final ref in [games, more]) {
      w.store.documents[ref] = Opened(
        threeGameFile,
        scriptedRevision(threeGameFile),
      );
    }
  }

  DocumentTabs documents() => w.requests.documents;
  PaneTabs<Object> tabs() => documents().tabs;
  List<String> titles([WindowFixture? of]) {
    final row = (of ?? w).requests.documents.tabs;
    return [for (final id in row.open) row.tabOf(id).title];
  }

  Future<void> go(Mode mode) async {
    w.requests.switchTo(mode);
    await pumpEventQueue();
  }

  /// Every read asked for is answered and whatever waited for it is over.
  Future<void> answer(List<Future<void>> waiting) async {
    w.store.hold = false;
    w.store.releaseAll();
    await Future.wait(waiting);
    await pumpEventQueue();
  }

  group('while the disk is slow', () {
    setUp(() async {
      putGames(w);
      await w.requests.open(benkoMain);
      await w.requests.openFile(games);
      await w.requests.openFile(more);
      expect(tabs().open, [benkoMain, games, more]);
      w.store.hold = true;
    });

    test('a tab closed while it comes up is closed', () async {
      final picked = documents().select(games);
      await pumpEventQueue();
      final closed = documents().close(games);
      await pumpEventQueue();
      await answer([picked, closed]);
      expect(tabs().open, [benkoMain, more]);
      expect(tabs().selected, more);
    });

    test('nor does Back bring it, closed on the way there', () async {
      await answer([]);
      await documents().select(benkoMain);
      w.store.hold = true;
      final back = w.requests.back();
      await pumpEventQueue();
      final closed = documents().close(more);
      await pumpEventQueue();
      await answer([back, closed]);
      expect(tabs().open, [benkoMain, games]);
      expect(tabs().selected, benkoMain);
      expect(w.requests.mode, Mode.repertoires);
    });

    test('two tabs closed one after the other are both closed', () async {
      final first = documents().close(more);
      await pumpEventQueue();
      final second = documents().close(games);
      await pumpEventQueue();
      await answer([first, second]);
      expect(tabs().open, [benkoMain]);
      expect(tabs().selected, benkoMain);
    });

    test('Ctrl+W pressed twice closes two', () async {
      final first = documents().closeUp();
      await pumpEventQueue();
      final second = documents().closeUp();
      await pumpEventQueue();
      await answer([first, second]);
      expect(tabs().open, [benkoMain]);
    });

    test(
      'a tab closed goes, whatever is picked before the next is up',
      () async {
        final closed = documents().close(more);
        await pumpEventQueue();
        final picked = documents().select(benkoMain);
        await pumpEventQueue();
        await answer([closed, picked]);
        expect(tabs().open, [benkoMain, games]);
        expect(tabs().selected, benkoMain);
      },
    );

    test(
      'a tab closed goes, though a file for another mode is on its way',
      () async {
        await answer([]);
        await go(Mode.databases);
        w.store.hold = true;
        final opened = w.requests.open(kidMain, mode: Mode.repertoires);
        await pumpEventQueue();
        final closed = documents().close(more);
        await pumpEventQueue();
        await answer([opened, closed]);
        expect(tabs().isOpen(more), isFalse);
        expect(tabs().isOpen(kidMain), isTrue);
      },
    );

    test('and whichever page is gone to', () async {
      final closed = documents().close(more);
      await pumpEventQueue();
      w.requests.switchTo(Mode.bughouse);
      await pumpEventQueue();
      await answer([closed]);
      expect(tabs().open, [benkoMain, games, Mode.bughouse]);
      expect(tabs().selected, Mode.bughouse);
    });
  });

  test('the next tab goes past one that is out of reach', () async {
    putGames(w);
    await w.requests.open(benkoMain);
    await w.requests.openFile(games);
    await w.requests.openFile(more);
    w.store.documents[games] = const Unreadable('no permission');
    await documents().step(-1);
    expect(tabs().selected, benkoMain);
    expect(tabs().open, [benkoMain, games, more]);
    await documents().step(1);
    expect(tabs().selected, more);
  });

  test(
    'a new board over a page nothing was opened before is the first',
    () async {
      w.dispose();
      w = WindowFixture(
        settings: SettingsStore(
          initial: Settings(lastPlace: SavedPlace(mode: Mode.bughouse.name)),
        ),
      );
      await w.parts.start();
      await w.parts.resumed;
      await pumpEventQueue();
      await documents().newBoard();
      expect(titles(), ['Bughouse', 'Analysis']);
    },
  );

  test('a tab closed behind a page makes no second empty board', () async {
    final first = tabs().selected;
    await documents().newBoard();
    final second = tabs().selected;
    await go(Mode.bughouse);
    await documents().close(second);
    expect(tabs().open, [first, Mode.bughouse]);
    await go(Mode.study);
    expect(tabs().open, [first, Mode.bughouse]);
    expect(tabs().selected, first);
  });

  group('people', () {
    late Player jane;
    late Player bob;

    setUp(() async {
      putGames(w);
      final directory = w.parts.players.directory;
      jane = Player.create('Jane Doe');
      bob = Player.create('Bob Roe');
      await directory.save(jane);
      await directory.save(bob);
      await go(Mode.players);
    });

    Future<void> open(Player person) async {
      w.requests.openFromPage(Mode.players, person.id);
      await pumpEventQueue();
    }

    test('opened from the list have a tab each, and keep it', () async {
      await open(jane);
      w.session.playMove('e2e4');
      final janes = tabs().selected;
      await documents().select(Mode.players);
      await open(bob);
      expect(titles(), ['Jane Doe', 'Players', 'Bob Roe']);
      expect(w.session.tree!.children, isEmpty, reason: 'Jane’s move');
      await documents().select(janes);
      expect(w.requests.opened(Mode.players), jane.id);
      expect(w.session.tree!.children, hasLength(1));
      // From the list again, each comes back to their own.
      await documents().select(Mode.players);
      await open(bob);
      await open(jane);
      expect(tabs().selected, janes);
      expect(titles(), ['Jane Doe', 'Players', 'Bob Roe']);
    });

    test(
      'stepped through share the board until something is done on it',
      () async {
        await open(jane);
        await open(bob);
        expect(titles(), ['Bob Roe', 'Players']);
        w.session.playMove('e2e4');
        await open(jane);
        expect(titles(), ['Bob Roe', 'Players', 'Jane Doe']);
        expect(w.session.tree!.children, isEmpty);
        await w.requests.back();
        await pumpEventQueue();
        expect(w.requests.opened(Mode.players), bob.id);
        expect(w.session.tree!.children, hasLength(1));
        // Where Jane was then, Bob has made his own.
        await w.requests.back();
        await pumpEventQueue();
        expect(w.requests.opened(Mode.players), jane.id);
        expect(titles(), ['Bob Roe', 'Players', 'Jane Doe']);
        expect(w.session.tree!.children, isEmpty);
      },
    );

    test('have their own games up, not the last person’s', () async {
      await open(jane);
      await w.requests.open(games, game: 1);
      expect(titles(), ['Jane Doe', 'Players']);
      await open(bob);
      expect(w.session.isScratch, isTrue);
      expect(titles(), ['Jane Doe', 'Players', 'Bob Roe']);
      await documents().select(games);
      expect(w.requests.opened(Mode.players), jane.id);
    });

    test('have the one board they were opened on go by them', () async {
      await open(jane);
      w.session.playMove('e2e4');
      await w.requests.analysis.newEmptyAnalysis();
      expect(titles(), ['Jane Doe', 'Players', 'Analysis']);
      expect(
        tabs().tabOf(tabs().selected).hint,
        'Players · Jane Doe · Analysis',
      );
      await documents().newBoard();
      expect(titles(), ['Jane Doe', 'Players', 'Analysis', 'Analysis 2']);
    });

    test('renamed rename their tab at once', () async {
      await open(jane);
      await w.parts.players.directory.save(
        jane.edited({'name': 'Jane Smith'}),
        expected: jane,
      );
      await pumpEventQueue();
      expect(titles(), ['Jane Smith', 'Players']);
    });

    test('removed leave a board that can still be gone to', () async {
      await open(jane);
      w.session.playMove('e2e4');
      final board = tabs().selected;
      await documents().select(Mode.players);
      await w.parts.players.directory.remove(jane);
      await pumpEventQueue();
      expect(tabs().isOpen(board), isTrue);
      await documents().select(board);
      await pumpEventQueue();
      expect(tabs().selected, board);
      expect(w.requests.onPage, isFalse);
      expect(w.session.tree!.children, hasLength(1));
    });

    test('removed take the board nothing was done on with them', () async {
      await open(jane);
      await documents().select(Mode.players);
      await open(bob);
      expect(titles(), ['Jane Doe', 'Players', 'Bob Roe']);
      await w.parts.players.directory.remove(jane);
      await pumpEventQueue();
      expect(titles(), ['Players', 'Bob Roe']);
      await w.parts.players.directory.remove(bob);
      await pumpEventQueue();
      expect(titles(), ['Players']);
      expect(tabs().selected, Mode.players);
      await go(Mode.study);
      expect(titles(), ['Players', 'Analysis']);
    });

    test('removed while their board is up leave it as a board', () async {
      await documents().newBoard();
      await go(Mode.players);
      await open(jane);
      w.session.playMove('e2e4');
      final board = tabs().selected;
      await w.parts.players.directory.remove(jane);
      await pumpEventQueue();
      expect(tabs().selected, Mode.players);
      expect(titles().toSet(), hasLength(titles().length));
      await documents().select(board);
      await pumpEventQueue();
      expect(tabs().selected, board);
      expect(titles().toSet(), hasLength(titles().length));
    });
  });

  group('a launch from settings', () {
    Future<WindowFixture> launch(Settings settings) async {
      final next = WindowFixture(settings: SettingsStore(initial: settings));
      addTearDown(next.dispose);
      putGames(next);
      await next.parts.start();
      await next.parts.resumed;
      await pumpEventQueue();
      return next;
    }

    final kidTab = SavedPlace(mode: Mode.repertoires.name, path: kidMain.path);

    test(
      'of v2.1.2, with no page in its tabs, has the page it was left on',
      () async {
        final next = await launch(
          Settings(
            openTabs: [
              kidTab,
              SavedPlace(mode: 'pgnViewer', path: games.path),
            ],
            lastPlace: const SavedPlace(mode: 'bughouse'),
          ),
        );
        expect(titles(next), ['KID', 'Games', 'Bughouse']);
        expect(next.requests.mode, Mode.bughouse);
      },
    );

    test('with words it does not know leaves those out, and a file named '
        'under a page is a file still', () async {
      final next = await launch(
        Settings(
          openTabs: [
            const SavedPlace(mode: 'holodeck'),
            SavedPlace(mode: 'holodeck', path: kidMain.path),
            kidTab,
            kidTab,
            const SavedPlace(mode: 'repertoires'),
            const SavedPlace(mode: 'databases'),
            const SavedPlace(mode: 'databases'),
            SavedPlace(mode: 'bughouse', path: games.path, game: 1),
            SavedPlace(mode: 'players', path: more.path, player: 'nobody'),
          ],
          lastPlace: kidTab,
        ),
      );
      expect(titles(next), ['KID', 'Databases', 'Games', 'More']);
      final documents = next.requests.documents;
      for (final ref in [games, more]) {
        await documents.select(ref);
        await pumpEventQueue();
        expect(documents.tabs.selected, ref);
        expect(next.session.source, ref);
        expect(next.requests.mode, Mode.pgnViewer);
      }
    });

    test('with someone removed since still shows their game', () async {
      final next = await launch(
        Settings(
          openTabs: [
            kidTab,
            SavedPlace(
              mode: Mode.players.boardName,
              path: games.path,
              game: 1,
              player: 'gone',
            ),
          ],
          lastPlace: kidTab,
        ),
      );
      await next.requests.documents.select(games);
      await pumpEventQueue();
      expect(next.requests.documents.tabs.selected, games);
      expect(next.session.source, games);
      expect(next.session.game, 1);
    });
  });
}
