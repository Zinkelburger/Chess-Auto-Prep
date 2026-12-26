import 'package:chess_auto_prep/chess/explorer_answer.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/net/lichess_explorer.dart';
import 'package:chess_auto_prep/storage/master_book.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer.dart';
import 'package:chess_auto_prep/workspace/explorer/game_fetcher.dart';
import 'package:chess_auto_prep/workspace/explorer/local_games.dart';
import 'package:chess_auto_prep/workspace/explorer/whole_games.dart';
import 'package:flutter/foundation.dart';

/// What the masters database says at the start: two moves and one game.
const startAnswer = ExplorerAnswer(
  moves: [
    ExplorerMove(uci: 'e2e4', san: 'e4', white: 100, draws: 50, black: 30),
    ExplorerMove(uci: 'd2d4', san: 'd4', white: 60, draws: 40, black: 20),
  ],
  games: [
    ExplorerGame(
      id: 'abcd1234',
      white: 'Carlsen, M',
      black: 'Nakamura, H',
      whiteElo: 2830,
      blackElo: 2780,
      result: '1-0',
      year: 2024,
    ),
  ],
);

/// After 1. e4: one reply.
const afterE4Answer = ExplorerAnswer(
  moves: [
    ExplorerMove(uci: 'e7e5', san: 'e5', white: 10, draws: 10, black: 10),
  ],
);

/// A Lichess explorer whose answers the test writes, remembering what it
/// was asked. It never reaches the network.
final class ScriptedExplorerApi implements LichessExplorer {
  ScriptedExplorerApi({ExplorerFetch Function(ExplorerQuery)? answer})
    : answer = answer ?? ((_) => const ExplorerFetched(startAnswer));

  ExplorerFetch Function(ExplorerQuery) answer;

  /// Thrown by the next fetch instead of answering it.
  Object? throwing;

  /// What a game fetch answers; null fails it.
  String? pgn = '[Event "Scripted"]\n\n1. e4 e5 1-0\n';

  /// What a game fetch waits for before it answers, when set.
  Future<void>? holdGame;

  /// Thrown by a game's fetch instead of answering, when set.
  Object? throwGame;

  final asked = <ExplorerQuery>[];
  final gamesAsked = <(String, bool)>[];

  @override
  Future<ExplorerFetch> fetch(ExplorerQuery query) async {
    asked.add(query);
    if (throwing case final error?) throw error;
    return answer(query);
  }

  @override
  Future<String?> gamePgn(String id, {required bool masters}) async {
    gamesAsked.add((id, masters));
    await holdGame;
    if (throwGame case final error?) throw error;
    return pgn;
  }
}

/// A master book the test fills, or leaves absent.
final class ScriptedBook implements MasterBook {
  ScriptedBook({this.present = false, BookLookup Function(Fen, bool)? answer})
    : answer = answer ?? ((_, _) => const BookFound(startAnswer));

  bool present;
  BookLookup Function(Fen, bool) answer;
  String? pgn = '[Event "TWIC"]\n\n1. d4 d5 1/2-1/2\n';

  /// Thrown by a game's fetch instead of answering, when set.
  Object? throwing;
  final asked = <(Fen, bool)>[];
  final gamesAsked = <String>[];

  @override
  Future<bool> available() async => present;

  @override
  Future<BookLookup> lookup(Fen fen, {required bool classicalOnly}) async {
    asked.add((fen, classicalOnly));
    return answer(fen, classicalOnly);
  }

  @override
  Future<String?> gamePgn(String id) async {
    gamesAsked.add(id);
    if (throwing case final error?) throw error;
    return pgn;
  }
}

/// Games on this machine as a tree the test sets: its state, its answer
/// and its games' PGN. Counts how often it was wanted and forgotten.
final class ScriptedLocalGames extends ChangeNotifier implements SavedGames {
  @override
  TreeState state = const TreeUnbuilt();

  ExplorerAnswer? answer;

  @override
  String? summary;

  final pgns = <String, String>{};
  int wanted = 0;
  int forgotten = 0;

  /// Tells the explorer something changed, as a built tree would.
  void changed() => notifyListeners();

  @override
  void want() => wanted++;

  @override
  ExplorerAnswer? answerAt(Fen fen) => answer;

  @override
  void forget() => forgotten++;

  @override
  String? gamePgn(String id) => pgns[id];
}

/// Where fetched games are kept in these tests.
const explorerCollections = '/Documents/pgn_collections';

/// An explorer over [session] that answers as soon as the event queue
/// turns: no rest before asking, so a test pumps once and looks.
Explorer explorerOver(
  DocumentSession session, {
  required SettingsStore settings,
  LichessExplorer? lichess,
  ScriptedBook? book,
  LocalGames? thisFile,
  SavedGames? myGames,
  WholeGames? whole,
  Listenable? twicChanged,
  Duration debounce = Duration.zero,
}) => Explorer(
  session: session,
  settings: settings,
  databases: ExplorerDatabases(
    lichess: lichess ?? ScriptedExplorerApi(),
    book: book ?? ScriptedBook(),
    thisFile: thisFile ?? ScriptedLocalGames(),
    myGames: myGames ?? ScriptedLocalGames(),
    whole: whole,
    twicChanged: twicChanged,
  ),
  debounce: debounce,
);

/// A game fetcher over [documents] that keeps games under
/// [explorerCollections].
GameFetcher gamesOver(
  PgnDocumentStore documents, {
  ScriptedExplorerApi? lichess,
  ScriptedBook? book,
  SavedGames? myGames,
}) => GameFetcher(
  databases: ExplorerDatabases(
    lichess: lichess ?? ScriptedExplorerApi(),
    book: book ?? ScriptedBook(),
    thisFile: ScriptedLocalGames(),
    myGames: myGames ?? ScriptedLocalGames(),
  ),
  documents: documents,
  collections: explorerCollections,
);

/// Waits, on real time, for [tree] to finish what it is doing.
Future<void> settled(LocalGames tree) async {
  for (var tries = 0; tries < 1000; tries++) {
    if (tree.state case TreeBuilt() || TreeEmpty() || TreeFailed()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  throw StateError('the tree never finished: ${tree.state}');
}

/// The moves of [answer], most played first, as UCI.
List<String> movesOf(ExplorerAnswer? answer) => [
  for (final move in answer?.moves ?? const <ExplorerMove>[]) move.uci,
];
