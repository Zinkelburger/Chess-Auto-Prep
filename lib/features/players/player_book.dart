import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../chess/fen.dart';
import '../../chess/training/training_line.dart';
import '../../storage/chapter_files.dart';
import '../../workspace/book/book_moves.dart';
import '../../workspace/book/books.dart';
import '../../workspace/book/repertoire_shelf.dart';
import 'likely_lines.dart';
import 'lines_to_train.dart';
import 'player_analysis.dart';

/// Takes the lines to train out of all those of the book.
typedef LinePick = List<TrainingLine> Function(List<TrainingLine> book);

/// What the person open plays into the user's own book: the ways of theirs
/// that are likely in the next game, for either colour, where the book has no
/// answer to them, and the lines to train for it.
///
/// Worked out from the games already read and the book already indexed, when
/// a pane asks: following the few hundred positions both have takes a few
/// milliseconds, less than handing the two over to another isolate. The book
/// is read while something showing this is up ([watch]).
final class PlayerBook extends ChangeNotifier {
  PlayerBook(this.analysis, this.moves, this._shelf, this._books) {
    analysis.addListener(notifyListeners);
    moves.addListener(notifyListeners);
  }

  final PlayerAnalysis analysis;

  /// What the book plays, for the marks beside their moves.
  final BookMoves moves;
  final RepertoireShelf _shelf;
  final Books _books;

  Object? _inputs;
  final _found = <Side, LikelyLines>{};

  void watch() => moves.watch();
  void unwatch() => moves.unwatch();

  /// Why the book could not be read, or null.
  String? get problem =>
      _books.problem ??
      (_shelf.problem == null ? null : 'Could not read your book.');

  /// Whether the book is being read for the first time; read again, what it
  /// said before stays.
  bool get reading => _shelf.version == 0 && problem == null;

  Future<void> retry() async {
    await _books.load();
    _shelf.forget();
  }

  /// The chapters of the book in use for [side] with any moves in them.
  List<BookChapter> _chapters(Side side) => [
    for (final (ref, index) in moves.chapters(side))
      if (index.movesAt(index.start.position)?.isNotEmpty ?? false)
        (ref: ref, index: index, repertoire: p.dirname(ref.path)),
  ];

  /// Whether the book in use has anything for [side].
  bool has(Side side) => _chapters(side).isNotEmpty;

  /// What to call [ref] of the chapters for [side]: by its name, with its
  /// repertoire's where another has a chapter called the same.
  String nameOf(ChapterRef ref, Side side) =>
      _chapters(side).any(
        (other) =>
            other.ref.name == ref.name &&
            other.ref.repertoire != ref.repertoire,
      )
      ? '${ref.repertoire} · ${ref.name}'
      : ref.name;

  /// The ways into the book in their games as [theirs].
  LikelyLines as(Side theirs) {
    final inputs = (analysis.filtered, _shelf.version, _books.revision);
    if (inputs != _inputs) {
      _inputs = inputs;
      _found.clear();
    }
    return _found[theirs] ??= likelyLines(
      _games(theirs),
      _chapters(theirs.opposite),
    );
  }

  TheirGames _games(Side theirs) => switch (analysis.corpus) {
    final corpus? => CorpusGames(corpus, theirs, analysis.gamesAs(theirs)),
    null => const NoGames(),
  };

  /// What picks the lines to train for the colour looked at, as things stand
  /// now; null when there are none.
  LinePick? get pick {
    final side = analysis.side;
    final likely = as(side);
    if (!likely.lines.any((line) => line.answered)) return null;
    final games = _games(side);
    return (book) => linesToTrain(likely, games, book);
  }

  /// The newest of the games looked at that reached [fen].
  int? gameAt(Fen fen) {
    final at = analysis.corpus?.at(fen, analysis.side);
    return at == null
        ? null
        : analysis.gameIndexes.where(at.games.contains).firstOrNull;
  }

  @override
  void dispose() {
    analysis.removeListener(notifyListeners);
    moves.removeListener(notifyListeners);
    super.dispose();
  }
}
