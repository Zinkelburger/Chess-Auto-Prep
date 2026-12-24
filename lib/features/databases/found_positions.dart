import '../../chess/fen.dart';
import '../../storage/master_corpus.dart';

/// The games that reach the positions looked at last, so a step back along
/// a line shows its table at once instead of reading every game again.
///
/// Each game costs nine bytes, so what is kept is counted in games: the
/// oldest positions go once the rest hold [most] games, and the last one is
/// always kept. All go when the database's size changes.
final class FoundPositions {
  /// Three positions as common as the start, or thousands of rare ones.
  static const most = 6000000;

  final _found = <String, CorpusPosition>{};
  CorpusSize _size = emptyCorpus;
  int _games = 0;

  /// The positions are of a database of [size] from now on.
  void of(CorpusSize size) {
    final same =
        size.games == _size.games &&
        size.unplaced == _size.unplaced &&
        size.imports == _size.imports &&
        size.lastIssue == _size.lastIssue;
    _size = size;
    if (same) return;
    _found.clear();
    _games = 0;
  }

  CorpusPosition? at(Fen position) => _found[position.position];

  void keep(Fen position, CorpusPosition found) {
    final key = position.position;
    _games += found.games.length - (_found.remove(key)?.games.length ?? 0);
    _found[key] = found;
    while (_games > most && _found.length > 1) {
      _games -= _found.remove(_found.keys.first)!.games.length;
    }
  }
}
