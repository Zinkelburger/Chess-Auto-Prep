import 'package:chess_auto_prep/app/document_tabs.dart';
import 'package:chess_auto_prep/app/exit_guard.dart';
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/request_result.dart';
import 'package:chess_auto_prep/chess/bughouse/table.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/saved_place.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/pane_tabs.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';
import '../support/study_fixture.dart';
import '../support/viewer_fixture.dart';
import '../support/window_fixture.dart';

/// The one row of tabs over every mode: a tab that was seen stays until it is
/// closed or its document is deleted, a page has a tab like a document, and
/// going round the modes piles none up.
void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  final games = collectionRef('Games');
  void putGames() => w.store.documents[games] = Opened(
    threeGameFile,
    scriptedRevision(threeGameFile),
  );

  DocumentTabs documents() => w.requests.documents;
  PaneTabs<Object> tabs() => documents().tabs;
  Object up() => tabs().selected;
  List<String> titles() => [
    for (final id in tabs().open) tabs().tabOf(id).title,
  ];

  Future<void> go(Mode mode) async {
    w.requests.switchTo(mode);
    await pumpEventQueue();
  }

  group('a chapter inside another', () {
    const parent = '3. Nxe5 d6 4. Nf3 Nxe4';
    final ruy = ChapterRef.at('/repertoires/Ruy Lopez/Main.pgn');
    final over = ChapterRef.at('/repertoires/Ruy Lopez/$parent.pgn');
    final inside = ChapterRef.at('/repertoires/Ruy Lopez/$parent/Main.pgn');
    setUp(() {
      final text = (w.store.documents[kidMain]! as Opened).text;
      for (final ref in [ruy, over, inside]) {
        w.store.documents[ref] = Opened(text, scriptedRevision(text));
      }
    });
    List<String?> hints() => [
      for (final id in tabs().open) tabs().tabOf(id).hint,
    ];

    test('goes by its repertoire and its own name, and the one it is in by '
        'its name', () async {
      await w.requests.open(over);
      await w.requests.open(inside);
      expect(titles(), [parent, 'Ruy Lopez · Main']);
      expect(hints(), [
        'Repertoires · Ruy Lopez · $parent',
        'Repertoires · Ruy Lopez · $parent › Main',
      ]);
    });

    test('is not called by the repertoire alone', () async {
      await w.requests.open(inside);
      expect(titles(), ['Ruy Lopez · Main']);
    });

    test('says what it is in beside one of the same name', () async {
      await w.requests.open(ruy);
      await w.requests.open(inside);
      expect(titles(), ['Ruy Lopez · Main', 'Ruy Lopez · $parent › Main']);
    });

    test('a trap looked at for it goes by the repertoire', () async {
      await w.requests.open(inside);
      await w.requests.analysis.openLine(
        root: Fen.initial,
        sans: const ['a4'],
        ply: 1,
        side: Side.black,
        lookedAt: (what: 'Trap', from: inside),
      );
      expect(titles().last, 'Trap · Ruy Lopez');
    });
  });

  group('a new tab', () {
    test('stays when another is picked, and comes back', () async {
      await w.requests.open(kidMain);
      await documents().newBoard();
      final added = up();
      expect(tabs().open, [kidMain, added]);
      await documents().select(kidMain);
      expect(tabs().open, [kidMain, added]);
      expect(up(), kidMain);
      await documents().select(added);
      expect(up(), added);
      expect(w.session.isScratch, isTrue);
    });

    test('comes with every press, even two at once', () async {
      await w.requests.open(kidMain);
      await documents().newBoard();
      await Future.wait([documents().newBoard(), documents().newBoard()]);
      expect(titles(), ['KID', 'Analysis', 'Analysis 2', 'Analysis 3']);
      expect(up(), tabs().open.last);
    });

    test('is of its mode: no other takes it, and its tab goes there', () async {
      await w.requests.open(kidMain);
      await documents().newBoard();
      final added = up();
      await go(Mode.study);
      expect(up(), isNot(added));
      expect(tabs().open, hasLength(3));
      await go(Mode.myGames);
      expect(tabs().open, hasLength(3), reason: 'the empty board came along');
      await documents().select(added);
      expect(w.requests.mode, Mode.repertoires);
    });

    test('is the document’s that is opened on it', () async {
      putGames();
      await w.requests.open(kidMain);
      await documents().newBoard();
      await w.requests.open(benkoMain);
      expect(tabs().open, [kidMain, benkoMain]);
      // Its place in the row too.
      await documents().newBoard();
      tabs().move(up(), before: kidMain);
      await w.requests.openFile(games);
      expect(tabs().open, [games, kidMain, benkoMain]);
      // A document with a tab of its own leaves the new one.
      await documents().newBoard();
      final added = up();
      await w.requests.open(kidMain, mode: Mode.repertoires);
      expect(tabs().open, [games, kidMain, benkoMain, added]);
    });

    test('is not made when the user stays with unsaved words', () async {
      await w.requests.open(kidMain);
      w.store.saves.add(const SaveRefused('not now'));
      w.session.setComment(const NodePath.root(), 'A note');
      await w.saver.flush();
      w.question.answer = DraftChoice.keepWaiting;
      await documents().newBoard();
      expect(tabs().open, [kidMain]);
      expect(up(), kidMain);
      // Nor does closing the tab, or a page, move them.
      expect(await documents().close(kidMain), isFalse);
      await go(Mode.bughouse);
      expect(await documents().close(kidMain), isFalse);
      expect(tabs().open, [kidMain, Mode.bughouse]);
      await documents().close(Mode.bughouse);
      expect(up(), kidMain);
      expect(w.session.commentAt(const NodePath.root()), 'A note');
    });

    test('from a page is a board in Repertoires, on Read', () async {
      await w.requests.open(kidMain);
      w.requests.train(true);
      await go(Mode.bughouse);
      await documents().newBoard();
      expect(w.requests.mode, Mode.repertoires);
      expect(w.requests.training, isFalse);
      expect(tabs().open, [kidMain, Mode.bughouse, up()]);
      expect(w.session.isScratch, isTrue);
    });
  });

  group('a page', () {
    test(
      'has a tab once visited, and is as it was when gone back to',
      () async {
        await w.requests.open(kidMain);
        await go(Mode.bughouse);
        expect(titles(), ['KID', 'Bughouse']);
        expect(up(), Mode.bughouse);
        w.lab.play(BoardNumber.one, 'e2e4');
        final line = w.lab.line;

        await documents().select(kidMain);
        expect(w.requests.mode, Mode.repertoires);
        expect(up(), kidMain);
        expect(tabs().open, [kidMain, Mode.bughouse]);

        await documents().select(Mode.bughouse);
        expect(w.requests.mode, Mode.bughouse);
        expect(up(), Mode.bughouse);
        expect(w.session.source, kidMain, reason: 'the board behind it');

        expect(await documents().close(Mode.bughouse), isTrue);
        expect(tabs().open, [kidMain]);
        expect(w.lab.line, same(line));
        await go(Mode.bughouse);
        expect(w.lab.line, same(line), reason: 'closing it threw nothing away');
      },
    );

    test('closed, goes to what was up before it, page or document', () async {
      await w.requests.open(kidMain);
      await go(Mode.databases);
      await go(Mode.bughouse);
      await documents().close(Mode.bughouse);
      expect(w.requests.mode, Mode.databases);
      expect(up(), Mode.databases);
      await documents().close(Mode.databases);
      expect(w.requests.mode, Mode.repertoires);
      expect(up(), kidMain);
    });

    test('closed while another is up, moves nothing', () async {
      await go(Mode.databases);
      await w.requests.open(kidMain, mode: Mode.repertoires);
      await go(Mode.repertoires);
      await documents().close(Mode.databases);
      expect(up(), kidMain);
      expect(tabs().open.contains(Mode.databases), isFalse);
    });

    test('closed last, leaves the board it was gone to from', () async {
      await go(Mode.study);
      final board = up();
      await go(Mode.bughouse);
      await documents().close(board);
      expect(tabs().open, [Mode.bughouse]);
      expect(w.requests.mode, Mode.bughouse);
      expect(await documents().close(Mode.bughouse), isTrue);
      expect(w.requests.mode, Mode.study);
      expect(titles(), ['Analysis']);
      expect(w.session.isScratch, isTrue);
    });

    test(
      'is where Back and Forward go, its tab again if it was closed',
      () async {
        await w.requests.open(kidMain);
        await go(Mode.bughouse);
        await documents().close(Mode.bughouse);
        expect(await w.requests.back(), isA<RequestDone>());
        expect(up(), Mode.bughouse);
        expect(await w.requests.forward(), isA<RequestDone>());
        expect(up(), kidMain);
      },
    );

    test('keeps the row as it is while a document behind it closes', () async {
      putGames();
      await w.requests.open(kidMain);
      await w.requests.openFile(games);
      await go(Mode.bughouse);
      expect(await documents().close(games), isTrue);
      expect(w.requests.mode, Mode.bughouse);
      expect(titles(), ['KID', 'Bughouse']);
      await go(Mode.repertoires);
      expect(up(), kidMain);
      expect(titles(), ['KID', 'Bughouse']);
    });

    test('a game opened from it has its own tab, not that of the board '
        'behind', () async {
      putGames();
      await documents().newBoard();
      final boards = tabs().open;
      await go(Mode.databases);
      await w.requests.openFile(games);
      expect(tabs().open, [...boards, Mode.databases, games]);
      await documents().close(games);
      expect(up(), Mode.databases, reason: 'where it was opened from');
    });
  });

  group('closing', () {
    test('the one tab there is: a board with moves gives an empty one, and '
        'that stays', () async {
      w.session.playMove('e2e4');
      expect(tabs().tabOf(up()).closes, isTrue);
      expect(await documents().close(up()), isTrue);
      expect(titles(), ['Analysis']);
      expect(w.session.tree!.children, isEmpty);
      expect(tabs().tabOf(up()).closes, isFalse);
      expect(await documents().close(up()), isFalse);
      expect(titles(), ['Analysis']);
      w.session.playMove('d2d4');
      expect(tabs().tabOf(up()).closes, isTrue);
    });

    test('goes back through the tabs in the order they were up', () async {
      putGames();
      await w.requests.open(kidMain);
      await w.requests.open(benkoMain);
      await w.requests.openFile(games);
      await documents().select(kidMain);
      await documents().close(kidMain);
      expect(up(), games);
      expect(w.requests.mode, Mode.pgnViewer);
      await documents().close(games);
      expect(up(), benkoMain);
      expect(w.requests.mode, Mode.repertoires);
    });

    test('passes over a file that is out of reach, and says so', () async {
      putGames();
      await w.requests.openFile(games);
      await go(Mode.databases);
      await go(Mode.repertoires);
      await w.requests.open(kidMain);
      await w.requests.open(benkoMain);
      w.store.documents.remove(kidMain);
      await documents().close(benkoMain);
      expect(up(), Mode.databases);
      expect(w.requests.status.text, 'Main is no longer on disk');
      expect(tabs().isOpen(kidMain), isTrue);
    });

    test('an empty board, Back brings its mode and not the board', () async {
      await w.requests.open(kidMain);
      await go(Mode.study);
      final empty = up();
      await documents().close(empty);
      expect(up(), kidMain);
      await w.requests.back();
      expect(w.requests.mode, Mode.study);
      expect(titles(), ['KID', 'Analysis']);
    });
  });

  test(
    'going round every mode opens one tab a page and one empty board',
    () async {
      for (var round = 0; round < 3; round++) {
        for (final mode in Mode.values) {
          await go(mode);
          expect(w.requests.mode, mode);
          expect(tabs().isOpen(up()), isTrue);
        }
      }
      expect(titles(), [
        'Analysis',
        'Players',
        'Databases',
        'Engine tournament',
        'Bughouse',
      ]);
    },
  );

  group('names', () {
    test('are short until two read alike, and whole on hover', () async {
      final study = studyRef('Openings');
      final file = collectionRef('Openings');
      for (final ref in [study, file]) {
        w.store.documents[ref] = Opened(
          threeChapterStudy,
          scriptedRevision(threeChapterStudy),
        );
      }
      await w.requests.open(kidMain);
      await w.requests.openStudy(study);
      expect(titles(), ['KID', 'Openings']);
      expect(tabs().tabOf(kidMain).hint, 'Repertoires · KID · Main');
      expect(tabs().tabOf(study).hint, 'Study · Openings');
      await w.requests.openFile(file);
      expect(titles(), ['KID', 'Study · Openings', 'Viewer · Openings']);
      await documents().close(study);
      expect(titles(), ['KID', 'Openings']);
    });

    test('of a repertoire’s Main is the repertoire’s until another of its '
        'chapters is open', () async {
      final sidelines = ChapterRef.at('/repertoires/KID/Sidelines.pgn');
      w.store.documents[sidelines] = w.store.documents[kidMain]!;
      await w.requests.open(benkoMain);
      await w.requests.open(kidMain);
      expect(titles(), ['benko', 'KID']);
      await w.requests.open(sidelines);
      expect(titles(), ['benko', 'KID · Main', 'Sidelines']);
      await documents().close(sidelines);
      expect(titles(), ['benko', 'KID']);
    });

    test('of the viewer’s files are its list’s, the file’s own on '
        'hover', () async {
      const course = "LTR King's Indian Defense Part";
      final parts = [
        collectionRef('$course 1 - Gawain Jones'),
        collectionRef('$course 2 - Gawain Jones (2)'),
        collectionRef('Slav - Smith'),
      ];
      for (final ref in parts) {
        w.store.documents[ref] = w.store.documents[kidMain]!;
        await w.requests.openFile(ref);
      }
      expect(titles(), [
        "King's Indian Defense Part 1",
        "King's Indian Defense Part 2",
        'Slav',
      ]);
      final listed = w.requests.viewer.fileNames;
      expect(titles(), [for (final ref in parts) listed[ref.path]!.title]);
      expect(
        tabs().tabOf(parts[1]).hint,
        'PGN Viewer · $course 2 - Gawain Jones (2)',
      );
      final slav = collectionRef('Slav - Jones');
      w.store.documents[slav] = w.store.documents[kidMain]!;
      await w.requests.openFile(slav);
      expect(titles().skip(2), ['Slav - Smith', 'Slav - Jones']);
    });

    test('of the board a person was opened on is theirs', () async {
      w.requests.openedName = (mode, id) => {'jane': 'Jane Doe'}[id];
      await go(Mode.players);
      w.requests.openFromPage(Mode.players, 'jane');
      await pumpEventQueue();
      expect(titles(), ['Jane Doe', 'Players']);
      expect(tabs().tabOf(up()).hint, 'Players · Jane Doe');
      final board = up();
      // No other mode takes it from them.
      await go(Mode.study);
      expect(titles(), ['Jane Doe', 'Players', 'Analysis']);
      await documents().select(Mode.players);
      expect(w.requests.onPage, isTrue);
      await documents().select(board);
      expect(w.requests.opened(Mode.players), 'jane');
      expect(up(), board);
    });

    test('of a person’s games is the person’s, the file on hover, and '
        'both where two are open', () async {
      w.requests.openedName = (mode, id) => {'jane': 'Jane Doe'}[id];
      putGames();
      await go(Mode.players);
      w.requests.openFromPage(Mode.players, 'jane');
      await w.requests.open(games, game: 0);
      await pumpEventQueue();
      expect(tabs().tabOf(games).title, 'Jane Doe');
      expect(tabs().tabOf(games).hint, 'Players · Jane Doe · ${games.name}');
      final others = collectionRef('club');
      w.store.documents[others] = w.store.documents[games]!;
      await w.requests.open(others, game: 0);
      await pumpEventQueue();
      expect(tabs().tabOf(games).title, 'Jane Doe · ${games.name}');
      expect(tabs().tabOf(others).title, 'Jane Doe · ${others.name}');
    });
  });

  test('the next and previous tab go round the row, pages and all', () async {
    putGames();
    await w.requests.open(kidMain);
    await go(Mode.bughouse);
    await w.requests.openFile(games);
    expect(tabs().open, [kidMain, Mode.bughouse, games]);
    await documents().step(1);
    expect(up(), kidMain);
    await documents().step(1);
    expect(up(), Mode.bughouse);
    expect(w.requests.mode, Mode.bughouse);
    await documents().step(1);
    expect(up(), games);
    await documents().step(-1);
    expect(up(), Mode.bughouse);
    // Pressed again before the first has come up, it goes one further.
    final steps = [documents().step(-1), documents().step(-1)];
    await Future.wait(steps);
    expect(up(), games);
  });

  group('the next launch', () {
    Future<WindowFixture> launch(Settings settings) async {
      final next = WindowFixture(settings: SettingsStore(initial: settings));
      addTearDown(next.dispose);
      await next.parts.start();
      await next.parts.resumed;
      await pumpEventQueue();
      return next;
    }

    test('has the pages in their places too, and opens on the one that was '
        'up with no board nobody opened', () async {
      final before = await launch(const Settings());
      await before.requests.open(kidMain);
      before.requests.switchTo(Mode.bughouse);
      await pumpEventQueue();
      before.requests.switchTo(Mode.databases);
      await pumpEventQueue();
      final kept = before.settings.value;
      expect(kept.openTabs.map((tab) => tab.mode), [
        'repertoires',
        'bughouse',
        'databases',
      ]);

      final after = await launch(kept);
      final documents = after.requests.documents;
      expect(after.requests.mode, Mode.databases);
      expect(documents.tabs.open, [kidMain, Mode.bughouse, Mode.databases]);
      expect(documents.tabs.selected, Mode.databases);
      after.requests.switchTo(Mode.repertoires);
      await pumpEventQueue();
      expect(documents.tabs.selected, kidMain);
      expect(documents.tabs.open, hasLength(3));
    });

    test('left on a page with nothing else open, a mode gone to has its '
        'empty board', () async {
      final next = await launch(
        Settings(lastPlace: SavedPlace(mode: Mode.bughouse.name)),
      );
      final row = next.requests.documents.tabs;
      expect(row.open, [Mode.bughouse]);
      next.requests.switchTo(Mode.study);
      await pumpEventQueue();
      expect(row.open, [Mode.bughouse, next.session.analysisPage]);
      expect(row.selected, next.session.analysisPage);
    });
  });

  test('a position set up from a page is up in its tab', () async {
    await go(Mode.databases);
    await w.requests.analysis.openPosition(Fen.initial, side: Side.white);
    expect(w.requests.mode, Mode.repertoires);
    expect(up(), w.session.analysisPage);
  });
}
