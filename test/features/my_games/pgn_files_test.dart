// The user's own PGN files beside their accounts: whose games they are, what
// is new in them, and taking one away again.
import 'dart:async';

import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/features/my_games/add_pgn.dart';
import 'package:chess_auto_prep/features/my_games/my_games.dart';
import 'package:chess_auto_prep/features/my_games/my_games_block.dart';
import 'package:chess_auto_prep/storage/my_games_files.dart';
import 'package:chess_auto_prep/storage/my_games_notes.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/pgn_file_import.dart';
import 'package:chess_auto_prep/ui/status_bar.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/my_games_fixture.dart';
import '../../support/viewer_fixture.dart';

String _game(String white, String black, int round, {String fide = ''}) =>
    '[Event "Harbour Open"]\n[Site "Here"]\n[Date "2026.12.1$round"]\n'
    '[Round "$round"]\n[White "$white"]\n[Black "$black"]\n[Result "1-0"]\n'
    '$fide\n1. e4 e5 2. Nf3 1-0';

/// Notes on a disk that may be [full]: a change is worked out and not kept.
final class _FullNotes implements MyGamesNotesStore {
  final _kept = MemoryMyGamesNotes();
  bool full = false;

  @override
  Future<MyGamesNotes> read() => _kept.read();

  @override
  Future<MyGamesNotes?> update(MyGamesNotes Function(MyGamesNotes) change) {
    if (!full) return _kept.update(change);
    change(_kept.notes);
    return Future.value();
  }
}

