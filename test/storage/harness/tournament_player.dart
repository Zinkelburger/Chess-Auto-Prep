// A second copy of the app, or the runner under tools/, part-way through a
// tournament: it has saved one game and plays on until it is killed.
import 'dart:async';
import 'dart:io';

import 'package:chess_auto_prep/chess/tournament/config.dart';
import 'package:chess_auto_prep/chess/tournament/result.dart';
import 'package:chess_auto_prep/storage/pgn_file_store.dart';
import 'package:chess_auto_prep/storage/tournaments.dart';

Future<void> main(List<String> args) async {
  final [root, support, documents] = args;
  final store = FileTournaments(
    root: Directory(root),
    support: Directory(support),
    documents: PgnFileStore(
      documents: Directory(documents),
      support: Directory(support),
    ),
  );
  final initial = Tournament({
    'version': 1,
    'id': 'test',
    'createdAt': '2026-09-27',
    'status': 'pending',
    'config': {
      'name': 'Match',
      'engines': [
        TournamentEngine.bundled('A').json,
        TournamentEngine.bundled('B').json,
      ],
    },
    'games': <Object>[],
  });
  final created = await store.create(initial);
  final saved = await store.save(
    initial,
    initial.changed({
      'status': 'running',
      'games': [
        {
          'gameIndex': 0,
          'whiteIndex': 0,
          'blackIndex': 1,
          'result': 'whiteWins',
        },
      ],
    }),
    '[Event "Match"]\n[Result "1-0"]\n\n1. e4 1-0\n',
    expectedPgn: null,
  );
  if (created is! TournamentSaved || saved is! TournamentSaved) exit(1);
  stdout.writeln('playing $pid');
  await stdout.flush();
  await Completer<void>().future.timeout(const Duration(minutes: 5));
}
