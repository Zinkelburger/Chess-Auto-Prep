// A player's games out of the master games database: which people are
// offered, the one file they are kept in and brought up to date, and the
// dialog that asks.
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/players/master_names.dart';
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/features/players/master_player_games.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';
import 'package:chess_auto_prep/storage/master_players.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/player_files.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/scripted_corpus.dart';
import '../../support/window_fixture.dart';

const _magnus = MasterPerson(
  names: ['Carlsen,M', 'Carlsen, Magnus'],
  fide: 1503014,
  match: NameMatch.exact,
  games: 2,
  firstYear: 2019,
  lastYear: 2024,
  bestRating: 2882,
);
const _other = MasterPerson(
  names: ['Carlsen,M'],
  fide: 42,
  match: NameMatch.possible,
  games: 1,
);

String _game(String white, String black, int fide, String moves) =>
    '[Event "Open"]\n[White "$white"]\n[Black "$black"]\n[Result "1-0"]\n'
    '[WhiteFideId "$fide"]\n\n$moves 1-0\n';

/// The two people and their games.
class _Corpus extends ScriptedCorpus {
  int games = 10;
  List<MasterPerson> found = const [_magnus, _other];
  List<(List<String>, int?)> asked = [];
  Map<int?, List<String>> texts = {
    1503014: [
      _game('Carlsen,M', 'Ding Liren', 1503014, '1. e4 e5'),
      _game('Carlsen, Magnus', 'So,W', 1503014, '1. d4 d5'),
    ],
    42: [_game('Carlsen,M', 'Bob', 42, '1. c4 c5')],
  };

  @override
  Future<CorpusResult<CorpusSize>> size(String path) async => CorpusRead((
    games: games,
    unindexed: 0,
    unplaced: 0,
    bytes: 1,
    firstDate: '',
    lastDate: '',
    firstIssue: 0,
    lastIssue: 0,
    imports: 0,
  ));

  @override
  Future<CorpusResult<List<MasterPerson>>> people(
    String path,
    List<String> names, {
    int? fide,
  }) async {
    asked.add((names, fide));
    return CorpusRead(found);
  }

  @override
  Future<CorpusResult<List<String>>> gamesOf(
    String path,
    List<MasterName> people,
  ) async => CorpusRead([
    for (final id in {for (final who in people) who.fide}) ...?texts[id],
  ]);

  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async => const CorpusRead((games: [], more: false));

  @override
  Future<CorpusResult<String>> game(String path, int id) async =>
      const CorpusFailure('');

  @override
  Future<CorpusResult<(int, int)>> importPgn(String s, String p) async =>
      const CorpusRead((0, 0));
}

/// A directory another window can change just before a save, which then is
/// refused.
class _Contested implements PlayerStore {
  final _kept = MemoryPlayers();

  /// How many saves go through before one is refused; null for all.
  int? savesLeft;

  @override
  Future<PlayerDirectory> read() => _kept.read();
  @override
  Future<void> savePlayer(Player player, {Player? expected}) async {
    if (savesLeft == 0) {
      savesLeft = null;
      throw const PlayerConflict('This player changed in another window.');
    }
    if (savesLeft case final left?) savesLeft = left - 1;
    await _kept.savePlayer(player, expected: expected);
  }

  @override
  Future<void> saveGroup(PlayerGroup group, {PlayerGroup? expected}) =>
      _kept.saveGroup(group, expected: expected);
  @override
  Future<void> removePlayer(Player player) => _kept.removePlayer(player);
  @override
  Future<void> removeGroup(PlayerGroup group) => _kept.removeGroup(group);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WindowFixture w;
  late _Corpus corpus;
  late _Contested people;

  setUp(() async {
    corpus = _Corpus();
    people = _Contested();
    w = WindowFixture(
      masterGames: '/support/master.db',
      masterCorpus: corpus,
      players: people,
    );
    await w.parts.players.directory.save(Player.create('Magnus Carlsen'));
  });
  tearDown(() => w.dispose());

  Player stored() => w.parts.players.directory.players.first;
  String file(Player player) =>
      (w.store.documents[DocumentRef(player.masterFile!)]! as Opened).text;
  int gamesIn(String text) => splitChapterText(text).games.length;

