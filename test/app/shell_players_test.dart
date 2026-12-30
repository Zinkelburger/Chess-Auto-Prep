import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_sections.dart'
    show chapterNameTag;
import 'package:chess_auto_prep/chess/pgn/game_text.dart' show tagValue;
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/engines/engine_line.dart';
import 'package:chess_auto_prep/features/players/analysis_rows.dart';
import 'package:chess_auto_prep/features/players/person_row.dart';
import 'package:chess_auto_prep/features/players/player_analysis.dart';
import 'package:chess_auto_prep/features/players/player_hunt.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_selection.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/my_accounts.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/player_files.dart';
import 'package:chess_auto_prep/ui/list_row.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/menus.dart';
import '../support/scripted_store.dart';
import '../support/study_fixture.dart' show studiesRoot;
import '../support/window_fixture.dart';

const _games =
    '[Event "Club"]\n[White "Alex"]\n[Black "Bob"]\n[Date "2026.09.20"]\n[Result "1-0"]\n\n1. e4 e5 2. Nf3 Nc6 1-0\n\n[Event "Club"]\n[White "Bob"]\n[Black "Alex"]\n[Date "2026.09.21"]\n[Result "0-1"]\n\n1. d4 d5 0-1';

/// The directory in memory, whose next player save can be made to fail.
final class _FlakyPlayers implements PlayerStore {
  final _inner = MemoryPlayers();
  Object? throwOnSave;
  @override
  Future<PlayerDirectory> read() => _inner.read();
  @override
  Future<void> savePlayer(Player player, {Player? expected}) async {
    if (throwOnSave case final thrown?) {
      throwOnSave = null;
      throw thrown;
    }
    await _inner.savePlayer(player, expected: expected);
  }

  @override
  Future<void> saveGroup(PlayerGroup group, {PlayerGroup? expected}) =>
      _inner.saveGroup(group, expected: expected);
  @override
  Future<void> removePlayer(Player player) => _inner.removePlayer(player);
  @override
  Future<void> removeGroup(PlayerGroup group) => _inner.removeGroup(group);
}

/// Opens the menu of the one person listed.
Future<void> openPlayerMenu(WidgetTester tester) async {
  await openRowMenu(tester, find.byType(PersonRow));
}

/// Whether that menu offers to delete the person's saved games; the menu is
/// shut again.
Future<bool> offersDeleteGames(WidgetTester tester) async {
  await openPlayerMenu(tester);
  final offered = find.text('Delete saved games').evaluate().isNotEmpty;
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
  return offered;
}

/// Picks [entry] in the top bar's [menu].
Future<void> chooseIn(WidgetTester tester, String menu, String entry) async {
  await tester.tap(find.text(menu));
  await tester.pumpAndSettle();
  await tester.tap(find.text(entry));
  await tester.pumpAndSettle();
}

