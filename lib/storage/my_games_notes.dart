import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../chess/tactics/time_class.dart';
import '../diagnostics/log.dart';
import 'atomic_write.dart';
import 'file_lock.dart';
import 'recovery_files.dart';
import 'recovery_quarantine.dart';

/// What the app knows of the user's own games besides the games: up to when
/// each download has them all, the user's PGN files, and which came last.
final class MyGamesNotes {
  const MyGamesNotes({
    this.complete = const {},
    this.files = const {},
    this.fresh = const {},
  });

  /// For each file of downloaded games, by its name, and each time control:
  /// when the last download that left nothing out began. Everything played
  /// up to then is in the file, so the next one asks from there.
  final Map<String, Map<GameSpeed, DateTime>> complete;

  /// The user's PGN files by path, each with the ids of the games of theirs
  /// it was last seen to hold.
  final Map<String, Set<String>> files;

  /// The ids of the games that came the last time any did.
  final Set<String> fresh;

  MyGamesNotes copyWith({
    Map<String, Map<GameSpeed, DateTime>>? complete,
    Map<String, Set<String>>? files,
    Set<String>? fresh,
  }) => MyGamesNotes(
    complete: complete ?? this.complete,
    files: files ?? this.files,
    fresh: fresh ?? this.fresh,
  );

  /// These notes with everything of [speeds] in [file] up to [when].
  MyGamesNotes completed(
    String file,
    Iterable<GameSpeed> speeds,
    DateTime when,
  ) => copyWith(
    complete: {
      ...complete,
      file: {...?complete[file], for (final speed in speeds) speed: when},
    },
  );
}

abstract interface class MyGamesNotesStore {
  Future<MyGamesNotes> read();

  /// Writes [change] of what is kept now, and answers the notes as they
  /// then are; or null when they could not be written.
  Future<MyGamesNotes?> update(MyGamesNotes Function(MyGamesNotes) change);
}

/// Notes for as long as the app runs.
final class MemoryMyGamesNotes implements MyGamesNotesStore {
  MyGamesNotes notes = const MyGamesNotes();

  @override
  Future<MyGamesNotes> read() async => notes;

  @override
  Future<MyGamesNotes?> update(
    MyGamesNotes Function(MyGamesNotes) change,
  ) async => notes = change(notes);
}

/// Keeps [MyGamesNotes] in `my_games.json` beside the downloads, where they
/// go with the games to another computer. Losing it costs a longer download
/// and picking the PGN files again, so one that cannot be read is moved
/// aside and starts empty.
final class MyGamesNotesFile implements MyGamesNotesStore {
  MyGamesNotesFile(this.folder, {required this.support, this.documents});

  final String folder;

  /// Where an unreadable file is moved aside.
  final Directory support;

  /// The Documents folder: a file below it is kept by its place there, so
  /// it is found again when Documents moves.
  final String? documents;

  static const _format = 'chess-auto-prep/my-games@1';

  File get _file => File(p.join(folder, 'my_games.json'));

  /// What can be shown now: nothing, while the disk will not read the file.
  @override
  Future<MyGamesNotes> read() async {
    try {
      return await _kept() ?? const MyGamesNotes();
    } on Object catch (error) {
      log.w('read the notes on your games', error);
      return const MyGamesNotes();
    }
  }

  @override
  Future<MyGamesNotes?> update(
    MyGamesNotes Function(MyGamesNotes) change,
  ) async {
    try {
      await Directory(folder).create(recursive: true);
      return await withDirectoryLock(Directory(folder), () async {
        final kept = await _kept();
        if (kept == null) return null;
        final next = change(kept);
        await discardLeftoverStage(_file.path);
        await replaceFile(_file.path, utf8.encode(_encoded(next)));
        return next;
      });
    } on Object catch (error) {
      log.w('keep the notes on your games', error);
      return null;
    }
  }

  /// The notes in the file: empty when there is none, or once one that is not
  /// notes is moved aside. Null while that one is still there, and throws when
  /// the disk will not read the file now: neither may be written over.
  Future<MyGamesNotes?> _kept() async {
    final file = _file;
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } on PathNotFoundException {
      return const MyGamesNotes();
    }
    try {
      return _decoded(utf8.decode(bytes));
    } on Object catch (error) {
      // Read whole, so reading it again would say the same.
      final aside = await quarantine(support, file, error);
      return aside ? const MyGamesNotes() : null;
    }
  }

  String _encoded(MyGamesNotes notes) =>
      const JsonEncoder.withIndent('  ').convert({
        'format': _format,
        'complete': {
          for (final MapEntry(:key, :value) in notes.complete.entries)
            key: {
              for (final MapEntry(key: speed, value: until) in value.entries)
                speed.name: until.millisecondsSinceEpoch,
            },
        },
        'files': [
          for (final MapEntry(:key, :value) in notes.files.entries)
            {'path': _stored(key), 'games': value.toList()},
        ],
        'new': notes.fresh.toList(),
      });

  MyGamesNotes _decoded(String text) {
    final json = jsonDecode(text);
    if (json is! Map) throw const FormatException('not an object');
    if (json['format'] case final format? when format != _format) {
      throw FormatException('unknown format $format');
    }
    return MyGamesNotes(
      complete: switch (json['complete']) {
        final Map<String, Object?> files => {
          for (final MapEntry(:key, :value) in files.entries)
            if (value is Map<String, Object?>)
              key: {
                for (final speed in GameSpeed.values)
                  if (value[speed.name] case final int ms)
                    speed: DateTime.fromMillisecondsSinceEpoch(ms),
              },
        },
        _ => const {},
      },
      files: {
        if (json['files'] case final List<Object?> files)
          for (final file in files)
            if (file is Map && file['path'] is String)
              _present(file['path'] as String): _texts(file['games']).toSet(),
      },
      fresh: _texts(json['new']).toSet(),
    );
  }

  static List<String> _texts(Object? value) => [
    if (value is List) ...value.whereType<String>(),
  ];

  /// [path] below Documents by its place there, with `/` between folders on
  /// every system; any other path as it is.
  String _stored(String path) {
    final root = documents;
    return root == null || !p.isWithin(root, path)
        ? path
        : p.split(p.relative(path, from: root)).join('/');
  }

  String _present(String stored) {
    final root = documents;
    return root == null || p.isAbsolute(stored)
        ? stored
        : p.joinAll([root, ...stored.split('/')]);
  }
}
