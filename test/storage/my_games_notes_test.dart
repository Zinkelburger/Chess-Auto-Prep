import 'dart:io';

import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/storage/my_games_notes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late Directory support;

  setUp(() {
    root = Directory.systemTemp.createTempSync('my_games_notes');
    support = Directory(p.join(root.path, 'support'))..createSync();
  });
  tearDown(() => root.deleteSync(recursive: true));

  MyGamesNotesFile notesIn(String documents) => MyGamesNotesFile(
    p.join(root.path, documents, 'games_library'),
    support: support,
    documents: p.join(root.path, documents),
  );

  test('what is noted is there the next time, and goes with Documents to '
      'another place', () async {
    final weekend = p.join(root.path, 'Docs', 'otb', 'weekend.pgn');
    final elsewhere = p.join(root.path, 'usb', 'club.pgn');
    final when = DateTime(2026, 8, 1, 12);
    await notesIn('Docs').update(
      (notes) => notes
          .completed('lichess_me.pgn', {GameSpeed.rapid}, when)
          .copyWith(
            names: ['Vexler, Ada'],
            files: {
              weekend: {'a', 'b'},
              elsewhere: const {},
            },
            fresh: {'b'},
          ),
    );
    Directory(p.join(root.path, 'Docs')).renameSync(p.join(root.path, 'New'));
    final notes = await notesIn('New').read();
    expect(notes.complete, {
      'lichess_me.pgn': {GameSpeed.rapid: when},
    });
    expect(notes.names, ['Vexler, Ada']);
    expect(notes.files, {
      p.join(root.path, 'New', 'otb', 'weekend.pgn'): {'a', 'b'},
      elsewhere: const <String>{},
    });
    expect(notes.fresh, {'b'});
  });

  test('a file that is not notes is moved aside, and the next write starts '
      'again', () async {
    final file = File(
      p.join(root.path, 'Docs', 'games_library', 'my_games.json'),
    )..createSync(recursive: true);
    file.writeAsStringSync('{"format": "somebody else');
    final store = notesIn('Docs');
    expect((await store.read()).files, isEmpty);
    expect(file.existsSync(), isFalse);
    final kept = [
      for (final entity in support.listSync(recursive: true))
        if (entity is File) entity.readAsStringSync(),
    ];
    expect(kept, contains('{"format": "somebody else'));
    await store.update((notes) => notes.copyWith(names: ['Me']));
    expect((await notesIn('Docs').read()).names, ['Me']);
  });
}
