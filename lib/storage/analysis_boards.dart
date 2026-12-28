import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../diagnostics/log.dart';
import 'atomic_write.dart';
import 'file_lock.dart';
import 'operation_id.dart';
import 'recovery_files.dart' show RecoveryRequired, discardLeftoverStage;
import 'recovery_quarantine.dart';

/// An analysis board as it is kept for the next launch: no file of the user's
/// holds it, and its tab names it by [id].
final class SavedBoard {
  const SavedBoard({
    required this.id,
    required this.name,
    required this.text,
    this.cursor = const [],
    this.black = false,
    this.asked = false,
  });

  final String id;

  /// What its tab is called: `Analysis 2`.
  final String name;

  /// The board as a chapter's text: its side, its game and what is noted on
  /// it.
  final String text;

  /// The move it was left on, as the way to it through the tree.
  final List<int> cursor;

  /// Whether it was seen from the black side.
  final bool black;

  /// Whether the user made it with the row's `+`.
  final bool asked;
}

/// Where the boards are kept. The filesystem is a real boundary, so this is
/// an interface: [AnalysisBoardFiles] in the app, an in-memory one in a test.
abstract interface class AnalysisBoards {
  /// Every board kept, the oldest first. One that cannot be read is left out
  /// and costs the others nothing.
  Future<List<SavedBoard>> all();

  /// Keeps [board] in place of what was kept under its id. Throws when it
  /// could not be written; what was kept is then still there.
  Future<void> keep(SavedBoard board);

  /// Forgets the board [id]: its tab was closed, or it was emptied.
  Future<void> drop(String id);
}

/// One JSON file per board, `<support>/analysis-boards/<id>.json`, written
/// whole and atomically.
final class AnalysisBoardFiles implements AnalysisBoards {
  AnalysisBoardFiles(Directory support)
    : _support = support,
      _folder = Directory(p.join(support.path, folder));

  /// The folder under Support.
  static const folder = 'analysis-boards';

  /// The record's format; any other is set aside rather than read.
  static const version = 1;

  final Directory _support;
  final Directory _folder;

  File _fileFor(String id) => File(p.join(_folder.path, '$id.json'));

  /// Only a record that is no board is set aside. One that cannot be read
  /// just now stays where it is for the next launch, and the log says so.
  @override
  Future<List<SavedBoard>> all() async {
    try {
      if (!await _folder.exists()) return const [];
      return await withDirectoryLock(_folder, () async {
        final files = [
          await for (final entry in _folder.list(followLinks: false))
            if (entry is File && p.extension(entry.path) == '.json') entry,
        ]..sort((a, b) => a.path.compareTo(b.path));
        return [for (final file in files) ?await _read(file)];
      });
    } on Object catch (error) {
      log.w('read the analysis boards; they stay for now', error);
      return const [];
    }
  }

  Future<SavedBoard?> _read(File file) async {
    SavedBoard? board;
    try {
      final bytes = await file.readAsBytes();
      board = bytes.length < _offThreadFrom
          ? _decoded(bytes)
          : await _decodedElsewhere(bytes);
    } on FormatException {
      board = null;
    } on Object catch (error) {
      log.w('read the analysis board ${file.path}; it stays for now', error);
      return null;
    }
    if (board?.id == p.basenameWithoutExtension(file.path)) return board;
    await quarantine(_support, file, 'unreadable analysis board');
    return null;
  }

  @override
  Future<void> keep(SavedBoard board) async {
    final record = {
      'version': version,
      'id': OperationId(board.id),
      'name': board.name,
      'asked': board.asked,
      'black': board.black,
      'cursor': board.cursor,
      'text': board.text,
    };
    final bytes = board.text.length < _offThreadFrom
        ? utf8.encode(jsonEncode(record))
        : await _encodedElsewhere(record);
    await _folder.create(recursive: true);
    await withDirectoryLock(_folder, () async {
      final path = _fileFor(board.id).path;
      await discardLeftoverStage(path);
      await replaceFile(path, bytes);
    });
  }

  @override
  Future<void> drop(String id) async {
    if (!await _folder.exists()) return;
    await withDirectoryLock(_folder, () async {
      final file = _fileFor(id);
      if (await file.exists()) await file.delete();
    });
  }

  /// [bytes] as a board, null when they are JSON of another shape; throws
  /// [FormatException] when they are not UTF-8 JSON at all.
  static SavedBoard? _decoded(List<int> bytes) {
    final data = jsonDecode(utf8.decode(bytes));
    if (data case {
      'version': version,
      'id': final String id,
      'name': final String name,
      'asked': final bool asked,
      'black': final bool black,
      'cursor': final List<Object?> cursor,
      'text': final String text,
    } when cursor.every((index) => index is int && index >= 0)) {
      try {
        OperationId(id);
      } on RecoveryRequired {
        return null;
      }
      return SavedBoard(
        id: id,
        name: name,
        text: text,
        cursor: cursor.cast<int>().toList(),
        black: black,
        asked: asked,
      );
    }
    return null;
  }

  static const _offThreadFrom = 64 * 1024;
}

// Top level, so the closure each sends carries only its argument.

Future<List<int>> _encodedElsewhere(Map<String, Object?> record) =>
    Isolate.run(() => utf8.encode(jsonEncode(record)));

Future<SavedBoard?> _decodedElsewhere(List<int> bytes) =>
    Isolate.run(() => AnalysisBoardFiles._decoded(bytes));
