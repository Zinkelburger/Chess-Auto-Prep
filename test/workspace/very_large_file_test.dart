import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/chess/opening_index.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/workspace/explorer/file_filter.dart';
import 'package:chess_auto_prep/workspace/explorer/index_build.dart';
import 'package:chess_auto_prep/workspace/explorer/local_games.dart';
import 'package:chess_auto_prep/workspace/explorer/main_lines_read.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/big_chapter.dart';
import '../support/scripted_explorer.dart';
import '../support/viewer_fixture.dart';
import 'file_tree_test.dart' show afterD4D5;

/// Six games of another opening, one nothing can read and one that ends in
/// a move nobody can play, after 1,000 lines that open 1. d4 d5.
final _games =
    '${bigChapter(games: 1000)}'
    '${[for (var n = 0; n < 6; n++) '[Event "English $n"]\n\n1. c4 e5 1-0\n\n'].join()}'
    '[Event "Broken"]\n[FEN "not a fen"]\n\n1. e4 *\n\n'
    '[Event "Illegal"]\n\n1. e4 e5 2. Ke3 Nf6 *\n';

/// The same, made longer than a file every game of is read when it opens,
/// by one long note.
final _long = _games.replaceFirst(
  '1. c4 e5',
  '1. c4 {${'word ' * (readEveryGameUpTo ~/ 5)}} e5',
);

void main() {
  Future<Chapter> unread() => readChapterShowing(
    name: 'games',
    text: _games,
    game: 0,
    everyGameUpTo: 0,
  );

  test('a file too large to hold every tree of reads only the game shown, '
      'and says what the whole read says', () async {
    final shown = await unread();
    expect(shown.lines.where((line) => line.isRead), hasLength(1));
    expect(movesBeingRead(shown.lines), isNull);
    final whole = parseChapter(name: 'games', text: _games, game: 0);
    expect(writeChapter(shown), _games);
    expect(shown.lines.last.tree!.mainLine, hasLength(2));
    expect(shown.lines.last.issues, hasLength(whole.lines.last.issues.length));
  });

  test(
    'its opening index is the one its trees give, and holds no tree',
    () async {
      final shown = await unread();
      final heard = <int>[];
      expect(IndexBuild.isCheapFor(shown.lines), isFalse);
      final index = (await IndexBuild.ofLines(
        shown.lines,
        onProgress: heard.add,
      ).result)!;
      final whole = OpeningIndex.of([
        for (final line in shown.lines) line.text,
      ]);
      expect(index.gameCount, whole.gameCount);
      expect(index.unread, whole.unread);
      for (final fen in [Fen.initial, afterD4D5]) {
        final (a, b) = (index.answer(fen), whole.answer(fen));
        expect(movesOf(a), movesOf(b));
        expect(
          [for (final m in a.moves) (m.white, m.draws, m.black, m.undecided)],
          [for (final m in b.moves) (m.white, m.draws, m.black, m.undecided)],
        );
        expect(
          [for (final g in a.games) g.id],
          [for (final g in b.games) g.id],
        );
      }
      expect(shown.lines.where((line) => line.isRead), hasLength(1));
      expect(heard, isNotEmpty);
      expect(heard.last, shown.lines.length);
      // The next one over the same games has nothing left to read.
      expect(IndexBuild.isCheapFor(shown.lines), isTrue);
    },
  );

  test('two asking for the same games share one reading, which goes on for '
      'the one that stays', () async {
    final lines = (await unread()).lines;
    final first = MainLinesRead.start(lines);
    final second = MainLinesRead.start(lines);
    first.cancel();
    expect(await second.result, isTrue);
    expect(MainLinesRead.neededFor(lines), isFalse);
    expect(MainLinesRead.knownFor(lines.last)!.sans, ['e4', 'e5']);
  });

  test('a reading everybody left stops, and one after it reads', () async {
    final lines = (await unread()).lines;
    final left = MainLinesRead.start(lines)..cancel();
    expect(await left.result, isFalse);
    expect(await MainLinesRead.start(lines).result, isTrue);
  });

  group('open in the viewer', () {
    late ViewerFixture fixture;
    late FileTree tree;

    setUp(() async {
      fixture = await viewerOver(_long);
      await fixture.open();
      tree = FileTree(filter: fixture.filter);
    });
    tearDown(() {
      tree.dispose();
      fixture.dispose();
    });

    int treesHeld() =>
        fixture.session.chapter!.lines.where((line) => line.isRead).length;

    Future<List<int>> keptBy(GameFilter filter) async {
      fixture.filter.apply(filter);
      while (fixture.filter.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(fixture.filter.problem, isNull);
      return [for (final (index, _) in fixture.viewer.visible) index];
    }

    test('is indexed when the explorer looks, not before', () async {
      expect(_long.length, greaterThan(readEveryGameUpTo));
      expect(treesHeld(), 1);
      expect(tree.state, isA<TreeUnbuilt>());
      tree.want();
      while (tree.state is TreeReading) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(movesOf(tree.answerAt(Fen.initial)), ['d2d4', 'c2c4', 'e2e4']);
      expect(treesHeld(), 1);
    });

    test('is searched by position, moves and material without holding its '
        'trees', () async {
      expect(
        await keptBy(const GameFilter(position: afterD4D5)),
        hasLength(1000),
      );
      const english = [1000, 1001, 1002, 1003, 1004, 1005];
      expect(
        await keptBy(
          const GameFilter(
            rules: [
              HeaderRule(
                field: movesField,
                rule: FilterRule.startsWith,
                value: 'c4 e5',
              ),
            ],
          ),
        ),
        english,
      );
      expect(
        await keptBy(
          const GameFilter(
            rules: [
              HeaderRule(
                field: castlingField,
                rule: FilterRule.excludes,
                value: 'both long',
              ),
              HeaderRule(field: 'Event', value: 'English'),
            ],
          ),
        ),
        english,
      );
      expect(treesHeld(), 1);
    });
  });
}
