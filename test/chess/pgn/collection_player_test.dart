import 'dart:convert';

import 'package:chess_auto_prep/chess/pgn/collection_player.dart';
import 'package:chess_auto_prep/chess/pgn/game_order.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/reading_place.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

List<PgnHeader> game(String white, String black, {int? w, int? b}) => [
  PgnTag('White', white),
  PgnTag('Black', black),
  if (w != null) PgnTag('WhiteFideId', '$w'),
  if (b != null) PgnTag('BlackFideId', '$b'),
];

Side? sideOfPlayer(
  String player,
  List<PgnHeader> tags, [
  List<List<PgnHeader>> others = const [],
]) => PlayerSides(player, [tags, ...others]).of(tags);

void main() {
  group('at the edges', () {
    test('two games are enough to be a player\'s collection', () {
      expect(
        collectionPlayer([game('Me', 'Rival A'), game('Rival B', 'Me')]),
        'Me',
      );
    });

    test('an unknown or empty name is nobody', () {
      final unknown = [game('A', '?'), game('B', '?'), game('', 'C')];
      expect(collectionPlayer(unknown), isNull);
      expect(playerCounts(unknown).keys, ['A', 'B', 'C']);
      expect(sideOfPlayer('?', game('?', 'B')), isNull);
      expect(sideOfPlayer('', game('', 'B')), isNull);
    });

    test('a full name that matches one side is that side, though the other '
        'shares its surname', () {
      expect(
        sideOfPlayer(
          'Carlsen, Magnus',
          game('Carlsen, Henrik', 'Carlsen, Magnus'),
        ),
        Side.black,
      );
    });
  });

  test('a collection is a player\'s when four games in five have them', () {
    final carlsen = [
      for (var i = 0; i < 4; i++) game('Carlsen, Magnus', 'Rival $i'),
      game('Other', 'Else'),
    ];
    expect(collectionPlayer(carlsen), 'Carlsen, Magnus');
    expect(collectionPlayer(carlsen.take(1).toList()), isNull);
    final match = [
      game('Carlsen, Magnus', 'Nakamura, Hikaru'),
      game('Nakamura, Hikaru', 'carlsen, magnus'),
    ];
    expect(collectionPlayer(match), isNull, reason: 'two players qualify');
    expect(playerCounts(match), {'Carlsen, Magnus': 2, 'Nakamura, Hikaru': 2});
  });

  test('a player\'s side is found by the name, else by the surname', () {
    final tags = game('Carlsen, Magnus', 'Nakamura, Hikaru');
    expect(sideOfPlayer('carlsen, magnus', tags), Side.white);
    expect(sideOfPlayer('Nakamura', tags), Side.black);
    expect(sideOfPlayer('Ding', tags), isNull);
    expect(sideOfPlayer('Carlsen', game('Carlsen, M', 'Carlsen, H')), isNull);
    expect(sideOfPlayer('', tags), isNull);
  });

  test('a namesake with another given name is somebody else', () {
    const zsuzsa = 'Polgar, Zsuzsa';
    expect(sideOfPlayer(zsuzsa, game('Polgar, Judit', 'Short, N')), isNull);
    expect(sideOfPlayer(zsuzsa, game('Polgar,J', 'Short, N')), isNull);
    expect(sideOfPlayer(zsuzsa, game('Polgar,Zs', 'Short, N')), Side.white);
    expect(sideOfPlayer(zsuzsa, game('Polgar', 'Short, N')), Side.white);
    expect(sideOfPlayer(zsuzsa, game('Polgar,Z', 'Polgar,J')), Side.white);
    expect(
      sideOfPlayer('Polgar, Judit', game('Short, N', 'Polgar,J')),
      Side.black,
    );
    expect(
      sideOfPlayer('Polgar,J', game('Judit Polgar', 'Short, N')),
      Side.white,
    );
  });

  test('a given name one letter off is the same player, unless the file has '
      'somebody else of that surname', () {
    Side? side(
      String name,
      List<PgnHeader> tags, [
      List<List<PgnHeader>>? file,
    ]) => PlayerSides(name, file ?? [tags]).of(tags);
    const garry = 'Kasparov, Garry';
    final gary = game('Kasparov, Gary', 'Short, N');
    expect(side(garry, gary), Side.white);
    expect(side('Tal, Mikhail', game('Short, N', 'Tal, Mihail')), Side.black);
    expect(side('Polgar, Zsuzsa', game('Polgar, Zsofia', 'Short, N')), isNull);
    expect(side(garry, game('Kasparov, Sergey', 'Short, N')), isNull);
    expect(side(garry, game('Kasparova, Garry', 'Short, N')), isNull);
    // With a third of that name about, nobody can say whose slip it is.
    expect(
      side(garry, gary, [gary, game('Kasparov, Sergey', 'Short, N')]),
      isNull,
    );
    final both = game('Kasparov, Gary', garry);
    expect(side(garry, gary, [gary, both]), isNull);
    expect(side(garry, both, [gary, both]), Side.black);
  });

  test('a FIDE ID tells namesakes apart where the name cannot', () {
    final hers = [game('Polgar, Judit', 'Short, N', w: 700070)];
    Side? judit(List<PgnHeader> tags) =>
        sideOfPlayer('Polgar, Judit', tags, hers);
    expect(judit(game('Polgar,J', 'Short, N', w: 700070)), Side.white);
    expect(judit(game('Polgar,J', 'Short, N', w: 700088)), isNull);
    expect(judit(game('Polgar,J', 'Short, N')), Side.white);
    expect(judit(game('Polgar J (HUN)', 'Polgar,J', w: 700070)), Side.white);
  });

  test('the followed player is kept with the file\'s reading place', () {
    for (final perspective in const [
      FollowPlayer('Carlsen, Magnus'),
      FollowNobody(),
      FollowCollectionPlayer(),
    ]) {
      final place = ReadingPlace(
        game: 0,
        key: 'k',
        path: const NodePath.root(),
        sort: GameOrder.fileOrder,
        perspective: perspective,
      );
      expect(
        ReadingPlace.decode(jsonEncode(place.json))!.perspective,
        perspective,
      );
    }
  });
}