  test(
    'the games are kept in one linked file, analysed without the names '
    'the database uses becoming the player’s, and adding again adds nothing twice',
    () async {
      final players = w.parts.players;
      await players.analysis.select(stored());
      expect(await players.addMasterGames(stored(), [_magnus]), isNull);
      await pumpEventQueue();

      final player = stored();
      expect(player.files, [player.masterFile]);
      expect(player.masterFile, contains('master games/Magnus Carlsen.pgn'));
      expect(player.strings('aliases'), isEmpty);
      expect(players.analysis.corpus!.games, hasLength(2));
      expect(players.analysis.corpus!.unmatched, 0);

      final before = file(player);
      expect(await players.addMasterGames(player, [_magnus]), isNull);
      expect(file(stored()), before);
      expect(stored().files, hasLength(1));
      expect(stored().strings('aliases'), isEmpty);
    },
  );

  test(
    'later games go before those there, and notes written into one stay',
    () async {
      final players = w.parts.players;
      await players.addMasterGames(stored(), [_magnus]);
      final ref = DocumentRef(stored().masterFile!);
      final noted = file(stored()).replaceFirst('1. e4 e5', '1. e4 {best} e5');
      w.store.documents[ref] = Opened(
        noted,
        (await w.store.save(
                  ref,
                  noted,
                  expected: (w.store.documents[ref]! as Opened).revision,
                  scope: const WholeDocument(),
                )
                as Saved)
            .receipt
            .committed,
      );
      corpus.texts[1503014]!.add(
        _game('Carlsen,M', 'Giri,A', 1503014, '1. c4 e5'),
      );
      expect(await players.addMasterGames(stored(), [_magnus]), isNull);
      expect(gamesIn(file(stored())), 3);
      expect(file(stored()), contains('{best}'));
      expect(file(stored()), endsWith('\n\n${noted.trimRight()}\n'));
    },
  );

  test('somebody no longer chosen takes their games with them', () async {
    final players = w.parts.players;
    await players.addMasterGames(stored(), [_magnus, _other]);
    expect(gamesIn(file(stored())), 3);
    await players.addMasterGames(stored(), [_magnus]);
    expect(gamesIn(file(stored())), 2);
    expect(file(stored()), isNot(contains('Bob')));
  });

  test('a second player of the same name gets a file of their own', () async {
    final players = w.parts.players;
    await players.addMasterGames(stored(), [_magnus]);
    final twin = Player.create('Magnus Carlsen');
    await players.directory.save(twin);
    await players.addMasterGames(twin, [_other]);
    final saved = players.directory.players.firstWhere((p) => p.id == twin.id);
    expect(saved.masterFile, endsWith('Magnus Carlsen (2).pgn'));
    expect(gamesIn(file(saved)), 1);
  });

  test('a file left by a removed player of the same name is theirs: a new '
      'one starts a file of their own and touches nothing there', () async {
    final players = w.parts.players;
    await players.addMasterGames(stored(), [_magnus]);
    final old = stored().masterFile!;
    final before = file(stored());
    await players.directory.remove(stored());

    await players.directory.save(Player.create('Magnus Carlsen'));
    await players.analysis.select(stored());
    expect(await players.addMasterGames(stored(), [_other]), isNull);
    await pumpEventQueue();
    expect(stored().masterFile, isNot(old));
    expect(gamesIn(file(stored())), 1);
    expect(players.analysis.corpus!.games, hasLength(1));
    expect(
      (w.store.documents[DocumentRef(old)]! as Opened).text,
      before,
      reason: 'kept as it was',
    );
  });

  test('a save refused at any point leaves no games of somebody no longer '
      'chosen, and no second file', () async {
    final players = w.parts.players;
    for (var saves = 0; saves < 2; saves++) {
      await players.directory.save(Player.create('Again $saves'));
      Player again() => players.directory.players.firstWhere(
        (player) => player.name == 'Again $saves',
      );
      people.savesLeft = saves;
      expect(await players.addMasterGames(again(), [_magnus]), isNotNull);
      people.savesLeft = null;
      expect(await players.addMasterGames(again(), [_other]), isNull);
      expect(file(again()), contains('Bob'));
      expect(gamesIn(file(again())), 1, reason: 'after $saves saves');
      expect(again().files, [again().masterFile]);
      expect(
        w.store.documents.keys.where(
          (ref) => ref.path.contains('Again $saves'),
        ),
        hasLength(1),
      );
    }
  });