void main() {
  const me = 'Vexler, Ada';
  const file = '/otb/weekend.pgn';
  late ReviewRig r;
  late ScriptedImport disk;

  setUp(() {
    disk = ScriptedImport();
    r = ReviewRig(accounts: {}, files: disk, picker: ScriptedPicker(file));
  });
  tearDown(() => r.dispose());

  void hold(String path, List<String> games) =>
      disk.picked[path] = PickedText('${games.join('\n\n')}\n');

  Future<List<String>> saved() async => [
    for (final game in await r.cache.all(GameSite.pgn, me) ?? const <String>[])
      RegExp(r'\[Round "(\d)"\]').firstMatch(game)![1]!,
  ];

  test('the games of the name given come in, however it is written, and '
      'nobody else\'s of that surname', () async {
    hold(file, [
      _game(me, 'Dimov, Hana', 1),
      _game('Dimov, Hana', 'Vexler,A', 2),
      _game('Vexler, Bruno', 'Dimov, Hana', 3),
      _game('Dimov, Hana', 'Rook, Ivo', 4),
    ]);
    expect(await r.games.addFile(file, names: me), isTrue);
    expect(await saved(), ['1', '2']);
    expect((r.games.status as MyGamesDone).reviewed, 2);
    expect(r.games.accounts[GameSite.pgn]?.username, me);
  });

  test('where the file gives them a FIDE ID, a namesake with another is '
      'left out', () async {
    hold(file, [
      _game(me, 'Dimov, Hana', 1, fide: '[WhiteFideId "111"]\n'),
      _game('Vexler,A', 'Dimov, Hana', 2, fide: '[WhiteFideId "222"]\n'),
    ]);
    await r.games.addFile(file, names: me);
    expect(await saved(), ['1']);
  });

  test('getting games reads the file again: only what was added is new, '
      'and it is reviewed', () async {
    final first = [for (var i = 1; i < 4; i++) _game(me, 'Dimov, Hana', i)];
    hold(file, first);
    await r.games.addFile(file, names: me);
    hold(file, [...first, for (var i = 4; i < 6; i++) _game(me, 'Rook', i)]);
    await r.games.start();
    expect(await saved(), ['1', '2', '3', '4', '5']);
    expect((r.games.status as MyGamesDone).reviewed, 2);
    final ids = [
      for (final game in (await r.cache.all(GameSite.pgn, me))!) gameIdIn(game),
    ];
    expect((await r.cache.notes.read()).fresh, {ids[3], ids[4]});
  });

  test('a file that is gone leaves its games, and one taken off the list '
      'takes the ones that came from no other', () async {
    const club = '/otb/club.pgn';
    final both = _game(me, 'Dimov, Hana', 1);
    hold(file, [both, _game(me, 'Dimov, Hana', 2)]);
    hold(club, [both, _game(me, 'Dimov, Hana', 3)]);
    await r.games.addFile(file, names: me);
    await r.games.addFile(club, names: me);
    disk.picked[club] = const PickedUnread('not text');
    await r.games.start();
    expect((r.games.status as MyGamesDone).missed.unread, isNotEmpty);
    disk.picked.remove(club);
    await r.games.start();
    expect((r.games.status as MyGamesDone).missed.unread, isEmpty);
    expect(await saved(), ['1', '2', '3']);
    await r.games.removeFiles({file});
    expect(await saved(), ['1', '3']);
    await r.games.removeFiles({club});
    expect(
      await r.cache.snapshotAll(GameSite.pgn, me),
      isA<CachedGamesSnapshot>().having((s) => s.games, 'games', isEmpty),
    );
  });

  test('nothing else starts while a file is added or taken off the '
      'list', () async {
    await r.accounts.setUsername(GameSite.lichess, 'Me');
    await r.games.accounts.load();
    hold(file, [_game(me, 'Dimov, Hana', 1)]);
    final adding = r.games.addFile(file, names: me);
    await r.games.start();
    expect(await r.games.addFile('/otb/club.pgn', names: 'Rook'), isFalse);
    expect(await adding, isTrue);
    expect(await saved(), ['1']);
    expect(r.lichess.asked, isEmpty, reason: 'only the file was asked for');

    final removing = r.games.removeFiles({file});
    await r.games.start();
    await removing;
    expect(await saved(), isEmpty);
    expect(r.lichess.asked, isEmpty);
    await r.games.start();
    expect(r.lichess.asked, ['Me']);
  });

  test('a file whose removal could not be kept keeps its games', () async {
    final notes = _FullNotes();
    final full = ReviewRig(
      accounts: {},
      files: disk,
      picker: ScriptedPicker(file),
      notes: notes,
    );
    addTearDown(full.dispose);
    hold(file, [_game(me, 'Dimov, Hana', 1)]);
    await full.games.addFile(file, names: me);
    notes.full = true;
    expect(await full.games.removeFiles({file}), isFalse);
    expect((await notes.read()).files.keys, [file]);
    expect(await full.cache.all(GameSite.pgn, me), hasLength(1));
    // Asked again once there is room, both go.
    notes.full = false;
    expect(await full.games.removeFiles({file}), isTrue);
    expect((await notes.read()).files, isEmpty);
    expect(
      await full.cache.snapshotAll(GameSite.pgn, me),
      isA<CachedGamesSnapshot>().having((s) => s.games, 'games', isEmpty),
    );
  });

  test('a file whose games could not be taken out stays on the list, and '
      'goes with them when asked again', () async {
    hold(file, [_game(me, 'Dimov, Hana', 1), _game(me, 'Dimov, Hana', 2)]);
    await r.games.addFile(file, names: me);
    final ids = (await r.cache.notes.read()).files[file];
    r.store.deletes.add(const IoFailure('The disk is full.'));
    expect(await r.games.removeFiles({file}), isFalse);
    expect((await r.cache.notes.read()).files, {file: ids});
    expect(await saved(), ['1', '2']);
    expect(await r.games.removeFiles({file}), isTrue);
    expect((await r.cache.notes.read()).files, isEmpty);
    expect(
      await r.cache.snapshotAll(GameSite.pgn, me),
      isA<CachedGamesSnapshot>().having((s) => s.games, 'games', isEmpty),
    );
  });

  testWidgets('taking a file away in My accounts that cannot be saved is said '
      'by its name', (tester) async {
    final notes = _FullNotes();
    final full = ReviewRig(
      accounts: {},
      files: disk,
      picker: ScriptedPicker(file),
      notes: notes,
    );
    addTearDown(full.dispose);
    hold(file, [_game(me, 'Dimov, Hana', 1)]);
    await tester.runAsync(() => full.games.addFile(file, names: me));
    final said = <String>[];
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: StatusScope(
            say: (sentence, {action, problem = true}) => said.add(sentence),
            child: Builder(
              builder: (inner) {
                context = inner;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    Future<void> takeAway() async {
      unawaited(editAccounts(context, full.games));
      await tester.pumpAndSettle();
      final chip = tester.widget<InputChip>(find.byType(InputChip));
      chip.onDeleted!();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
    }

    notes.full = true;
    await takeAway();
    expect(said, ['Could not remove weekend.pgn. Try again.']);
    notes.full = false;
    await takeAway();
    expect(said, hasLength(1));
    expect((await notes.read()).files, isEmpty);
  });

  test('a known username in the file needs no asking', () async {
    await r.accounts.setUsername(GameSite.lichess, 'Me');
    await r.games.accounts.load();
    expect(r.games.accounts.namesIn(['Rival', 'me']), 'Me');
    expect(r.games.accounts.namesIn(['Rival', 'Melinda']), isNull);
    await r.games.saveUsernames(lichess: 'Me', names: me);
    expect(r.games.accounts.namesIn(['Vexler,A', 'Rook, Ivo']), me);
    expect(r.games.accounts.namesWith('Ada Vexler'), '$me; Ada Vexler');
  });

  testWidgets('which player one is, is asked once: the one in the most games '
      'is filled in', (tester) async {
    hold(file, [
      _game('Dimov, Hana', me, 1),
      _game(me, 'Rook, Ivo', 2),
      _game('Rook, Ivo', 'Dimov, Hana', 3),
      _game('Smith', me, 4),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: SizedBox(width: 260, child: MyGamesBlock(games: r.games)),
        ),
      ),
    );
    await tester.tap(find.text('Add PGN'));
    await tester.pumpAndSettle();
    expect(find.text('Which player are you?'), findsOneWidget);
    expect(find.text('weekend.pgn'), findsOneWidget);
    expect(find.text(me), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'rook, ivo');
    await tester.pumpAndSettle();
    expect(find.text('Add 2 games'), findsOneWidget);
    await tester.enterText(find.byType(TextField), me);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Add 3 games'));
      for (var i = 0; i < 400 && r.games.status is! MyGamesDone; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();
    expect(r.games.accounts[GameSite.pgn]?.username, me);
  });

  testWidgets('where two could be the user, the name is theirs to give', (
    tester,
  ) async {
    hold(file, [_game('Dimov, Hana', me, 1)]);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: SizedBox(width: 260, child: MyGamesBlock(games: r.games)),
        ),
      ),
    );
    await tester.tap(find.text('Add PGN'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '',
    );
    await tester.tap(find.text('Add games'));
    await tester.pumpAndSettle();
    expect(find.text('Which player are you?'), findsOneWidget);
    await tester.enterText(find.byType(TextField), me);
    await tester.pumpAndSettle();
    expect(find.text('Add 1 game'), findsOneWidget);
  });

  testWidgets('a file without games, or one that cannot be read, is said and '
      'not added', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (inner) {
          context = inner;
          return const SizedBox();
        },
      ),
    );
    await addPgnGames(context, r.games);
    hold(file, const []);
    if (!context.mounted) return;
    await addPgnGames(context, r.games);
    expect((await r.cache.notes.read()).files, isEmpty);
    expect(r.games.accounts, isEmpty);
  });
}
