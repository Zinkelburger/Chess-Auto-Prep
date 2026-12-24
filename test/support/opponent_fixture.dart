import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/repertoire_index.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:chess_auto_prep/features/players/likely_lines.dart';
import 'package:chess_auto_prep/features/players/player_games.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:dartchess/dartchess.dart' show Side;

/// Alex's games as White, each `(times, moves)` played that often and won;
/// the PGN of one ends in [result].
String gamesOfAlex(
  List<(int, String)> played, {
  Side side = Side.white,
  String result = '1-0',
}) => [
  for (final (line, (times, moves)) in played.indexed)
    for (var i = 0; i < times; i++)
      '[Event "Club"]\n[Round "$line.$i"]\n'
          '[White "${side == Side.white ? 'Alex' : 'Bob $line $i'}"]\n'
          '[Black "${side == Side.black ? 'Alex' : 'Bob $line $i'}"]\n'
          '[Date "2026.01.${(line * 10 + i) % 28 + 1}"]\n[Result "$result"]\n\n'
          '$moves $result\n\n',
].join();

/// Those games as the walk through the book asks them.
CorpusGames alexPlays(List<(int, String)> played, {Side side = Side.white}) {
  final texts = gamesOfAlex(played, side: side).trim().split('\n\n[Event');
  final corpus = buildPlayerCorpus(
    {'alex'},
    [
      for (final (i, text) in texts.indexed)
        PlayerGame(
          file: const DocumentRef('/collections/alex.pgn'),
          index: i,
          text: i == 0 ? text : '[Event$text',
        ),
    ],
  );
  return CorpusGames(corpus, side, [
    for (final (i, _) in corpus.games.indexed) i,
  ]);
}

Chapter _chapter(String name, String text) =>
    parseChapter(name: name, text: '// Color: Black\n\n$text');

String _path(String repertoire, String name) =>
    '/repertoires/$repertoire/$name.pgn';

/// Black chapters of one repertoire, by name, each a PGN of lines.
List<BookChapter> blackBook(
  Map<String, String> chapters, {
  String repertoire = 'Mine',
}) => [
  for (final MapEntry(key: name, value: text) in chapters.entries)
    (
      ref: ChapterRef.at(_path(repertoire, name)),
      index: RepertoireIndex.of(_chapter(name, text).tree, Side.black),
      repertoire: repertoire,
    ),
];

/// The lines of [blackBook]'s chapters, as the trainer has them.
List<TrainingLine> blackLines(Map<String, String> chapters) => [
  for (final MapEntry(key: name, value: text) in chapters.entries)
    ...trainingLines(_chapter(name, text), source: _path('Mine', name)),
];

/// One chapter holding a game for each of [lines].
String linesOf(List<String> lines, {String tags = ''}) => [
  for (final (i, line) in lines.indexed) '[Event "$i"]\n$tags\n$line *\n',
].join('\n');