void main() {
  late WindowFixture w;
  late _FlakyPlayers players;
  late Player player;
  setUp(() async {
    players = _FlakyPlayers();
    w = WindowFixture(players: players);
    const ref = DocumentRef('/collections/player.pgn');
    w.store.documents[ref] = Opened(_games, scriptedRevision(_games));
    player = Player.create('Alex').edited({
      'pgn_files': [ref.path],
    });
    await w.parts.players.directory.save(player);
  });
  tearDown(() => w.dispose());
  testWidgets('Alt+Left in the search field is the field\'s, not Back', (
    tester,
  ) async {
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    await tester.pumpAndSettle();
    expect(w.requests.backTo, isNotNull);
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.players);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Train these lines starts a lesson over the book, the chapter '
      'Repertoires was left on notwithstanding', (tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    w.parts.players.choose(player);
    await tester.pumpAndSettle();
    await tester.tap(find.text('My book'));
    await tester.pumpAndSettle();
    expect(find.text('2 games'), findsOneWidget);
    await tester.tap(find.text('Train these lines'));
    await tester.pumpAndSettle();
    expect(w.requests.training, isTrue);
    expect(w.session.source, kidMain, reason: 'it came back up');
    final trainer = w.lineTrainer;
    expect(trainer.selection.scope, TrainScope.book);
    expect(trainer.selection.picked, isNotEmpty);
    expect(trainer.lesson?.line.key.source, kidMain.path);
    expect(w.requests.status.text, isNull);
    // Its end is an ordinary sitting's, and the way back is Back's.
    expect(w.requests.backTo?.mode, Mode.players);
    trainer.leave();
    await tester.pumpAndSettle();
  });

  testWidgets('after a gap is looked at in the book, Back from '
      'Repertoires goes straight to the person', (tester) async {
    await w.pumpShell(tester);
    w.parts.players.choose(player);
    await tester.pumpAndSettle();
    await w.requests.open(ChapterRef.at('/collections/player.pgn'), game: 0);
    await tester.pumpAndSettle();
    await w.requests.readInRepertoires(kidMain, const ['c5']);
    await tester.pumpAndSettle();
    await w.requests.back();
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.players);
    w.requests.switchTo(Mode.repertoires);
    await tester.pumpAndSettle();
    expect(w.session.source, kidMain);
    await w.requests.back();
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.players);
    expect(w.requests.opened(Mode.players), player.id);
  });

  testWidgets('editing a rating preserves imported file and alias metadata', (
    tester,
  ) async {
    final directory = w.parts.players.directory;
    final imported = readPlayerList(
      '[{"name":"Bob","pgn_files":["/collections/player.pgn",'
      '{"path":"/collections/more.pgn"}],"aliases":["B.",{"name":"Robert"}]}]',
    ).single;
    expect(await directory.import([imported]), isTrue);
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    directory.search('Bob');
    await tester.pumpAndSettle();
    await openPlayerMenu(tester);
    await tester.tap(find.text('Edit player'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Rating'),
      '1950',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    final row = (await players.read()).players.singleWhere(
      (p) => p.id == imported.id,
    );
    expect(row.fields['rating'], 1950);
    for (final key in ['pgn_files', 'aliases']) {
      expect(row.fields[key], imported.fields[key], reason: key);
    }
  });

  testWidgets('a legacy alias and the notes stay as they are through an edit '
      'that does not show them', (tester) async {
    final directory = w.parts.players.directory;
    await directory.save(
      player.edited({'aliases': 'Robin', 'notes': 'Plays the French'}),
      expected: player,
    );
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    await tester.pumpAndSettle();
    await openPlayerMenu(tester);
    await tester.tap(find.text('Edit player'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Rating'),
      '1950',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    final saved = (await players.read()).players.single;
    expect(saved.fields['rating'], 1950);
    expect(saved.fields['aliases'], 'Robin');
    expect(saved.fields['notes'], 'Plays the French');
  });

  testWidgets('a pasted table it cannot read says why in plain words', (
    tester,
  ) async {
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    await tester.pumpAndSettle();
    await chooseIn(tester, 'File', 'Paste players');
    await tester.enterText(find.byType(TextField).last, 'Jane Doe 1800');
    await tester.tap(find.text('Preview players'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Include column headings, such as Name, Rating, Chess.com and Lichess.',
      ),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField).last, '[{"name": ');
    await tester.tap(find.text('Preview players'));
    await tester.pumpAndSettle();
    expect(find.textContaining('FormatException'), findsNothing);
    expect(find.text('That JSON cannot be read.'), findsOneWidget);
  });

  testWidgets('directory to analysis, colour, game and retained mode context', (
    tester,
  ) async {
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alex'));
    await tester.pumpAndSettle();
    // Real isolate work is run outside the fake widget clock.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.players);
    expect(w.requests.opened(Mode.players), player.id);
    expect(find.text('Openings'), findsOneWidget);
    expect(find.text('2 games'), findsOneWidget);
    await tester.tap(find.text('Black'));
    await tester.pumpAndSettle();
    w.parts.players.analysis.configure(list: PlayerList.games);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PlayerGameRow, 'Bob'));
    await tester.pumpAndSettle();
    expect(w.session.game, 1);
    expect(w.session.orientation, Side.black);
    await tester.tap(find.byTooltip('Back to all players'));
    await tester.pumpAndSettle();
    expect(w.requests.onPage, isTrue);
    await tester.tap(find.widgetWithText(PersonRow, 'Alex'));
    await tester.pumpAndSettle();
    expect(w.parts.players.analysis.player!.id, player.id);
    expect(w.parts.players.analysis.side, Side.black);
    expect(tester.takeException(), isNull);
  });
  testWidgets('the player analysed follows their record as it is edited, so '
      'a reload or download uses the new accounts', (tester) async {
    await w.pumpShell(tester);
    await tester.runAsync(() => w.parts.players.analysis.select(player));
    final now = w.parts.players.directory.players.single;
    await tester.runAsync(
      () => w.parts.players.directory.save(
        now.edited({'name': 'Alexandra'}),
        expected: now,
      ),
    );
    await tester.pumpAndSettle();
    expect(w.parts.players.analysis.player!.name, 'Alexandra');
    expect(tester.takeException(), isNull);
  });

  testWidgets('taking the name their file uses brings their games in at '
      'once, and a note reads nothing again', (tester) async {
    await w.pumpShell(tester);
    final directory = w.parts.players.directory;
    final analysis = w.parts.players.analysis;
    final bob = Player.create('Jane Doe').edited({
      'pgn_files': ['/collections/player.pgn'],
    });
    await tester.runAsync(() => directory.save(bob));
    await tester.runAsync(() => analysis.select(bob));
    w.requests.openFromPage(Mode.players, bob.id);
    await tester.pumpAndSettle();
    expect(analysis.corpus!.games, isEmpty);
    expect(find.text('Who is Jane Doe in these games?'), findsOneWidget);
    Player now() => directory.players.singleWhere((p) => p.id == bob.id);
    final before = analysis.corpus;
    await tester.runAsync(
      () => directory.save(now().edited({'notes': 'x'}), expected: now()),
    );
    await tester.pumpAndSettle();
    expect(analysis.corpus, same(before));
    await tester.runAsync(
      () => directory.save(
        now().edited({
          'aliases': ['Alex'],
        }),
        expected: now(),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(analysis.corpus!.games, isNotEmpty);
    expect(find.textContaining('Who is'), findsNothing);
  });

  testWidgets('filters open in the column, named, and scroll with the list '
      'instead of overflowing it', (tester) async {
    await w.pumpShell(tester);
    await tester.runAsync(() => w.parts.players.analysis.select(player));
    w.requests.openFromPage(Mode.players, player.id);
    await tester.pumpAndSettle();
    expect(find.text('2 games'), findsOneWidget);
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    expect(find.text('Minimum games'), findsOneWidget);
    expect(find.text('From move'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Increase Minimum games'));
    await tester.pumpAndSettle();
    expect(w.parts.players.analysis.minGames, 2);
    expect(find.byTooltip('Filters (1)'), findsOneWidget);
    // The two that say which positions are listed go with the games list.
    w.parts.players.analysis.configure(list: PlayerList.games);
    await tester.pumpAndSettle();
    expect(find.text('Minimum games'), findsNothing);
    expect(find.text('Time controls'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('the positions table is sorted by its column names', (
    tester,
  ) async {
    await w.pumpShell(tester);
    await tester.runAsync(() => w.parts.players.analysis.select(player));
    w.requests.openFromPage(Mode.players, player.id);
    await tester.pumpAndSettle();
    final analysis = w.parts.players.analysis;
    expect(analysis.order, PositionOrder.frequent);
    await tester.tap(find.byTooltip('Worst score first'));
    await tester.pumpAndSettle();
    expect(analysis.order, PositionOrder.lowScore);
    await tester.tap(find.byTooltip('Best score first'));
    await tester.pumpAndSettle();
    expect(analysis.order, PositionOrder.highScore);
    await tester.tap(find.byTooltip('Most played first'));
    await tester.pumpAndSettle();
    expect(analysis.order, PositionOrder.frequent);
    // Wins, draws and losses as a crosstable writes them.
    expect(find.byTooltip('1.e4\n+1 =0 −0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('a board the games never reached offers their first move', (
    tester,
  ) async {
    await w.pumpShell(tester);
    await tester.runAsync(() => w.parts.players.analysis.select(player));
    w.requests.openFromPage(Mode.players, player.id);
    await tester.pumpAndSettle();
    w.session.playMove('a2a3');
    await tester.pumpAndSettle();
    expect(
      find.text('None of these games reached the position on the board.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Go to the first move'));
    await tester.pumpAndSettle();
    expect(w.session.source?.path, '/collections/player.pgn');
    expect(find.text('Go to the first move'), findsNothing);
    expect(find.text('W / D / B'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('a group is headed by what is known of the event, and what is '
      'seldom done to it is in a menu of the top bar', (tester) async {
    final group = PlayerGroup.create(
      'Club Open',
    ).edited({'date': '2026-10-10', 'rounds': 5}).member(player.id);
    await w.parts.players.directory.saveGroup(group);
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    w.parts.players.directory.showGroup(group.id);
    await tester.pumpAndSettle();
    expect(find.text('2026-10-10 · 5 rounds · 1 player'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.text('Add player'), findsOneWidget);
    expect(find.text('Copy prep sheet'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'Group'));
    await tester.pumpAndSettle();
    expect(find.text('Edit group'), findsOneWidget);
    expect(find.text('Copy prep sheet'), findsOneWidget);
    expect(find.text('Export prep sheet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('a hand-edited group with a date and rounds of the wrong type '
      'opens in Edit group, and a rename keeps them as they were', (
    tester,
  ) async {
    final group = PlayerGroup.create(
      'Club Open',
    ).edited({'date': 20261010, 'rounds': '5'}).member(player.id);
    await w.parts.players.directory.saveGroup(group);
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    w.parts.players.directory.showGroup(group.id);
    await tester.pumpAndSettle();
    expect(find.text('1 player'), findsOneWidget);
    await chooseIn(tester, 'Group', 'Edit group');
    expect(tester.takeException(), isNull);
    expect(find.text('Edit group'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Club Open'),
      'Club Open 2026',
    );
    await tester.tap(find.text('Save group'));
    await tester.pumpAndSettle();
    final saved = w.parts.players.directory.group!;
    expect(saved.name, 'Club Open 2026');
    expect(saved.fields['date'], 20261010);
    expect(saved.fields['rounds'], '5');

    // A field the player does change is written.
    await chooseIn(tester, 'Group', 'Edit group');
    await tester.enterText(
      find.widgetWithText(TextField, 'Event date (YYYY-MM-DD, optional)'),
      '2026-10-10',
    );
    await tester.tap(find.text('Save group'));
    await tester.pumpAndSettle();
    final dated = w.parts.players.directory.group!;
    expect(dated.fields['date'], '2026-10-10');
    expect(dated.fields['rounds'], '5');
  });
  testWidgets('a person whose studies were hand edited still shows, with the '
      'links that can be read, and unlinking one keeps the rest', (
    tester,
  ) async {
    final odd = player.edited({
      'studies': [
        {'path': '$studiesRoot/najdorf.pgn', 'chapter': 7},
        'not a link',
        {'path': '$studiesRoot/dragon.pgn', 'chapter': 'Main line'},
      ],
    });
    await w.parts.players.directory.save(odd, expected: player);
    final other = Player.create('Bea').edited({'studies': 'najdorf.pgn'});
    await w.parts.players.directory.save(other);
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Bea'), findsOneWidget);
    await tester.tap(find.text('Alex'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    // Wide enough that no tab is behind the strip's end.
    await tester.binding.setSurfaceSize(const Size(2200, 800));
    await tester.pumpAndSettle();
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    expect(find.text('najdorf'), findsOneWidget);
    final dragon = find.widgetWithText(ListRow, 'dragon · Main line');
    final unlink = find.descendant(
      of: dragon,
      matching: find.byTooltip('Unlink study'),
    );
    await tester.ensureVisible(unlink);
    await tester.tap(unlink);
    await tester.pumpAndSettle();
    final saved = w.parts.players.directory.players.firstWhere(
      (p) => p.id == player.id,
    );
    expect(saved.fields['studies'], [
      {'path': '$studiesRoot/najdorf.pgn', 'chapter': 7},
      'not a link',
    ]);
  });
  testWidgets('group prepared state survives leaving and reopening it', (
    tester,
  ) async {
    final group = PlayerGroup.create('Club Open').member(player.id);
    await w.parts.players.directory.saveGroup(group);
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    w.parts.players.directory.showGroup(group.id);
    await tester.pumpAndSettle();
    expect(find.text('Prepared'), findsOneWidget, reason: 'the column');
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(w.parts.players.directory.group!.prepared(player.id), true);
    await w.parts.players.directory.load();
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
  });
  testWidgets(
    'prep study has both colours, and a line added to it from the board '
    'stays in Players with the study one click away',
    (tester) async {
      await w.pumpShell(tester);
      await w.parts.players.analysis.select(player);
      await w.parts.players.prep.openStudy(player);
      expect(w.requests.mode, Mode.study);
      expect(w.session.chapter!.lines, hasLength(2));
      final saved = w.parts.players.directory.players.single;
      expect(saved.text('prep_file'), isNotEmpty);
      w.requests.openFromPage(Mode.players, player.id);
      await w.requests.analysis.analysisBoard();
      w.session.playMove('e2e4');
      w.session.playMove('c7c5');
      await w.parts.players.prep.saveLine();
      expect(w.requests.mode, Mode.players);
      expect(w.requests.status.text, 'Added to the prep study.');
      w.requests.status.action!.onPressed();
      await tester.pumpAndSettle();
      expect(w.requests.mode, Mode.study);
      expect(w.session.chapter!.lines, hasLength(3));
      // Named like the study's own chapters, `As White` / `As Black`, after
      // the move found, and on the board at it from our side.
      expect(
        tagValue(w.session.chapter!.lines.last.tags, chapterNameTag),
        'As Black, 1...c5',
      );
      expect(w.session.cursor.currentMove?.san, 'c5');
      expect(w.session.orientation, Side.black);
      expect(w.session.tree!.children.first.san, 'e4');
      expect(w.session.tree!.children.first.children.first.san, 'c5');
      final group = PlayerGroup.create('Club Open').member(player.id);
      await w.parts.players.directory.saveGroup(group);
      await w.parts.players.prep.openGroupStudy(group);
      expect(w.session.chapter!.lines, hasLength(1));
      expect(w.session.tree!.children.first.children.first.san, 'c5');
      final linked = w.parts.players.directory.groups.single;
      expect(linked.fields['study'], isNotNull);
      await w.parts.players.prep.openGroupStudy(linked);
      expect(w.session.chapter!.lines, hasLength(1));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  group('prep study links', () {
    const prepName = 'Prep – Alex.pgn';
    Player current() =>
        w.parts.players.directory.players.firstWhere((p) => p.id == player.id);
    Future<void> link(String path) async {
      final now = current();
      await w.parts.players.directory.save(
        now.edited({'prep_file': path}),
        expected: now,
      );
    }

    testWidgets('a prep study that is gone is made again and relinked', (
      tester,
    ) async {
      await w.pumpShell(tester);
      await link('$studiesRoot/gone.pgn');
      await w.parts.players.prep.openStudy(player);
      expect(w.requests.mode, Mode.study);
      expect(p.basename(current().text('prep_file')), prepName);
      expect(w.session.chapter!.lines, hasLength(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('an unreadable prep study is not replaced', (tester) async {
      await w.pumpShell(tester);
      const bad = DocumentRef('$studiesRoot/bad.pgn');
      w.store.documents[bad] = const Unreadable('bytes');
      await link(bad.path);
      await w.parts.players.prep.openStudy(player);
      expect(current().text('prep_file'), bad.path);
      expect(w.requests.mode, isNot(Mode.study));
      expect(w.requests.status.text, contains('could not be read'));
      expect(
        w.store.documents.keys.map((r) => p.basename(r.path)),
        isNot(contains(prepName)),
      );
    });

    testWidgets('a study made while its link could not be saved is '
        'adopted the next time', (tester) async {
      await w.pumpShell(tester);
      players.throwOnSave = const PlayerConflict(
        'This player changed in another window. Reload before editing.',
      );
      await w.parts.players.prep.openStudy(player);
      expect(current().text('prep_file'), isEmpty);
      expect(w.parts.players.directory.needsRetry, isFalse);
      await w.parts.players.prep.openStudy(player);
      expect(w.requests.mode, Mode.study);
      expect(p.basename(current().text('prep_file')), prepName);

      // Unlinking leaves the file; after a failed save is put aside, the
      // same study is linked again.
      expect(await w.parts.players.directory.unlinkPrep(current()), isTrue);
      expect(current().text('prep_file'), isEmpty);
      players.throwOnSave = const FileSystemException('disk busy');
      await w.parts.players.prep.openStudy(player);
      expect(w.parts.players.directory.needsRetry, isTrue);
      await w.parts.players.directory.discardFailed();
      await w.parts.players.prep.openStudy(player);
      expect(p.basename(current().text('prep_file')), prepName);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a group study skips a member whose prep study is gone', (
      tester,
    ) async {
      await w.pumpShell(tester);
      const bobPrep = DocumentRef('$studiesRoot/bob.pgn');
      const text =
          '[Event "Prep – Bob"]\n[ChapterName "As Black"]\n\n1. e4 c5 *';
      w.store.documents[bobPrep] = Opened(text, scriptedRevision(text));
      final bob = Player.create('Bob').edited({'prep_file': bobPrep.path});
      await w.parts.players.directory.save(bob);
      await link('$studiesRoot/gone.pgn');
      final group = PlayerGroup.create(
        'Club Open',
      ).member(player.id).member(bob.id);
      await w.parts.players.directory.saveGroup(group);
      await w.parts.players.prep.openGroupStudy(group);
      expect(w.requests.mode, Mode.study);
      expect(w.session.chapter!.lines, hasLength(1));
      expect(w.session.tree!.children.first.children.first.san, 'c5');
      expect(w.requests.status.text, contains('Alex'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a group study that is gone is made again, and an unlinked '
        'one is adopted again', (tester) async {
      await w.pumpShell(tester);
      final directory = w.parts.players.directory;
      await directory.saveGroup(
        PlayerGroup.create(
          'Club Open',
        ).member(player.id).edited({'study': '$studiesRoot/gone.pgn'}),
      );
      await w.parts.players.prep.openGroupStudy(directory.groups.single);
      expect(w.requests.mode, Mode.study);
      final made = directory.groups.single.fields['study'] as String;
      expect(p.basename(made), 'Prep – Club Open.pgn');
      expect(await directory.unlinkGroupStudy(directory.groups.single), isTrue);
      expect(directory.groups.single.fields['study'], isNull);
      await w.parts.players.prep.openGroupStudy(directory.groups.single);
      expect(directory.groups.single.fields['study'], made);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a second group of the same name does not take the first '
        'one\'s study, and says so in plain words', (tester) async {
      await w.pumpShell(tester);
      final directory = w.parts.players.directory;
      await directory.saveGroup(
        PlayerGroup.create('Club Open').member(player.id),
      );
      await w.parts.players.prep.openGroupStudy(directory.groups.single);
      final again = PlayerGroup.create('Club Open').member(player.id);
      await directory.saveGroup(again);
      await w.parts.players.prep.openGroupStudy(again);
      expect(
        w.requests.status.text,
        startsWith('A study with this name already exists.'),
      );
    });
  });

  testWidgets('Save line keeps the board it made when another document '
      'opens while the prep study is made', (tester) async {
    await w.pumpShell(tester);
    await w.parts.players.analysis.select(player);
    w.requests.openFromPage(Mode.players, player.id);
    await w.requests.analysis.analysisBoard();
    w.session.playMove('e2e4');
    w.session.playMove('c7c5');
    final gate = Completer<void>();
    w.store.createGate = gate;
    final saving = w.parts.players.prep.saveLine();
    for (var i = 0; i < 50 && w.store.createGate != null; i++) {
      await tester.pump();
    }
    expect(w.store.createGate, isNull);
    await w.requests.open(ChapterRef.at('/collections/player.pgn'), game: 0);
    expect(w.session.tree!.children.first.children.first.san, 'e5');
    gate.complete();
    await saving;
    expect(w.session.source?.path, '/collections/player.pgn');
    w.requests.status.action!.onPressed();
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.study);
    expect(w.session.chapter!.lines, hasLength(3));
    expect(w.session.tree!.children.first.san, 'e4');
    expect(w.session.tree!.children.first.children.first.san, 'c5');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('rows count saved games; downloads can be deleted on their own '
      'or with the person', (tester) async {
    const download = DocumentRef('/games_library/lichess_alex.pgn');
    w.store.documents[download] = Opened(_games, scriptedRevision(_games));
    final current = w.parts.players.directory.players.single;
    await w.parts.players.directory.save(
      current.edited({'lichess': 'alex'}),
      expected: current,
    );
    // Freshness notes are real files, read outside the fake clock.
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
      }
    }

    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    await settle();
    expect(find.widgetWithText(PersonRow, '4'), findsOneWidget);

    await openPlayerMenu(tester);
    await tester.tap(find.text('Delete saved games'));
    await tester.pumpAndSettle();
    expect(find.text('Delete the saved games of “Alex”?'), findsOneWidget);
    await tester.tap(find.text('Delete games'));
    await settle();
    expect(w.store.deleted.keys, [download]);
    expect(find.widgetWithText(PersonRow, '2'), findsOneWidget);
    expect(await offersDeleteGames(tester), isFalse);

    w.store.documents[download] = Opened(_games, scriptedRevision(_games));
    unawaited(w.parts.players.saved.refresh());
    await settle();
    await openPlayerMenu(tester);
    await tester.tap(find.text('Remove player'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove and delete games'));
    await settle();
    expect(w.store.documents.containsKey(download), isFalse);
    expect(w.parts.players.directory.players, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deleting a person\'s games keeps the download of the user\'s '
      'own account, and the confirm says so', (tester) async {
    const mine = DocumentRef('/games_library/lichess_alex.pgn');
    const theirs = DocumentRef('/games_library/chesscom_alexc.pgn');
    for (final ref in [mine, theirs]) {
      w.store.documents[ref] = Opened(_games, scriptedRevision(_games));
    }
    w.accounts.accounts[GameSite.lichess] = const Account('Alex');
    final current = w.parts.players.directory.players.single;
    await w.parts.players.directory.save(
      current.edited({'lichess': 'alex', 'chesscom': 'alexc'}),
      expected: current,
    );
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
      }
    }

    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    await settle();
    await openPlayerMenu(tester);
    await tester.tap(find.text('Delete saved games'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Moves 2 downloaded games to the recovery folder and deletes their '
        'analysis. Linked PGN files stay. Keeps Lichess alex (your account).',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Delete games'));
    await settle();
    expect(w.store.deleted.keys, [theirs]);
    expect(w.store.documents, contains(mine));
    expect(await offersDeleteGames(tester), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved games are not deleted under an engine run on them, and '
      'nothing downloads for a player whose games are being deleted', (
    tester,
  ) async {
    const download = DocumentRef('/games_library/lichess_alex.pgn');
    w.store.documents[download] = Opened(_games, scriptedRevision(_games));
    final players = w.parts.players;
    final current = players.directory.players.single;
    await players.directory.save(
      current.edited({'lichess': 'alex'}),
      expected: current,
    );
    // Freshness notes are real files, read outside the fake clock.
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
      }
    }

    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    await settle();
    final alex = players.directory.players.single;
    final confirmed = players.saved.of(alex)!;
    players.analysis.player = alex;

    players.hunt.running = true;
    expect(await players.deleteGames(alex, confirmed), isFalse);
    expect(w.store.deleted, isEmpty);
    expect(w.requests.status.text, contains('Stop the engine run'));
    players.hunt.running = false;

    players.analysis.deleting.add(alex.id);
    await players.analysis.select(alex, download: true);
    expect(players.analysis.busy, isFalse, reason: 'no download began');
    await players.hunt.start();
    expect(players.hunt.running, isFalse);
    players.analysis.deleting.clear();

    final deleted = players.deleteGames(alex, confirmed);
    await settle();
    expect(await deleted, isTrue);
    expect(w.store.deleted.keys, [download]);
    expect(players.analysis.deleting, isEmpty);
    await settle();
  });

  group('removing a person with downloads', () {
    const download = DocumentRef('/games_library/lichess_alex.pgn');
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
      }
    }

    Future<void> showPlayers(WidgetTester tester) async {
      w.store.documents[download] = Opened(_games, scriptedRevision(_games));
      final current = w.parts.players.directory.players.single;
      await w.parts.players.directory.save(
        current.edited({'lichess': 'alex'}),
        expected: current,
      );
      await w.pumpShell(tester);
      w.requests.switchTo(Mode.players);
      await settle(tester);
    }

    testWidgets('with the user\'s accounts unreadable, deleting games is not '
        'offered and the person goes alone', (tester) async {
      w.accounts.unavailable = true;
      await showPlayers(tester);
      expect(await offersDeleteGames(tester), isFalse);

      await openPlayerMenu(tester);
      await tester.tap(find.text('Remove player'));
      await settle(tester);
      expect(find.text('Remove and delete games'), findsNothing);
      expect(
        find.text(
          'Saved games and studies stay on disk. Downloads can’t be deleted '
          'while your accounts can’t be read.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Remove'));
      await settle(tester);
      expect(w.parts.players.directory.players, isEmpty);
      expect(w.store.documents, contains(download));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the user\'s accounts changed since the count: the question '
        'is asked about them as they are now', (tester) async {
      await showPlayers(tester);
      expect(await offersDeleteGames(tester), isTrue);
      await w.accounts.setUsername(GameSite.lichess, 'alex');

      await openPlayerMenu(tester);
      await tester.tap(find.text('Remove player'));
      await settle(tester);
      expect(find.text('Remove and delete games'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(await offersDeleteGames(tester), isFalse);
    });

    testWidgets('a person whose downloads could not be deleted stays', (
      tester,
    ) async {
      await showPlayers(tester);
      w.store.deletes.add(const IoFailure('disk gone'));
      await openPlayerMenu(tester);
      await tester.tap(find.text('Remove player'));
      await settle(tester);
      await tester.tap(find.text('Remove and delete games'));
      await settle(tester);
      expect(w.parts.players.directory.players, hasLength(1));
      expect(w.store.documents, contains(download));
      expect(w.requests.status.text, contains('Could not delete Alex’s games'));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('a dismissed finding stays aside on the person and can be '
      'restored', (tester) async {
    await w.pumpShell(tester);
    // Tall enough that the finding is on screen under the engine controls.
    await tester.binding.setSurfaceSize(const Size(1400, 1400));
    await tester.runAsync(() => w.parts.players.analysis.select(player));
    w.requests.openFromPage(Mode.players, player.id);
    final analysis = w.parts.players.analysis;
    final hunt = w.parts.players.hunt;
    analysis.configure(list: PlayerList.weaknesses, minPly: 0);
    hunt.findings = [
      PlayerWeakness(analysis.positions.first, const Centipawns(-90), const [
        'g1f3',
      ], false),
    ];
    analysis.changed();
    await tester.pumpAndSettle();
    expect(find.byTooltip(RegExp('Unfavourable position')), findsOneWidget);
    expect(find.text('-0.90'), findsOneWidget);

    await tester.tap(find.byTooltip('Dismiss finding'));
    await tester.pumpAndSettle();
    expect(find.byTooltip(RegExp('Unfavourable position')), findsNothing);
    expect(
      w.parts.players.directory.players.single.strings('dismissed_findings'),
      [hunt.findings.single.key],
    );

    await tester.tap(find.text('Dismissed (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Restore finding'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back to findings'));
    await tester.pumpAndSettle();
    expect(find.byTooltip(RegExp('Unfavourable position')), findsOneWidget);
    expect(
      w.parts.players.directory.players.single.strings('dismissed_findings'),
      isEmpty,
    );
  });

  testWidgets('Train opens a group’s study in the training pane without '
      'asking for a side', (tester) async {
    await w.pumpShell(tester);
    await w.parts.players.prep.openStudy(player);
    final prep = w.session.source!;
    const text =
        '[Event "Prep: White"]\n[StudyName "Prep"]\n'
        '[ChapterName "White"]\n[Orientation "white"]\n\n1. e4 e5 *\n\n'
        '[Event "Prep: Black"]\n[StudyName "Prep"]\n'
        '[ChapterName "Black"]\n[Orientation "black"]\n\n1. d4 d5 *\n';
    w.store.documents[prep] = Opened(text, scriptedRevision(text));
    final group = PlayerGroup.create('Club Open').member(player.id);
    await w.parts.players.directory.saveGroup(group);
    w.parts.training.lines.selection.showBook();
    w.requests.switchTo(Mode.players);
    w.parts.players.directory.showGroup(group.id);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Train'));
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.study);
    expect(w.session.source?.path, contains('Prep – Club Open'));
    expect(w.session.chapter!.game, 0);
    final trained = w.parts.training.lines.state as TrainerReady;
    expect(trained.lines.map((line) => line.moves.first.san), ['e4', 'd4']);
    expect(trained.lines.map((line) => line.side), [Side.white, Side.black]);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
