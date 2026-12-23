// A file too large for every game of it to be read, through the write path
// on a real disk: notes and moves go into a few games of it, and after each
// save, undo and redo every other byte of the file is as it was.
import 'dart:io';

import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../storage/store_fixture.dart';

/// Every fixture file's games, as they are written, until the file is longer
/// than one whose games are all read.
String _collection() {
  final files = [
    for (final file in Directory(
      p.join('test', 'fixtures', 'pgn'),
    ).listSync().whereType<File>())
      file.path,
  ]..sort();
  final games = [
    for (final path in files)
      for (final game in splitChapterText(File(path).readAsStringSync()).games)
        '${game.text.trimRight()}\n\n',
  ].join();
  return games * (readEveryGameUpTo ~/ games.length + 1);
}

void main() {
  test('a very large file keeps every byte outside the game edited, through '
      'saves, undo and redo', () async {
    final files = await StoreFixture.create();
    final chapter = ChapterRef(
      repertoire: 'Games',
      name: 'All',
      path: files.ref('pgn_collections/All.pgn').path,
    );
    final text = _collection();
    expect(text.length, greaterThan(readEveryGameUpTo));
    await files.put(chapter, text);
    final saver = DocumentSaver(files.store, delay: Duration.zero);
    final session = DocumentSession(files.store, saver);
    addTearDown(() async {
      session.dispose();
      saver.dispose();
      await files.dispose();
    });
    String onDisk() => File(chapter.path).readAsStringSync();
    Future<void> settled() async {
      for (var i = 0; i < 3000; i++) {
        if (saver.state is! Saving && saver.state is! Unsaved) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(saver.state, isA<Saved>());
    }

    await session.open(chapter, game: 0);
    final count = session.chapter!.lines.length;
    final versions = [onDisk()];
    var was = splitChapterText(versions.last).games;
    expect(was, hasLength(count));
    for (var step = 0; step < 7; step++) {
      // The first and the last game, and places all through the file.
      final game = step * (count - 1) ~/ 6;
      session.showGame(game);
      if (!session.chapter!.lines[game].isWhole) continue;
      session.cursor.toEnd();
      final at = step.isEven ? session.cursor.value : const NodePath.root();
      expect(session.setComment(at, 'Note $step é ♞'), isTrue);
      await settled();
      final now = onDisk();
      final games = splitChapterText(now).games;
      expect(games, hasLength(count), reason: 'step $step');
      final changed = [
        for (var i = 0; i < count; i++)
          if (games[i].text != was[i].text) i,
      ];
      expect(changed, [game], reason: 'step $step of $count games');
      expect(games[game].text, contains('Note $step é ♞'));
      versions.add(now);
      was = games;
    }
    expect(versions.length, greaterThan(4), reason: 'too few games took one');

    // Compared as a whole and said by number: a difference of eight million
    // characters is no message to read.
    void holds(int version, String step) => expect(
      onDisk() == versions[version],
      isTrue,
      reason: '$step to version $version',
    );
    for (var version = versions.length - 2; version >= 0; version--) {
      await session.undo();
      await settled();
      holds(version, 'undo');
    }
    for (var version = 1; version < versions.length; version++) {
      await session.redo();
      await settled();
      holds(version, 'redo');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
