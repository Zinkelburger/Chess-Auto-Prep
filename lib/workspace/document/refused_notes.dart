import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/chapter_line.dart';
import '../../chess/pgn/game_text.dart';
import '../../chess/pgn/game_tree.dart';
import '../../storage/chapter_files.dart';
import 'session_results.dart';

/// A note as it was typed, and why the document would not take it.
typedef RefusedNote = ({String text, EditRefused why});

/// The notes a `DocumentSession` would not take, each kept for the move it
/// was typed on: its field shows it again whenever that move is up to edit,
/// whatever came up in between, until it is put right or taken back. They
/// are in no file, so closing the window asks about them.
///
/// A move is known by the moves that lead to it, not by its place in the
/// tree, which other edits change; and a game shown on its own by what it is
/// called, which stays with it when games are moved. One whose move is gone
/// is shown nowhere, and lands on no other.
final class RefusedNotes {
  RefusedNotes({
    required this._chapter,
    required this._source,
    required this._board,
  });

  /// What is up: its chapter, and the file or the analysis board it is on.
  final Chapter? Function() _chapter;
  final ChapterRef? Function() _source;
  final Object Function() _board;
  final _kept = <_NotePlace, ({RefusedNote note, String file})>{};

  /// Those typed for a file, and which: an analysis board is lost with the
  /// window, its notes too.
  Iterable<({String text, String file})> get inFiles => [
    for (final MapEntry(:key, :value) in _kept.entries)
      if (key.document is String) (text: value.note.text, file: value.file),
  ];

  RefusedNote? at(NodePath at) =>
      _kept.isEmpty ? null : _kept[_placeOf(at)]?.note;

  void keep(NodePath at, String text, EditRefused why) {
    final place = _placeOf(at);
    if (place == null) return;
    final file = _source()?.fileName ?? '';
    _kept[place] = (note: (text: text, why: why), file: file);
  }

  bool forget(NodePath at) =>
      _kept.isNotEmpty && _kept.remove(_placeOf(at)) != null;

  /// The document open as [from] is [to] now. A file takes the notes of
  /// every chapter of it along; a chapter given another name, its own.
  void moved(ChapterRef from, ChapterRef to) {
    for (final MapEntry(key: place, value: note) in _kept.entries.toList()) {
      if (place.document != from.path) continue;
      if (from.path == to.path && place.section != from.section) continue;
      _kept.remove(place);
      _kept[(
        document: to.path,
        section: place.section == from.section ? to.section : place.section,
        game: place.game,
        moves: place.moves,
      )] = (
        note: note.note,
        file: to.fileName,
      );
    }
  }

  _NotePlace? _placeOf(NodePath at) {
    final chapter = _chapter();
    if (chapter == null) return null;
    final line = chapter.tree.lineTo(at);
    if (line.isEmpty && !at.isRoot) return null;
    final source = _source();
    return (
      document: source?.path ?? _board(),
      section: source?.section,
      game: _headersOf(chapter),
      moves: [
        chapter.tree.rootFen,
        for (final move in line) move.uci,
      ].join(' '),
    );
  }

  /// What the one game [chapter] shows is called by, and how many before it
  /// are called the same; null when its games are merged. Not every header:
  /// writing a game can add some, its result among them.
  static String? _headersOf(Chapter chapter) {
    final game = chapter.treeGames.firstOrNull;
    if (chapter.game == null || game == null) return null;
    final called = _calledBy(game);
    final twins = chapter.lines
        .take(chapter.game!)
        .where((other) => _calledBy(other) == called)
        .length;
    return '$twins\n$called';
  }

  static String _calledBy(ChapterLine game) => [
    for (final name in const [
      'Event',
      'Site',
      'Date',
      'Round',
      'White',
      'Black',
    ])
      tagValue(game.tags, name) ?? '',
  ].join('\n');
}

typedef _NotePlace = ({
  Object document,
  String? section,
  String? game,
  String moves,
});