  test('a file somebody makes under the name meanwhile is not taken for '
      'theirs', () async {
    final players = w.parts.players;
    w.store.creates.add(const Collision());
    expect(await players.addMasterGames(stored(), [_magnus]), isNull);
    expect(gamesIn(file(stored())), 2);

    await players.directory.save(Player.create('Unlucky'));
    Player unlucky() =>
        players.directory.players.firstWhere((p) => p.name == 'Unlucky');
    w.store.creates.addAll(List.filled(3, const Collision()));
    expect(
      await players.addMasterGames(unlucky(), [_magnus]),
      'Could not save the games.',
    );
    expect(unlucky().masterFile, isNull);
    expect(await players.addMasterGames(unlucky(), [_other]), isNull);
    expect(gamesIn(file(unlucky())), 1);
  });

  test(
    'ticked to begin with: the one certain person, or who was chosen '
    'last time; two people of one name are the user’s to tell apart',
    () async {
      final master = w.parts.players.master;
      Future<Set<MasterPerson>> chosen(Player player) async =>
          (await master.find(player) as MasterFound).chosen;
      expect(await chosen(stored()), {_magnus});
      expect(corpus.asked.last.$1, ['Magnus Carlsen']);
      expect(corpus.asked.last.$2, isNull);

      const twins = [
        MasterPerson(names: ['Smith, J'], match: NameMatch.exact, games: 5),
        MasterPerson(
          names: ['Smith, J'],
          fide: 9,
          match: NameMatch.exact,
          games: 3,
        ),
      ];
      corpus.found = twins;
      final smith = Player.create('J Smith').edited({'fide_id': 77});
      expect(await chosen(smith), isEmpty);
      expect(corpus.asked.last.$2, 77);
      await w.parts.players.directory.save(smith);
      corpus.texts[9] = [_game('Smith, J', 'Bob', 9, '1. b3 b6')];
      await w.parts.players.addMasterGames(smith, [twins.last]);
      final saved = w.parts.players.directory.players.firstWhere(
        (p) => p.id == smith.id,
      );
      expect(await chosen(saved), {twins.last});
    },
  );

  test('a record of another type in the player’s row reads as none', () {
    for (final odd in <Object>['x', 3, <Object>[]]) {
      final player = Player.create('A').edited({'master_games': odd});
      expect(player.masterFile, isNull);
      expect(player.masterNames, isEmpty);
    }
    final player = Player.create('A').edited({
      'master_games': {
        'file': 3,
        'players': [
          'x',
          {'name': 'A,B', 'fide_id': 'y'},
        ],
      },
    });
    expect(player.masterFile, isNull);
    expect(player.masterNames, [(name: 'A,B', fide: null)]);
  });

  group('the dialog', () {
    Future<void> open(WidgetTester tester) async {
      await w.pumpShell(tester, openFolders: false);
      w.parts.players.choose(stored());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add master games…'));
      await tester.pumpAndSettle();
    }

    testWidgets('names everybody it could be with their games, and adds '
        'the ones ticked', (tester) async {
      await open(tester);
      expect(
        find.text(
          'Carlsen,M / Carlsen, Magnus · 2 games · 2019–2024 · up to 2882 · '
          'FIDE 1503014',
        ),
        findsOneWidget,
      );
      expect(find.text('Carlsen,M · 1 game · FIDE 42'), findsOneWidget);
      await tester.tap(find.text('Carlsen,M · 1 game · FIDE 42'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Add 3 games'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(w.parts.players.analysis.corpus!.games, hasLength(3));
    });

    testWidgets('without a database says so and leads to Databases', (
      tester,
    ) async {
      corpus.games = 0;
      await open(tester);
      expect(
        find.text(
          'There are no master games on this computer. Download TWIC or '
          'import a PGN in Databases.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Add games'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Open Databases'));
      await tester.pumpAndSettle();
      expect(w.requests.mode, Mode.databases);
    });

    testWidgets('nobody of that name says which names were looked for', (
      tester,
    ) async {
      corpus.found = const [];
      await open(tester);
      expect(
        find.textContaining('No master games by Magnus Carlsen.'),
        findsOneWidget,
      );
    });
  });
}
