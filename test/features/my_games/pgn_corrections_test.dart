// A PGN file somebody corrects, and a user who picked the wrong player: the
// games, puzzles and history that are right stay, the rest goes.
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edit.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:chess_auto_prep/chess/tactics/analyzed_games.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/chess/tactics/own_games.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle_edits.dart';
import 'package:chess_auto_prep/features/my_games/my_games.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/pgn_file_import.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/my_games_fixture.dart';
import '../../support/scripted_store.dart';
import '../../support/tactics_fixture.dart';
import '../../support/viewer_fixture.dart';

String _game(
  String white,
  String black,
  int round, {
  String moves = '1. e4 e5 2. Nf3',
  String? date,
}) =>
    '[Event "Harbour Open"]\n[Site "Here"]\n'
    '[Date "${date ?? '2026.12.1$round'}"]\n[Round "$round"]\n'
    '[White "$white"]\n[Black "$black"]\n[Result "1-0"]\n\n$moves 1-0';

void main() {
  const me = 'Vexler, Ada';
  const file = '/otb/weekend.pgn';

  /// Black walks into mate with `3... Nf6`.
  const mated = '1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7#';
  late ReviewRig r;
  late ScriptedImport disk;

  setUp(() {
    disk = ScriptedImport();
    r = ReviewRig(accounts: {}, files: disk, picker: ScriptedPicker(file));
  });
  tearDown(() => r.dispose());

  void hold(List<String> games, {String path = file}) =>
      disk.picked[path] = PickedText('${games.join('\n\n')}\n');

  Future<List<String>> saved() async =>
      await r.cache.all(GameSite.pgn, me) ?? const <String>[];
  String? black(String game) => tagValue(readHeaders(game), 'Black');
  List<Puzzle> mined() => [
    for (final puzzle in r.puzzlesOnDisk)
      if (puzzle.gameId.startsWith('pgn-v2:')) puzzle,
  ];

  /// As if the solver had solved the last puzzle of the set.
  void solveLast() {
    final set = parseChapter(name: 'Default', text: r.setText);
    final puzzle = puzzlesOf(set.lines).last;
    final edit =
        recordAttempt(
              set,
              index: puzzle.index,
              fen: puzzle.fen,
              solved: true,
              seconds: 3,
              now: DateTime(2026, 12, 20),
            )
            as ChapterEdited;
    final text = writeChapter(edit.chapter);
    r.store.documents[tacticsRef] = Opened(text, scriptedRevision(text));
  }

  test('a name put right in the file leaves one game, reviewed once, with '
      'its puzzle and its history, and it goes with the file', () async {
    hold([_game('Dimov, H', me, 1, moves: mated), _game(me, 'Rook, Ivo', 2)]);
    await r.games.addFile(file, names: me);
    expect(mined(), hasLength(1));
    solveLast();
    final id = gameIdIn((await saved()).first);
    final set = r.setText;
    hold([
      _game('Dimova, Hana', me, 1, moves: mated),
      _game(me, 'Rook, Ivo', 2),
    ]);
    // Read twice: the file never says the id it had before.
    for (var i = 0; i < 2; i++) {
      await r.games.start();
      expect((r.games.status as MyGamesDone).reviewed, 0);
      final games = await saved();
      expect(games, hasLength(2));
      expect(games.first, contains('[White "Dimova, Hana"]'));
      expect(gameIdIn(games.first), id);
    }
    expect(r.setText, set, reason: 'puzzle and history untouched');
    await r.games.removeFiles({file});
    expect(await saved(), isEmpty);
  });

  test('moves added at the end are reviewed, in the same game; what was '
      'tried on its puzzles stays', () async {
    hold([
      _game('Dimov, Hana', me, 1, moves: mated),
      _game(me, 'Rook, Ivo', 2),
    ]);
    await r.games.addFile(file, names: me);
    solveLast();
    hold([
      _game('Dimov, Hana', me, 1, moves: mated),
      _game(me, 'Rook, Ivo', 2, moves: '1. e4 e5 2. Nf3 Nc6 3. Bb5'),
    ]);
    await r.games.start();
    expect((r.games.status as MyGamesDone).reviewed, 1);
    final games = await saved();
    expect(games, hasLength(2));
    expect(games.last, contains('3. Bb5'));
    expect(mined().single.stats.successes, 1);
    await r.games.start();
    expect((r.games.status as MyGamesDone).reviewed, 0);
    expect(await saved(), hasLength(2));
  });

  test(
    'a game taken out of the file goes, unless another file has it',
    () async {
      const club = '/otb/club.pgn';
      final (one, two) = (_game(me, 'Dimov, H', 1), _game(me, 'Rook, I', 2));
      hold([one, two]);
      hold([two], path: club);
      await r.games.addFile(file, names: me);
      await r.games.addFile(club, names: me);
      hold([_game(me, 'Pawn, P', 3, moves: '1. d4 d5')]);
      await r.games.start();
      expect((await saved()).map(black), ['Rook, I', 'Pawn, P']);
    },
  );

  test('a result put right keeps what is noted at the saved moves', () {
    final saved = ownGamesIn(
      _game(me, 'Dimov, H', 1),
      me,
    ).single.replaceFirst('2. Nf3', '2. Nf3 {My plan.}');
    final found = ownGamesIn(
      _game(me, 'Dimov, Hana', 1).replaceAll('1-0', '1/2-1/2'),
      me,
    );
    final game = correctedGames([saved], found).values.single;
    expect(game.replayed, isFalse);
    expect(game.id, gameIdIn(saved));
    expect(game.text, contains('[Result "1/2-1/2"]'));
    expect(game.text!.trimRight(), endsWith('2. Nf3 {My plan.} 1/2-1/2'));
  });

  test('two games of a round against one another\'s opponents are two', () {
    // Same short draw, another opponent in another round.
    final lost = [
      ownGamesIn(_game(me, 'Dimov, H', 1), me).single,
      ownGamesIn(_game(me, 'Rook, Ivo', 2), me).single,
    ];
    final found = ownGamesIn(_game(me, 'Pawn, Peter', 5), me);
    expect(correctedGames(lost, found), isEmpty);
  });

  test('the wrong player put right: their puzzles go, and the games are '
      'reviewed for the user', () async {
    hold([
      _game(me, 'Stranger, S', 1, moves: mated),
      _game('Stranger, S', me, 2, moves: mated),
      _game('Stranger, S', 'Else, E', 3),
    ]);
    final before = r.setText;
    await r.games.addFile(file, names: 'Stranger, S');
    expect(mined(), hasLength(1), reason: 'the stranger was mated in 1');
    expect(analyzedIn(r.setText), hasLength(greaterThan(2)));
    await r.games.saveUsernames(names: me);
    expect(mined(), isEmpty);
    expect(
      parseChapter(name: 'Default', text: r.setText).lines.map((l) => l.text),
      parseChapter(name: 'Default', text: before).lines.map((l) => l.text),
    );
    await r.games.start();
    expect((r.games.status as MyGamesDone).reviewed, 2);
    expect(await saved(), hasLength(2));
    expect(mined().single.white, 'Stranger, S');
  });

  test(
    'with a puzzle up, the set on the board is put right the same way',
    () async {
      hold([_game(me, 'Stranger, S', 1, moves: mated)]);
      await r.games.addFile(file, names: 'Stranger, S');
      await r.session.open(tacticsRef, game: 0);
      final done = analyzedIn(r.setText);
      expect(await r.games.saveUsernames(names: me), isTrue);
      expect(mined(), isEmpty);
      expect(done.difference(analyzedIn(r.setText)), hasLength(1));
      await r.games.start();
      expect((r.games.status as MyGamesDone).reviewed, 1);
    },
  );

  test(
    'another spelling of one\'s own name, or a slip, takes nothing away',
    () async {
      hold([_game('Stranger, S', me, 1, moves: mated)]);
      await r.games.addFile(file, names: me);
      final set = r.setText;
      for (final names in ['$me; Ada Vexler', 'Vexlre, Ada', me, '']) {
        await r.games.saveUsernames(names: names);
        expect(r.setText, set, reason: names);
      }
    },
  );

  test(
    'while the puzzles cannot be changed the name stays as it was',
    () async {
      hold([_game('Stranger, S', me, 1, moves: mated)]);
      await r.games.addFile(file, names: 'Stranger, S');
      r.store.documents[tacticsRef] = const Unreadable('no');
      expect(await r.games.saveUsernames(names: me), isFalse);
      expect(r.games.accounts.fileNames, 'Stranger, S');
      expect(r.games.accounts.problem, isNotNull);
    },
  );

  test('games without a date are the oldest', () async {
    hold([
      _game(me, 'Old, Club', 1, date: '????.??.??'),
      _game(me, 'Weekend, W', 2),
      _game(me, 'Year, Only', 3, date: '2026.??.??'),
    ]);
    await r.games.addFile(file, names: me);
    expect(
      (await r.cache.newest(
        GameSite.pgn,
        '',
        max: 5,
      ))!.map((game) => black(game.text)),
      ['Weekend, W', 'Year, Only', 'Old, Club'],
    );
  });

  test('who the user is, is only guessed where nobody else could be', () {
    String? likely(List<String> games) {
      final (:players, games: count) = playersIn(games.join('\n\n'));
      return likelyOwner(players, count);
    }

    expect(likely([_game(me, 'A, A', 1), _game('B, B', me, 2)]), me);
    expect(likely([_game(me, 'A, A', 1)]), isNull);
    expect(likely([_game(me, 'A, A', 1), _game('A, A', me, 2)]), isNull);
    expect(
      likely([
        _game(me, 'A, A', 1),
        _game('A, A', me, 2),
        _game(me, 'B, B', 3),
      ]),
      isNull,
      reason: 'the one played twice could be them as well',
    );
    expect(
      likely([_game(me, 'A, A', 1), _game('B, B', 'C, C', 2)]),
      isNull,
      reason: 'half the games is no majority',
    );
    expect(likelyOwner(const {}, 0), isNull);
  });
}
