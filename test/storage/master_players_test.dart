// Finding one person in a real master games database, and their games as PGN.
import 'dart:io';

import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:chess_auto_prep/chess/players/master_names.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_games_import.dart';
import 'package:chess_auto_prep/storage/master_players.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

String _game(
  String white,
  String black, {
  String date = '2024.01.01',
  String event = 'Open',
  int? whiteFide,
  int? blackFide,
  int? whiteElo,
  String moves = '1. e4 e5',
}) => [
  '[Event "$event"]',
  '[Date "$date"]',
  '[White "$white"]',
  '[Black "$black"]',
  '[Result "1-0"]',
  if (whiteElo != null) '[WhiteElo "$whiteElo"]',
  if (whiteFide != null) '[WhiteFideId "$whiteFide"]',
  if (blackFide != null) '[BlackFideId "$blackFide"]',
  '',
  '$moves 1-0',
  '',
].join('\n');

void main() {
  late Directory folder;
  late String database;
  const corpus = SqliteMasterCorpus();

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('master-players-');
    database = p.join(folder.path, 'master_games.db');
  });
  tearDown(() => folder.delete(recursive: true));

  void import(List<String> games) {
    final file = File(p.join(folder.path, 'games.pgn'))
      ..writeAsStringSync(games.join('\n'));
    importMasterPgn(database, file.path);
  }

  Future<List<MasterPerson>> people(List<String> names, {int? fide}) async =>
      (await corpus.people(database, names, fide: fide)
              as CorpusRead<List<MasterPerson>>)
          .value;

  Future<List<String>> gamesOf(List<MasterName> who) async =>
      (await corpus.gamesOf(database, who) as CorpusRead<List<String>>).value;

  test('a person is one row whatever the games call them, with how many '
      'games, the years and the best rating; a namesake is another', () async {
    import([
      _game('Carlsen,M', 'Ding Liren', whiteFide: 1503014, whiteElo: 2830),
      _game(
        'So,W',
        'Carlsen, Magnus',
        blackFide: 1503014,
        date: '2019.05.05',
        moves: '1. d4 d5',
      ),
      _game('Carlsen,M', 'Bob', whiteFide: 42, whiteElo: 1900),
      _game('Carlsen, Henrik', 'Bob'),
      _game('Carlsson,M', 'Bob'),
    ]);
    final found = await people(['Magnus Carlsen']);
    expect(found, hasLength(2));
    final magnus = found.first;
    expect(magnus.fide, 1503014);
    expect(magnus.names, unorderedEquals(['Carlsen,M', 'Carlsen, Magnus']));
    expect(magnus.match, NameMatch.exact);
    expect(magnus.games, 2);
    expect((magnus.firstYear, magnus.lastYear), (2019, 2024));
    expect(magnus.bestRating, 2830);
    expect(found.last.fide, 42);
    expect(found.last.match, NameMatch.possible);
  });

  test('a FIDE ID settles it: its games whatever name they carry, and none '
      'under another', () async {
    import([
      _game('Ushenina,A', 'Bob', whiteFide: 7, moves: '1. e4 c5'),
      _game('Married, Anna', 'Bob', whiteFide: 7, moves: '1. e4 c6'),
      _game('Ushenina,A', 'Bob', whiteFide: 8, moves: '1. e4 e6'),
      _game('Ushenina,A', 'Bob', moves: '1. e4 d6'),
    ]);
    final found = await people(['Anna Ushenina'], fide: 7);
    expect(found.map((person) => (person.fide, person.games)), [
      (7, 2),
      (null, 1),
    ]);
    expect(found.first.match, NameMatch.exact);
    expect(found.last.match, NameMatch.possible);
  });

  test('a short surname does not find the longer ones it begins', () async {
    import([
      _game('Li,C', 'Bob'),
      _game('Lindgren,C', 'Bob'),
      _game('Li-Smith,C', 'Bob'),
      _game('LI, Chao', 'Bob'),
    ]);
    expect((await people(['Li Chao'])).map((person) => person.names.single), [
      'LI, Chao',
      'Li,C',
    ]);
  });

  test('the games are each there once, newest first, as a file that reads '
      'back game for game with the FIDE IDs in it', () async {
    import([
      _game('Bob', 'Carlsen,M', blackFide: 1, date: '2020.01.01', event: ''),
      _game('Carlsen,M', 'Bob', whiteFide: 1, date: '2024.02.02'),
      _game('Carlsen,M', 'Bob', whiteFide: 1, date: '????.??.??'),
      _game('Carlsen,M', 'Bob', whiteFide: 2),
      _game('Carlsen,M', 'Bob'),
    ]);
    final texts = await gamesOf([(name: 'Carlsen,M', fide: 1)]);
    final games = splitChapterText(texts.join('\n')).games;
    expect(games, hasLength(3), reason: 'a game without an event too');
    final read = games.map((game) => readGame(game.text)).toList();
    expect(read.map((game) => tagValue(game.tags, 'Date')), [
      '2024.02.02',
      '2020.01.01',
      '????.??.??',
    ]);
    expect(tagValue(read.first.tags, 'WhiteFideId'), '1');
    expect(read.every((game) => game.rewritable), isTrue);
    expect(await gamesOf([(name: 'Carlsen,M', fide: null)]), hasLength(1));
  });

  test('a game whose moves are damaged is left out, not fatal', () async {
    import([
      _game('Carlsen,M', 'Bob'),
      _game('Carlsen,M', 'Bob', moves: '1. d4 d5'),
    ]);
    sqlite3.open(database)
      ..execute("UPDATE games SET movetext = x'0102' WHERE id = 1")
      ..close();
    final texts = await gamesOf([(name: 'Carlsen,M', fide: null)]);
    expect(texts.single, contains('1. d4 d5'));
  });

  test('no database is nobody', () async {
    expect(await people(['Magnus Carlsen']), isEmpty);
    expect(File(database).existsSync(), isFalse);
  });
}
