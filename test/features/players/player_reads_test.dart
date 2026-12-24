// The saved games of the people stepped through: read once while their files
// stay as they were, read ahead of the person being opened, and read again
// when a file changed or was not there.
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/features/players/player_reads.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../../support/opponent_fixture.dart';
import '../../support/scripted_store.dart';
import '../../support/window_fixture.dart';

void main() {
  late WindowFixture w;
  late PlayerReads reads;

  void write(String name, String moves) {
    final games = gamesOfAlex([(1, moves)]);
    w.store.documents[DocumentRef('/$name.pgn')] = Opened(
      games,
      scriptedRevision(games),
    );
  }

  Player person(String file) => Player.create('Alex').edited({
    'pgn_files': ['/$file.pgn'],
  });

  setUp(() {
    w = WindowFixture();
    reads = PlayerReads(w.store, w.gamesCache);
    write('a', '1. e4 e5');
  });
  tearDown(() {
    reads.dispose();
    w.dispose();
  });

  test('someone read is not read again while their files stay as they '
      'were', () async {
    final first = await reads.read(person('a'));
    expect(first.corpus.games, hasLength(1));
    expect(await reads.read(person('a')), same(first));
    write('a', '1. d4 d5');
    final again = await reads.read(person('a'));
    expect(again, isNot(same(first)));
    expect(again.corpus.games.single.source.text, contains('1. d4'));
  });

  test('read ahead, they are there when opened', () async {
    await reads.readAhead(person('a'));
    int? counted;
    final read = await reads.read(person('a'), counted: (n) => counted = n);
    expect(read.corpus.games, hasLength(1));
    expect(counted, isNull, reason: 'nothing was built');
  });

  test('opened while they are being read ahead, they are read once', () async {
    final ahead = reads.readAhead(person('a'));
    int? counted;
    await reads.read(person('a'), counted: (n) => counted = n);
    await ahead;
    expect(counted, isNull);
  });

  test('those stepped past while others are being read are never '
      'read', () async {
    for (final name in ['b', 'c', 'd', 'e']) {
      write(name, '1. e4 e5');
    }
    var open = 'a';
    w.store.hold = true;
    final waiting = <Future<Object>>[];
    for (final name in ['a', 'b', 'c', 'd', 'e']) {
      open = name;
      waiting.add(
        reads
            .read(person(name), wanted: () => open == name)
            .then<Object>((read) => read, onError: (Object error) => error),
      );
    }
    await pumpEventQueue();
    w.store
      ..hold = false
      ..releaseAll();
    final read = await Future.wait(waiting);
    expect(read.sublist(2, 4), everyElement(isStateError));
    expect(read[4], isA<PlayerRead>());
    expect(w.store.opened.map((ref) => ref.path).toSet(), {
      '/a.pgn',
      '/b.pgn',
      '/e.pgn',
    });
  });

  test('a file that is missing is asked for each time', () async {
    final linked = person('a').edited({
      'pgn_files': ['/a.pgn', '/late.pgn'],
    });
    expect((await reads.read(linked)).notes, [
      'late.pgn is missing. Link the file again.',
    ]);
    write('late', '1. c4 e5');
    final read = await reads.read(linked);
    expect(read.notes, isEmpty);
    expect(read.corpus.games, hasLength(2));
  });

  test('one whose only file cannot be read fails when opened, not when read '
      'ahead', () async {
    await expectLater(reads.readAhead(person('gone')), completes);
    await expectLater(reads.read(person('gone')), throwsStateError);
  });

  test('only the last few are kept', () async {
    final first = await reads.read(person('a'));
    for (final (i, name) in ['b', 'c', 'd'].indexed) {
      write(name, '1. ${['b3', 'c3', 'd3'][i]} e5');
      await reads.read(person(name));
    }
    expect(await reads.read(person('a')), isNot(same(first)));
  });

  group('stepping through a group', () {
    late List<Player> field;

    setUp(() async {
      for (final (name, side) in [
        ('white', Side.white),
        ('black', Side.black),
        ('both', Side.white),
      ]) {
        final games =
            gamesOfAlex([(2, '1. e4 e5')], side: side) +
            (name == 'both'
                ? gamesOfAlex([(1, '1. d4 d5')], side: Side.black)
                : '');
        w.store.documents[DocumentRef('/$name.pgn')] = Opened(
          games,
          scriptedRevision(games),
        );
      }
      final directory = w.parts.players.directory;
      field = [
        for (final (i, name) in ['white', 'black', 'both'].indexed)
          Player.create('$i').edited({
            'aliases': ['Alex'],
            'pgn_files': ['/$name.pgn'],
          }),
      ];
      for (final player in field) {
        await directory.save(player);
      }
      await directory.saveGroup(
        field.fold(
          PlayerGroup({'id': 'open', 'name': 'Open'}),
          (group, player) => group.member(player.id),
        ),
      );
      directory.showGroup('open');
    });

    test('the colour asked for is kept past someone who has no games of '
        'it', () async {
      final analysis = w.parts.players.analysis;
      await analysis.select(field[0]);
      expect(analysis.side, Side.white);
      await analysis.select(field[1]);
      expect(analysis.side, Side.black);
      await analysis.select(field[2]);
      expect(analysis.side, Side.white);
      analysis.setSide(Side.black);
      await analysis.select(field[0]);
      expect(analysis.side, Side.white);
      await analysis.select(field[2]);
      expect(analysis.side, Side.black);
    });

    test('the next one is read once the one open is', () async {
      final read = <String>[];
      final analysis = w.parts.players.analysis;
      await analysis.select(field[0]);
      await pumpEventQueue();
      void heard() => read.add(analysis.status ?? '');
      analysis.addListener(heard);
      addTearDown(() => analysis.removeListener(heard));
      await analysis.select(field[1]);
      expect(read, isNot(contains(startsWith('Building openings'))));
      expect(analysis.corpus!.games, hasLength(2));
    });
  });
}
