import 'package:path/path.dart' as p;

import '../../chess/pgn/chapter.dart';

/// The files read lately, kept as they were parsed, so that going back to
/// one — its tab, Back, the recent list — does not read every game again.
///
/// A parse depends on nothing but the file's name and its text, so a kept
/// one is used only when both are what was just read from disk: a file
/// changed by anything, here or elsewhere, is parsed again. The games come
/// back as the very list they were ([Chapter.lines]), so whatever was
/// worked out from them — the viewer's rows, `This file`'s index — holds.
///
/// Kept by how lately each was read, up to [budget] characters of text in
/// all. A file so large that its games are read only when asked for
/// ([readEveryGameUpTo]) costs a small part of what the others do and is
/// counted at an eighth; one still over the budget is not kept.
final class ParsedFiles {
  ParsedFiles({this.budget = 16 * 1024 * 1024});

  /// How many characters of file text the kept parses may come from: the
  /// trees read from them take some thirty times that in memory. Sixteen
  /// megabytes holds two collections of ten thousand games, so that going
  /// from the tab of one to the other's does not read a million moves again.
  final int budget;

  /// Oldest first.
  final _kept = <String, ({String text, Chapter file})>{};

  /// [text], the file at [path], as [readChapter] reads it.
  Future<Chapter> read({
    required String path,
    required String name,
    required String text,
    int? game,
  }) async {
    path = p.normalize(path);
    final kept = _kept.remove(path);
    // Every game merged is another tree than one game's, and is not made
    // from it here: such a read is parsed like a file never seen.
    if (kept != null &&
        kept.file.name == name &&
        (kept.file.game == null) == (game == null) &&
        kept.text == text) {
      _kept[path] = kept;
      return game == null || game == kept.file.game
          ? kept.file
          : withGame(kept.file, game);
    }
    final file = game == null
        ? await readChapter(name: name, text: text)
        : await readChapterShowing(name: name, text: text, game: game);
    _keep(path, text, file);
    return file;
  }

  void _keep(String path, String text, Chapter file) {
    _kept.remove(path);
    if (_cost(text, file) > budget) return;
    _kept[path] = (text: text, file: file);
    var size = _kept.values.fold(
      0,
      (n, kept) => n + _cost(kept.text, kept.file),
    );
    while (size > budget) {
      final oldest = _kept.remove(_kept.keys.first)!;
      size -= _cost(oldest.text, oldest.file);
    }
  }

  static int _cost(String text, Chapter file) =>
      file.game != null && text.length > readEveryGameUpTo
      ? text.length ~/ 8
      : text.length;
}
