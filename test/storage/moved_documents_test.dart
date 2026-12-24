// What names a file by absolute path still finds it once Documents has moved
// as a whole: settings, recent files, reading places, unsaved viewer edits,
// and the studies and games linked to players.
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/chess/pgn/game_order.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/reading_place.dart';
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/chess/training/training_options.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/moved_documents.dart';
import 'package:chess_auto_prep/storage/player_files.dart';
import 'package:chess_auto_prep/storage/recent_pgn_files.dart';
import 'package:chess_auto_prep/storage/saved_place.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/storage/viewer_drafts.dart';
import 'package:chess_auto_prep/storage/viewer_places.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

const _old = '/home/old/Documents';
const _windows = r'C:\Users\old\Documents';

void main() {
  late Directory root;
  late Directory documents;
  late Directory support;

  String at(String place) =>
      p.joinAll([documents.path, ...p.posix.split(place)]);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('moved-documents-');
    documents = Directory(p.join(root.path, 'Documents'));
    support = await Directory(p.join(root.path, 'Support')).create();
    for (final place in [
      'repertoires/KID/Main.pgn',
      'studies/Prep.pgn',
      'pgn_collections/Games.pgn',
    ]) {
      await File(at(place)).create(recursive: true);
    }
  });
  tearDown(() => root.delete(recursive: true));

  group('a stored path', () {
    test('is found at the same place below the present Documents', () {
      final moved = MovedDocuments(documents);
      for (final old in [
        '$_old/studies/Prep.pgn',
        '$_windows\\studies\\Prep.pgn',
        r'\\server\share\Documents\studies\Prep.pgn',
        'D:/Documents/studies/Prep.pgn',
        // A library's name further up is not the library.
        '/home/studies/Documents/studies/Prep.pgn',
      ]) {
        expect(moved.here(old), at('studies/Prep.pgn'), reason: old);
      }
      expect(moved.here('$_old/repertoires/KID'), at('repertoires/KID'));
      expect(moved.here(at('studies/Prep.pgn')), at('studies/Prep.pgn'));
    });

    test('is left alone when it is not', () {
      final moved = MovedDocuments(documents);
      final copy = File(p.join(root.path, 'Copy', 'studies', 'Prep.pgn'))
        ..createSync(recursive: true);
      for (final other in [
        copy.path,
        '$_old/studies/Gone.pgn',
        // A repertoire that is named studies is not the studies folder.
        '$_old/repertoires/studies/Prep.pgn',
        '$_old/pgn_collections/studies/Prep.pgn',
        '$_windows\\repertoires\\studies\\Prep.pgn',
        '$_old/Downloads/Prep.pgn',
        '$_old/studies/../studies/Prep.pgn',
        'studies/Prep.pgn',
        '',
        '/',
      ]) {
        expect(moved.here(other), isNull, reason: other);
        expect(moved.current(other), other);
      }
    });
  });

  test('settings: the last place, the trainer’s repertoire and pauses, and '
      'layouts', () async {
    const chapter = '$_old/repertoires/KID/Main.pgn';
    final file = File(p.join(support.path, 'settings.json'))
      ..writeAsStringSync(
        Settings(
          lastPlace: const SavedPlace(mode: 'builder', path: chapter, game: 3),
          training: TrainingOptions(
            repertoirePath: '$_old/repertoires/KID',
            pausedScopes: {
              '$_old/repertoires/KID',
              jsonEncode([chapter, 'Classical']),
              '$_old/repertoires/Gone',
              '[not json',
            },
          ),
          workspaceLayouts: {
            jsonEncode(['builder', chapter]): 'old',
            jsonEncode(['study', '$_old/studies/Prep.pgn']): 'older',
            jsonEncode(['study', at('studies/Prep.pgn')]): 'present',
            jsonEncode(['builder', null]): 'none',
          },
        ).toJson(),
      );
    final before = file.readAsStringSync();
    final store = SettingsStore(support: support, documents: documents);
    await store.load();
    final here = at('repertoires/KID/Main.pgn');
    expect(
      store.value.lastPlace,
      SavedPlace(mode: 'builder', path: here, game: 3),
    );
    expect(store.value.training.repertoirePath, at('repertoires/KID'));
    expect(store.value.training.pausedScopes, {
      at('repertoires/KID'),
      jsonEncode([here, 'Classical']),
      '$_old/repertoires/Gone',
      '[not json',
    });
    expect(store.value.workspaceLayouts, {
      jsonEncode(['builder', here]): 'old',
      jsonEncode(['study', at('studies/Prep.pgn')]): 'present',
      jsonEncode(['builder', null]): 'none',
    });
    expect(file.readAsStringSync(), before, reason: 'a read writes nothing');

    await store.update(store.value.copyWith(figurines: true));
    final again = SettingsStore(support: support);
    await again.load();
    expect(again.value, store.value, reason: 'the next change keeps them');
  });

  test('recent files are offered where they are now, once', () async {
    SharedPreferences.setMockInitialValues({
      recentPgnFilesKey: [
        at('studies/Prep.pgn'),
        '$_windows\\pgn_collections\\Games.pgn',
        '$_old/studies/Prep.pgn',
        '$_old/studies/Gone.pgn',
        // A repertoire that is named studies is not the studies folder.
        '$_old/repertoires/studies/Prep.pgn',
        '$_old/pgn_collections/studies/Prep.pgn',
        '$_windows\\repertoires\\studies\\Prep.pgn',
      ],
    });
    final read = await PreferencesRecentFiles(documents: documents).load();
    expect((read as RecentFilesListed).paths, [
      at('studies/Prep.pgn'),
      at('pgn_collections/Games.pgn'),
    ]);
  });

  test('a file opens at the place it was read to before the move', () async {
    ReadingPlace place(int game) => ReadingPlace(
      game: game,
      key: 'k',
      path: NodePath.of(const [0, 0]),
      sort: GameOrder.values.first,
    );
    SharedPreferences.setMockInitialValues({
      'pgn_viewer.session:$_old/pgn_collections/Games.pgn': jsonEncode(
        place(7).json,
      ),
    });
    final places = PreferencesViewerPlaces(documents: documents);
    final games = at('pgn_collections/Games.pgn');
    expect((await places.load(games))?.game, 7);
    expect(await places.load(at('studies/Prep.pgn')), isNull);
    await places.save(games, place(9));
    expect((await places.load(games))?.game, 9);
  });

  group('unsaved viewer edits', () {
    const text = '1. e4 {“a” \\ \n} *';
    ViewerDraft draft(String path) => ViewerDraft(
      path: path,
      game: 2,
      revision: Revision('a' * 64),
      text: text,
    );

    for (final old in [
      '$_old/pgn_collections/Games.pgn',
      '$_windows\\pgn_collections\\Games.pgn',
    ]) {
      test('kept under $old are found, and dropped for good', () async {
        await ViewerDraftFiles(support).keep(draft(old));
        final drafts = ViewerDraftFiles(support, documents: documents);
        final games = at('pgn_collections/Games.pgn');
        final found = await drafts.find(games);
        expect(found?.matches(draft(games)), isTrue);
        await drafts.drop(found!);
        expect(await drafts.find(games), isNull);
        expect(
          Directory(p.join(support.path, 'viewer-drafts')).listSync(),
          isEmpty,
        );
      });
    }

    test('of another file, or that cannot be read, stay as they are', () async {
      final store = ViewerDraftFiles(support);
      await store.keep(draft('$_old/pgn_collections/Games.pgn'));
      final folder = Directory(p.join(support.path, 'viewer-drafts'));
      File(p.join(folder.path, 'broken.json')).writeAsStringSync('{"vers');
      final before = {for (final file in folder.listSync()) file.path};
      final drafts = ViewerDraftFiles(support, documents: documents);
      expect(await drafts.find(at('studies/Prep.pgn')), isNull);
      expect({for (final file in folder.listSync()) file.path}, before);
    });
  });

  group('the files linked to players', () {
    late PlayerFiles files;
    late File people;
    const person = {
      'id': 'one',
      'name': 'One',
      'prep_file': '$_old/studies/Prep.pgn',
      'studies': [
        {'path': '$_windows\\repertoires\\KID\\Main.pgn', 'later': 1},
        'odd',
      ],
      'pgn_files': ['$_old/pgn_collections/Games.pgn', '$_old/Gone.pgn', 3],
      'master_games': {
        'file': '$_old/pgn_collections/Games.pgn',
        'players': [
          {'name': 'One,O'},
        ],
      },
    };
    const other = {
      'id': 'two',
      'name': 'Two',
      'prep_file': '$_old/studies/Prep.pgn',
    };

    setUp(() async {
      final folder = Directory(p.join(documents.path, 'opponents'));
      files = PlayerFiles(folder, documents: documents);
      people = File(p.join(folder.path, 'people.json'));
      await Directory(
        p.join(folder.path, 'tournaments'),
      ).create(recursive: true);
      people.writeAsStringSync(
        jsonEncode({
          'format': 'chess-auto-prep/people@1',
          'people': [person, other],
        }),
      );
      File(p.join(folder.path, 'tournaments', 'g.json')).writeAsStringSync(
        jsonEncode({
          'format': 'chess-auto-prep/tournament@1',
          'id': 'g',
          'name': 'Group',
          'study': '$_old/studies/Prep.pgn',
          'entries': <Object>[],
        }),
      );
    });

    test('are read where they are now', () async {
      final read = await files.read();
      final one = read.players.first;
      expect(one.text('prep_file'), at('studies/Prep.pgn'));
      expect(one.studies.single.path, at('repertoires/KID/Main.pgn'));
      expect(one.fields['studies'], [
        {'path': at('repertoires/KID/Main.pgn'), 'later': 1},
        'odd',
      ]);
      expect(one.fields['pgn_files'], [
        at('pgn_collections/Games.pgn'),
        '$_old/Gone.pgn',
        3,
      ]);
      expect(one.fields['master_games'], {
        'file': at('pgn_collections/Games.pgn'),
        'players': [
          {'name': 'One,O'},
        ],
      });
      expect(read.groups.single.study, at('studies/Prep.pgn'));
    });

    test('an edit writes them so and leaves other players’ rows', () async {
      final read = await files.read();
      final one = read.players.first;
      await files.savePlayer(one.edited({'notes': 'n'}), expected: one);
      final rows =
          (jsonDecode(people.readAsStringSync()) as Map)['people'] as List;
      expect((rows.first as Map)['prep_file'], at('studies/Prep.pgn'));
      expect(rows.last, other);
      final group = read.groups.single;
      await files.saveGroup(group.edited({'name': 'New'}), expected: group);
      final saved = (await files.read()).groups.single;
      expect((saved.name, saved.study), ('New', at('studies/Prep.pgn')));
      await files.removeGroup(saved);
      await files.removePlayer((await files.read()).players.first);
      expect((await files.read()).players.single.id, 'two');
    });

    test('a player changed elsewhere is still refused', () async {
      final one = (await files.read()).players.first;
      people.writeAsStringSync(
        people.readAsStringSync().replaceAll('"One"', '"Uno"'),
      );
      await expectLater(
        files.savePlayer(one.edited({'notes': 'n'}), expected: one),
        throwsA(isA<PlayerConflict>()),
      );
      expect(Player(person).name, 'One');
    });
  });
}
