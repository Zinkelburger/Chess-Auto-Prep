// The player's corpus as the positions table reads it: how a position
// scores, how often each move was played from it, how deep positions are
// listed, and which games are not read at all. (Identity, duplicates,
// repetition and set-up positions are in player_analysis_test.dart.)
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/features/players/player_games.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/master_players.dart' show MasterName;
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

const _file = DocumentRef('/games.pgn');

PlayerGame _game(int index, String tags, String moves) => PlayerGame(
  file: _file,
  index: index,
  text: '[Round "$index"]\n$tags\n$moves',
);

/// A game between [white] and [black], each a name and the FIDE ID beside it.
PlayerGame _numbered(
  int index,
  (String, int?) white,
  (String, int?) black, {
  DocumentRef file = _file,
}) => PlayerGame(
  file: file,
  index: index,
  text: [
    '[Round "$index"]',
    '[White "${white.$1}"]',
    '[Black "${black.$1}"]',
    '[Result "1-0"]',
    if (white.$2 case final id?) '[WhiteFideId "$id"]',
    if (black.$2 case final id?) '[BlackFideId "$id"]',
    '',
    '1. e4 1-0',
  ].join('\n'),
);

void main() {
  group('where the games carry FIDE IDs, they say which side is theirs', () {
    const master = DocumentRef('/master games/Magnus.pgn');
    PlayerIds idsOf(List<MasterName> chosen, {int? own}) => PlayerIds.of(
      Player.create('Magnus Carlsen').edited({
        'fide_id': ?own,
        'master_games': {
          'file': master.path,
          'players': [
            for (final (:name, :fide) in chosen)
              {'name': name, 'fide_id': ?fide},
          ],
        },
      }),
    );
    List<Side> sides(
      PlayerIds ids,
      List<PlayerGame> games, {
      Set<String> names = const {'magnus carlsen'},
    }) => [
      for (final game in buildPlayerCorpus(names, games, ids: ids).games)
        game.side,
    ];

    test('one game with the ID under another name moves no other', () {
      final ids = idsOf([
        (name: 'Carlsen,M', fide: 1503014),
        (name: 'Caruana,F', fide: 1503014),
      ]);
      expect(
        sides(ids, [
          _numbered(0, ('Caruana,F', 2020009), ('Carlsen,M', 1503014)),
          _numbered(1, ('Carlsen,M', 1503014), ('Caruana,F', 2020009)),
          // The game with the wrong ID itself: the name tells.
          _numbered(2, ('Caruana,F', 1503014), ('Carlsen,M', 1503014)),
        ]),
        [Side.black, Side.white, Side.black],
      );
    });

    test('a namesake with another ID, or with none in another file, is not '
        'them', () {
      final ids = idsOf([(name: 'Wang,Y', fide: 1)]);
      final corpus = buildPlayerCorpus(
        {'yue wang'},
        [
          _numbered(0, ('Wang,Y', 1), ('Bob', null), file: master),
          _numbered(1, ('Wang,Y', 2), ('Bob', null)),
          _numbered(2, ('Wang,Y', null), ('Bob', null)),
        ],
        ids: ids,
      );
      expect(corpus.games.map((game) => game.source.index), [0]);
      expect(corpus.unmatched, 2);
    });

    test('someone chosen without an ID is them in the master games only', () {
      final ids = idsOf([(name: 'Carlsen,M', fide: null)]);
      expect(
        sides(ids, [
          _numbered(0, ('Bob', null), ('Carlsen,M', null), file: master),
          _numbered(1, ('Bob', null), ('Carlsen,M', null)),
          _numbered(2, ('Magnus Carlsen', null), ('Bob', null)),
        ]),
        [Side.black, Side.white],
      );
    });

    test('the ID in their record counts in every file, and 0 is none', () {
      expect(
        sides(idsOf(const [], own: 1503014), [
          _numbered(0, ('M. C.', 1503014), ('Bob', 0)),
          _numbered(1, ('Bob', 5), ('Magnus Carlsen', 0)),
        ]),
        [Side.white, Side.black],
      );
      expect(
        PlayerIds.of(Player.create('A').edited({'fide_id': 0})).fide,
        isEmpty,
      );
    });
  });

  group('whose games a file has', () {
    PlayerCorpus read(String name, List<(String, String)> players) =>
        buildPlayerCorpus(
          {name.toLowerCase()},
          [
            for (final (i, (white, black)) in players.indexed)
              _numbered(i, (white, null), (black, null)),
          ],
        );

    test('a name is the same with the surname first or last', () {
      final corpus = read('Oskar Lindqvist', [
        ('Lindqvist, Oskar', 'Bob'),
        ('Bob', 'OSKAR LINDQVIST'),
        ('Lindqvist, Olga', 'Bob'),
      ]);
      expect(corpus.games.map((g) => g.side), [Side.white, Side.black]);
      expect(corpus.unmatched, 1);
    });

    test('an initial is them only in a file that is their collection', () {
      final others = [for (var i = 0; i < 4; i++) ('Eve $i', 'Bob')];
      expect(
        read('Oskar Lindqvist', [
          for (final (_, them) in others) ('Lindqvist,O', them),
          ('Lindqvist, Oskar', 'Bob'),
        ]).games,
        hasLength(5),
      );
      expect(
        read('Oskar Lindqvist', [('Lindqvist,O', 'Bob'), ...others]).games,
        isEmpty,
      );
    });

    test('a file of one player\'s games is theirs under a name of its own, '
        'and not when somebody in it has their name', () {
      final mine = [for (var i = 0; i < 5; i++) ('kingside99', 'Eve $i')];
      expect(read('Oskar Lindqvist', mine).games, hasLength(5));
      expect(
        read('Oskar Lindqvist', [
          ...mine,
          ('Bob', 'Lindqvist, Oskar'),
        ]).games.map((g) => g.side),
        [Side.black],
      );
      // Too few games to say so.
      expect(read('Oskar Lindqvist', mine.sublist(1)).games, isEmpty);
    });
  });

  group('games that name nobody of theirs', () {
    const club = DocumentRef('/club.pgn');
    PlayerCorpus read(String name, List<PlayerGame> games) =>
        buildPlayerCorpus({name.toLowerCase()}, games);

    test('name who is in them, whoever could be the player first, then the '
        'most frequent', () {
      final corpus = read('Jane Doe', [
        for (var i = 0; i < 3; i++)
          _numbered(i, ('Eve', null), ('Cy $i', null), file: club),
        _numbered(3, ('Doe, Janie', null), ('Bob', null), file: club),
      ]);
      expect(corpus.games, isEmpty);
      expect(corpus.strangers.files, [club.path]);
      expect(corpus.strangers.names.take(2), [('Doe, Janie', 1), ('Eve', 3)]);
    });

    test('ask nothing of a file that names them once', () {
      final corpus = read('Jane Doe', [
        _numbered(0, ('Eve', null), ('Bob', null), file: club),
        _numbered(1, ('Jane Doe', null), ('Bob', null), file: club),
        _numbered(2, ('Kim', null), ('Lee', null)),
      ]);
      expect(corpus.unmatched, 2);
      expect(corpus.strangers.files, [_file.path]);
      expect(corpus.strangers.names.map((n) => n.$1), ['Kim', 'Lee']);
    });

    test('leave out a side whose FIDE ID is another’s', () {
      final corpus = buildPlayerCorpus(
        {'jane doe'},
        [
          for (var i = 0; i < 2; i++)
            _numbered(i, ('Eve', 1503014), ('Bob', null), file: club),
        ],
        ids: PlayerIds.of(Player.create('Jane Doe').edited({'fide_id': 77})),
      );
      expect(corpus.strangers.names.map((n) => n.$1), ['Bob']);
    });
  });

  test('a line in less room keeps its opening and its end', () {
    final at = PlayerPosition(
      fen: Fen.initial,
      side: Side.white,
      line: const ['e4', 'c5', 'Nf3', 'd6', 'd4', 'cxd4', 'Nxd4'],
      ply: 7,
    );
    expect(at.shortLabels, [
      '1.e4 c5 2.Nf3 d6 3.d4 cxd4 4.Nxd4',
      '1.e4 c5 2.Nf3 … 3.d4 cxd4 4.Nxd4',
      '1.e4 c5 2.Nf3 … 3...cxd4 4.Nxd4',
      '1.e4 c5 2.Nf3 … 4.Nxd4',
      '1.e4 … 2.Nf3 d6 3.d4 cxd4 4.Nxd4',
      '1.e4 … 2...d6 3.d4 cxd4 4.Nxd4',
      '1.e4 … 3.d4 cxd4 4.Nxd4',
      '1.e4 … 3...cxd4 4.Nxd4',
      '1.e4 … 4.Nxd4',
    ]);
  });

  test('the newest games come first, and those of one day stay in order', () {
    PlayerGame on(int index, String date) => _game(
      index,
      '[White "Alex"]\n[Black "Bob"]\n[Date "$date"]\n[Result "1-0"]\n',
      '1. e4 1-0',
    );
    final corpus = buildPlayerCorpus(
      {'alex'},
      [
        on(0, '????.??.??'),
        on(1, '2025.??.??'),
        on(2, '2026.03.01'),
        on(3, '2026.03.01'),
        on(4, '2026.11.30'),
        on(5, '2025.01.02'),
      ],
    );
    expect(corpus.games.map((g) => g.source.index), [4, 2, 3, 5, 1, 0]);
  });

  test('a position scores wins and losses alike, so one of each is half', () {
    final corpus = buildPlayerCorpus(
      {'alex'},
      [
        _game(
          0,
          '[White "Alex"]\n[Black "Bob"]\n[Result "1-0"]\n',
          '1. e4 1-0',
        ),
        _game(1, '[White "Alex"]\n[Black "Cy"]\n[Result "0-1"]\n', '1. e4 0-1'),
      ],
    );
    final start = corpus.positions.firstWhere((p) => p.ply == 0);
    expect(start.wins, 1);
    expect(start.losses, 1);
    expect(start.score, 0.5);
  });

  test('each move from a position is counted once per game that played it', () {
    final corpus = buildPlayerCorpus(
      {'alex'},
      [
        for (final (i, first) in ['e4', 'e4', 'e4', 'd4'].indexed)
          _game(
            i,
            '[White "Alex"]\n[Black "Bob"]\n[Result "*"]\n',
            '1. $first *',
          ),
      ],
    );
    final start = corpus.positions.firstWhere((p) => p.ply == 0);
    expect(start.count, 4);
    expect(start.moves, {'e2e4': 3, 'd2d4': 1});
  });

  test('positions are listed to the twentieth move of each side and no '
      'further', () {
    // 44 plies, every position new.
    final corpus = buildPlayerCorpus(
      {'alex'},
      [
        _game(
          0,
          '[White "Alex"]\n[Black "Bob"]\n[Result "*"]\n',
          '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 '
              '7. Bb3 d6 8. c3 O-O 9. h3 Nb8 10. d4 Nbd7 11. Nbd2 Bb7 '
              '12. Bc2 Re8 13. Nf1 Bf8 14. Ng3 g6 15. a4 c5 16. d5 c4 '
              '17. Bg5 h6 18. Be3 Nc5 19. Qd2 h5 20. Bg5 Be7 21. Ra3 Nh7 '
              '22. Bxe7 Qxe7 *',
        ),
      ],
    );
    expect(corpus.unread, 0);
    final plies = corpus.positions.map((p) => p.ply).toList()..sort();
    expect(plies, [for (var ply = 0; ply <= 40; ply++) ply]);
  });

  test('a game of another variant, or one with no moves, is not read', () {
    final corpus = buildPlayerCorpus(
      {'alex'},
      [
        _game(
          0,
          '[White "Alex"]\n[Black "Bob"]\n[Variant "Chess960"]\n',
          '1. e4 e5 *',
        ),
        _game(1, '[White "Alex"]\n[Black "Bob"]\n[Result "1-0"]\n', '1-0'),
        _game(2, '[White "Alex"]\n[Black "Bob"]\n', '1. d4 *'),
      ],
    );
    expect(corpus.unread, 2);
    expect(corpus.games.map((g) => g.source.index), [2]);
    expect(corpus.games.single.side, Side.white);
  });
}
