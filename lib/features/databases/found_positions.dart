import '../../chess/fen.dart';
import '../../storage/master_corpus.dart';

/// The games that reach the positions looked at last, so a step back along
/// a line shows its table at once instead of reading every game again.
///
/// Each game costs nine bytes, so what is kept is counted in games: the
/// oldest positions go once the rest hold [most] games, and the last one is
/// always kept.
final class FoundPositions {
  /// Three positions as common as the start, or thousands of rare ones.
  static const most = 6000000;

  final _found = <String, CorpusPosition>{};
  int _games = 0;

  /// The database holds other games now.
  void clear() {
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
