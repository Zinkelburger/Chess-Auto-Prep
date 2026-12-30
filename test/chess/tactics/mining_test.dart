import 'dart:convert';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart' show winningChances;
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edit.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:chess_auto_prep/chess/tactics/analyzed_games.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/chess/tactics/mined_set.dart';
import 'package:chess_auto_prep/chess/tactics/mining.dart';
import 'package:chess_auto_prep/chess/tactics/mistake_counts.dart';
import 'package:chess_auto_prep/chess/tactics/own_side.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../../support/my_games_fixture.dart';
import '../../support/tactics_fixture.dart';

void main() {
  group('a move is judged by the winning chance it gave away', () {
    test('0.1, 0.2 and 0.3 are the lines between the three marks', () {
      MistakeKind? from(int cp) => judge(const Verdict(), Verdict(cp: cp));
      expect(from(54), isNull);
      expect(from(55), MistakeKind.inaccuracy);
      expect(from(110), MistakeKind.inaccuracy);
      expect(from(111), MistakeKind.mistake);
      expect(from(168), MistakeKind.mistake);
      expect(from(169), MistakeKind.blunder);
    });

    test('a forced mate let go is a mistake however much is left, as the '
        'review marks it', () {
      MistakeKind? left(int cp) =>
          judge(const Verdict(mate: 4), Verdict(cp: -cp));
      expect(left(600), MistakeKind.blunder);
      expect(left(750), MistakeKind.mistake);
      expect(left(1200), MistakeKind.inaccuracy);
      expect(judge(const Verdict(mate: 4), const Verdict(mate: -6)), isNull);
    });

    test('Lichess\'s curve, held within 1000 centipawns', () {
      expect(winningChances(0), 0);
      expect(winningChances(100), closeTo(0.1821, 1e-3));
      expect(winningChances(1000), winningChances(5000));
      expect(winningChances(-300), closeTo(-winningChances(300), 1e-12));
    });

    test('the score after the move is the opponent\'s, turned round', () {
      // Level, then the opponent is a pawn up: a mistake from 0 to -1.
      expect(
        judge(const Verdict(), const Verdict(cp: 100)),
        MistakeKind.inaccuracy,
      );
      expect(
        judge(const Verdict(), const Verdict(cp: 150)),
        MistakeKind.mistake,
      );
      // Allowing mate in one from a level position.
      expect(
        judge(const Verdict(), const Verdict(mate: 1)),
        MistakeKind.blunder,
      );
      // Eight pawns up to fifteen pawns up gives nothing away.
      expect(judge(const Verdict(cp: 800), const Verdict(cp: -1500)), isNull);
    });

    test('scores are written in the note in its stored format', () {
      expect(evalText(const Verdict(cp: 63)), '+0.6');
      expect(evalText(const Verdict(cp: 63), negate: true), '-0.6');
      expect(evalText(const Verdict()), '+0.0');
      expect(evalText(const Verdict(mate: 3)), '#3');
      expect(evalText(const Verdict(mate: 1), negate: true), '#-1');
    });
  });

  group('the line a puzzle asks for', () {
    test('a quiet first move is the whole puzzle', () {
      expect(trainableLine(['a6', 'a4', 'Rb8', 'Bg2']), ['a6']);
    });

    test('forcing moves go on, up to five of the solver\'s', () {
      expect(trainableLine(['Rxe8+', 'Kh7', 'Qg8+', 'Kg6', 'h4']), [
        'Rxe8+',
        'Kh7',
        'Qg8+',
      ]);
      final checks = [for (var i = 0; i < 20; i++) i.isEven ? 'Qh$i+' : 'Kg$i'];
      expect(trainableLine(checks), hasLength(9));
    });

    test('moves are numbered from the position', () {
      const black = Fen('8/8/8/8/8/8/8/k6K b - - 0 8');
      expect(numberedSan(black, ['a6', 'a4', 'Rb8']), '8... a6 9. a4 Rb8');
      expect(numberedSan(Fen.initial, ['e4', 'e5', 'Nf3']), '1. e4 e5 2. Nf3');
    });
  });

  group('mining a game', () {
    final read = readGame(scholarsMate);
    final tree = read.tree!;

    test('only the user\'s moves are looked at', () {
      final black = movesBy(tree, Side.black);
      expect([for (final m in black) m.san], ['e5', 'Nc6', 'Nf6']);
      expect(movesBy(tree, Side.white), hasLength(4));
      expect(isOver(black.last.after), isFalse);
      var last = tree.children.first;
      while (last.children.isNotEmpty) {
        last = last.children.first;
      }
      expect(isOver(last.fen), isTrue);
    });

    test('the engine\'s own choice is recognised by the position', () {
      final e5 = movesBy(tree, Side.black).first;
      expect(playedBest(e5, const Verdict(pv: ['e7e5'])), isTrue);
      expect(playedBest(e5, const Verdict(pv: ['c7c5'])), isFalse);
      expect(playedBest(e5, const Verdict()), isFalse);
    });

    test('a blunder becomes the stored puzzle text, word for word', () {
      final nf6 = movesBy(tree, Side.black).last;
      final game = SourceGame.of(read.tags, tree, gameIdIn(scholarsMate));
      final puzzle = minedFrom(
        nf6,
        const Verdict(pv: ['g7g6', 'h5f3']),
        const Verdict(mate: 1, pv: ['h5f7']),
        game,
      )!;
      expect(puzzle.kind, MistakeKind.blunder);
      expect(puzzle.answer, ['g6']);
      expect(puzzleText(puzzle, event: 'Default #6'), scholarsMatePuzzle);
    });

    test('a move that lost nothing, or with no line to learn, is none', () {
      final nf6 = movesBy(tree, Side.black).last;
      final game = SourceGame.of(read.tags, tree, 'x');
      expect(
        minedFrom(nf6, const Verdict(pv: ['g7g6']), const Verdict(), game),
        isNull,
      );
      expect(
        minedFrom(nf6, const Verdict(), const Verdict(mate: 1), game),
        isNull,
      );
    });
  });

  test('a mistake that decided nothing makes no puzzle', () {
    final read = readGame(scholarsMate);
    final nf6 = movesBy(read.tree!, Side.black).last;
    MinedPuzzle? mined(Verdict before, Verdict after) => minedFrom(
      nf6,
      Verdict(cp: before.cp, mate: before.mate, pv: const ['g7g6']),
      after,
      SourceGame.of(read.tags, read.tree!, 'x'),
    );
    const mated = Verdict(mate: 1), stillWon = Verdict(cp: -1200);
    expect(mined(const Verdict(cp: -1200), mated), isNull);
    expect(mined(const Verdict(mate: 9), stillWon), isNull);
    expect(mined(const Verdict(cp: -200), mated), isNotNull);
    expect(mined(const Verdict(mate: 9), const Verdict()), isNotNull);
  });

  group('game ids are the ones existing sets file games under', () {
    test('from the address, the GameId header or neither', () {
      expect(gameIdIn(scholarsMate), 'lichess_AbCd1234');
      expect(gameIdIn(quietChesscomGame), 'chesscom_111');
      expect(
        gameIdIn('[Site "https://lichess.org/game/AbCd1234"]\n\n1. e4 *'),
        'lichess_AbCd1234',
      );
      expect(gameIdIn('[GameId "lichess_xyz"]\n\n1. e4 *'), 'lichess_xyz');
      expect(gameIdIn('[GameId "Zz12Zz12"]\n\n1. e4 *'), 'lichess_Zz12Zz12');
      expect(
        gameIdIn('[Site "https://lichess.org/tournament/abcdefgh"]\n\n1. e4 *'),
        '',
      );
    });

    test('a header value is read as the PGN reader reads it', () {
      expect(
        gameIdIn(
          r'[GameId "lichess_a\"b\\"]'
          '\n\n1. e4 *',
        ),
        r'lichess_a"b\',
      );
    });

    test('the user is found by name, ignoring case, and exactly', () {
      final tags = readGame(scholarsMate).tags;
      expect(sideOf(tags, 'ME'), Side.black);
      expect(sideOf(tags, 'rival'), Side.white);
      expect(sideOf(tags, 'M'), isNull);
    });
  });

  group('the analysed-games line', () {
    test('reads the line an existing set carries', () {
      expect(analyzedIn(tacticsSet), {'lichess_abc'});
      expect(analyzedIn('[Event "x"]'), isEmpty);
      expect(
        () => analyzedIn('$analyzedGamesPrefix!!!\n'),
        throwsFormatException,
      );
    });

    test('is written sorted, first in the file, and reads back', () {
      final written = withAnalyzed('', {'b', 'a'});
      expect(written, '${analyzedGamesPrefix}WyJhIiwiYiJd\n');
      expect(analyzedIn(withAnalyzed(written, {'c'})), {'c'});
      expect(withAnalyzed('// note\n', {'a'}), endsWith('\n// note\n'));
    });
  });

  group('adding puzzles to the set', () {
    final set = parseChapter(name: 'Default', text: tacticsSet);
    final puzzle = minedScholarsMate();

    test('appends the puzzle and names the game done in one edit', () {
      final edit = withMined(
        set,
        [puzzle],
        analyzed: {'lichess_abc', 'lichess_AbCd1234'},
      );
      final edited = (edit as ChapterEdited).chapter;
      final text = writeChapter(edited);
      String games(String file) => file.substring(file.indexOf('[Event'));
      expect(games(text), startsWith(games(tacticsSet).trimRight()));
      expect(text, endsWith('*\n\n$scholarsMatePuzzle\n'));
      expect(analyzedIn(edited.preamble), {'lichess_abc', 'lichess_AbCd1234'});
      expect(edit.games.order, [0, 1, 2, 3, 4, null]);
      expect(edit.games.heading, isTrue);
    });

    test('the store takes the edit: a game\'s counts are heading lines the '
        'set may write, a first count included', () {
      for (final mistakes in [
        {'lichess_AbCd1234': const MistakeCounts(blunders: 1)},
        <String, MistakeCounts>{},
      ]) {
        final edit = withMined(
          set,
          [puzzle],
          analyzed: {'lichess_abc', 'lichess_AbCd1234'},
          mistakes: mistakes,
        );
        final next = writeChapter((edit as ChapterEdited).chapter);
        expect(
          changeOutsideScope(
            previous: utf8.encode(tacticsSet),
            next: utf8.encode(next),
            scope: GamesRearranged(edit.games),
          ),
          isNull,
        );
        // And a count that changes later is the same kind of edit.
        final later = withMined(
          (edit).chapter,
          const [],
          analyzed: {'lichess_abc', 'lichess_AbCd1234', 'lichess_x'},
          mistakes: {'lichess_x': const MistakeCounts(mistakes: 2)},
        );
        expect(
          changeOutsideScope(
            previous: utf8.encode(next),
            next: utf8.encode(writeChapter((later as ChapterEdited).chapter)),
            scope: GamesRearranged(later.games),
          ),
          isNull,
        );
      }
    });

    test('what it writes is read back as the same puzzle', () {
      final edit = withMined(set, [puzzle], analyzed: {'lichess_AbCd1234'});
      final text = writeChapter((edit as ChapterEdited).chapter);
      final read = puzzlesOf(parseChapter(name: 'Default', text: text).lines);
      final mined = read.last;
      expect(read, hasLength(6));
      expect(mined.fen, puzzle.fen);
      expect(mined.answer, ['g6']);
      expect(mined.kind, MistakeKind.blunder);
      expect(mined.played, 'Nf6');
      expect(mined.refutation, 'Qxf7#');
      expect(mined.gameId, 'lichess_AbCd1234');
      expect(mined.label, '3... Nf6??');
      expect(mined.note?.before, '+0.0');
      expect(mined.note?.after, '#-1');
      expect(mined.stats.isNew, isTrue);
    });

    test('a set whose last game nothing can follow is left alone, with the '
        'reason said', () {
      const second = '[Event "Second"]\n\n';
      for (final last in [
        '1. e4 {never closed',
        ') 1. zz9 ( ( 2. O-O-O-O 1-0',
        '',
      ]) {
        final file = '[Event "First"]\n\n1. e4 e5 *\n\n$second$last\n';
        final edit = withMined(
          parseChapter(name: 'Set', text: file),
          [puzzle],
          analyzed: {'g'},
        );
        if (edit is ChapterEditRefused) {
          expect(edit.reason, openCommentReason);
          expect(last, contains('{'), reason: 'refused: $last');
          continue;
        }
        expect(
          changeOutsideScope(
            previous: utf8.encode(file),
            next: utf8.encode(writeChapter((edit as ChapterEdited).chapter)),
            scope: GamesRearranged(edit.games),
          ),
          isNull,
          reason: last,
        );
      }
    });

    test('a position the set already has is not added twice', () {
      final once = writeChapter(
        (withMined(set, [puzzle], analyzed: {'g'}) as ChapterEdited).chapter,
      );
      final again = withMined(
        parseChapter(name: 'Default', text: once),
        [puzzle, puzzle],
        analyzed: {'g'},
      );
      expect(again, isA<ChapterUnchanged>());
    });
  });

  group('the engine\'s word', () {
    test('a mate is packed as 10000 less its distance, being mated as less '
        'than nothing, mate 0 included', () {
      expect(const Verdict(mate: 3).packed, 9997);
      expect(const Verdict(mate: -3).packed, -9997);
      expect(const Verdict(mate: 0).packed, -10000);
    });

    test('a score is written in pawns', () {
      expect(evalText(const Verdict(cp: 150)), '+1.5');
      expect(evalText(const Verdict(cp: 150), negate: true), '-1.5');
      expect(evalText(const Verdict(cp: 1000)), '+10.0');
    });

    test('a position nothing can read counts as over', () {
      expect(isOver(const Fen('not a position')), isTrue);
    });

    test('a forcing line stops where the engine\'s line does', () {
      expect(trainableLine(const ['Qxf7+', 'Kxf7']), ['Qxf7+']);
      expect(trainableLine(const ['Qxf7+', 'Kxf7', 'Bxe6+']), [
        'Qxf7+',
        'Kxf7',
        'Bxe6+',
      ]);
    });
  });

  group('a mined puzzle written', () {
    MinedPuzzle copied(
      MinedPuzzle p, {
      Fen? fen,
      SourceGame? game,
      List<String>? answer,
    }) => MinedPuzzle(
      fen: fen ?? p.fen,
      played: p.played,
      kind: p.kind,
      answer: answer ?? p.answer,
      engineLine: p.engineLine,
      note: p.note,
      refutation: p.refutation,
      game: game ?? p.game,
    );

    test(
      'names both players, unknown or not, and leaves out what is empty',
      () {
        final text = puzzleText(
          copied(minedScholarsMate(), game: const SourceGame(id: 'g')),
          event: 'Set #1',
        );
        expect(text, contains('[White ""]'));
        expect(text, contains('[Black ""]'));
        expect(text, isNot(contains('[Date ')));
      },
    );

    test('a puzzle that would not read back whole is refused', () {
      final set = parseChapter(name: 'Set', text: tacticsSet);
      final broken = copied(minedScholarsMate(), answer: const ['Ke2']);
      expect(
        withMined(set, [broken], analyzed: {'g'}),
        isA<ChapterEditRefused>(),
      );
    });

    test('is numbered after every puzzle already in the set and before it', () {
      const twoGames = '[Event "A"]\n\n1. e4 *\n[Event "B"]\n\n1. d4 *\n';
      final set = parseChapter(name: 'Set', text: twoGames);
      final first = minedScholarsMate();
      // The same puzzle from a position one move later, so it is new.
      final second = copied(
        first,
        fen: const Fen(
          'r1bqkbnr/pppp1ppp/2n5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR b KQkq - 4 3',
        ),
      );
      final edited =
          (withMined(set, [first, second], analyzed: {'g'}) as ChapterEdited)
              .chapter;
      expect(edited.lines[2].text, contains('[Event "Set #3"]'));
      expect(edited.lines[3].text, contains('[Event "Set #4"]'));
      expect(
        edited.lines.first.trailer,
        '\n',
        reason: 'the games before keep the space they had',
      );
    });
  });

  group('adding to a set with little in it', () {
    final set = parseChapter(name: 'Default', text: tacticsSet);
    final puzzle = minedScholarsMate();

    test('an empty set gets the line and the puzzle', () {
      final empty = parseChapter(name: 'Default', text: '');
      final edit = withMined(empty, [puzzle], analyzed: {'g'});
      expect(
        writeChapter((edit as ChapterEdited).chapter),
        '${withAnalyzed('', {'g'})}'
        '${scholarsMatePuzzle.replaceFirst('#6', '#1')}\n',
      );
    });

    test('a game with no puzzles is still marked done', () {
      final edit = withMined(set, const [], analyzed: {'lichess_abc', 'new'});
      final edited = (edit as ChapterEdited).chapter;
      expect(edited.lines, hasLength(5));
      expect(analyzedIn(edited.preamble), {'lichess_abc', 'new'});
    });
  });
}
