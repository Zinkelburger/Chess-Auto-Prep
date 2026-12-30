import 'dart:async';

import 'package:chess_auto_prep/chess/explorer_answer.dart';
import 'package:chess_auto_prep/chess/explorer_choice.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/net/lichess_explorer.dart';
import 'package:chess_auto_prep/storage/master_book.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer.dart';
import 'package:chess_auto_prep/workspace/explorer/local_games.dart';
import 'package:chess_auto_prep/workspace/explorer/whole_games.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/scripted_explorer.dart';
import '../support/session_fixture.dart';
import '../support/whole_corpus.dart';

const chapter = '''
// Color: White

[Event "Open"]
[Result "*"]

1. e4 e5 2. Nf3 *
''';

/// A line long enough to walk three empty answers down.
const longerLine = '''
// Color: White

[Event "Spanish"]
[Result "*"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 *
''';

/// A chapter rooted at move 26, past which nothing is asked.
const deepChapter = '''
// Color: White

[Event "Deep"]
[Result "*"]
[FEN "r1bq1rk1/pp2bppp/2n1pn2/3p4/2PP4/2N1PN2/PP2BPPP/R2QK2R w KQ - 4 26"]
[SetUp "1"]

26. O-O *
''';

/// Two ways to start, each five plies long: 1. e4 on the main line, 1. d4
/// as its variation.
const twoBranches = '''
// Color: White

[Event "Branches"]
[Result "*"]

1. e4 (1. d4 d5 2. c4 e6 3. Nc3) e5 2. Nf3 Nc6 3. Bb5 *
''';

/// A Lichess explorer that holds every answer until the test gives it, so
/// the board can move while a request is out.
final class HeldExplorerApi implements LichessExplorer {
  final _out = <Completer<ExplorerFetch>>[];

  /// How many requests are waiting for their answer.
  int get waiting => _out.length;

  /// Answers the oldest request still out.
  void answer(ExplorerFetch fetch) => _out.removeAt(0).complete(fetch);

  @override
  Future<ExplorerFetch> fetch(ExplorerQuery query) {
    final out = Completer<ExplorerFetch>();
    _out.add(out);
    return out.future;
  }

  @override
  Future<String?> gamePgn(String id, {required bool masters}) async => null;
}

void main() {
  late SessionFixture fixture;
  late SettingsStore settings;
  late ScriptedExplorerApi lichess;
  late ScriptedBook book;
  late ScriptedLocalGames thisFile;
  late ScriptedLocalGames myGames;
  late Explorer explorer;
  WholeGames? whole;
  late ValueNotifier<int> masterGames;

  setUp(() async {
    fixture = await openSession(chapter);
    settings = SettingsStore();
    lichess = ScriptedExplorerApi();
    book = ScriptedBook(present: true);
    thisFile = ScriptedLocalGames();
    myGames = ScriptedLocalGames();
    whole = null;
    masterGames = ValueNotifier(0);
  });

  tearDown(() {
    explorer.dispose();
    settings.dispose();
    fixture.dispose();
    masterGames.dispose();
  });

  Future<void> start() async {
    explorer = explorerOver(
      fixture.session,
      settings: settings,
      lichess: lichess,
      book: book,
      thisFile: thisFile,
      myGames: myGames,
      whole: whole,
      twicChanged: masterGames,
    );
    // A pane shows it: nothing is asked for a table nobody sees.
    explorer.addListener(_shown);
    await pumpEventQueue();
  }

  ExplorerShown shown() => explorer.state as ExplorerShown;

  test('nothing is asked while no pane shows the table; the first pane to '
      'show it asks about the board, and the last one leaving stops a rest '
      'from asking', () async {
    explorer = explorerOver(
      fixture.session,
      settings: settings,
      lichess: lichess,
      book: book,
      thisFile: thisFile,
      myGames: myGames,
      debounce: const Duration(milliseconds: 250),
    );
    fixture.session.cursor.forward();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(lichess.asked, isEmpty, reason: 'no pane shows it');

    explorer.addListener(_shown);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(lichess.asked.single.fen, fixture.session.cursor.fen);

    fixture.session.cursor.forward();
    expect(explorer.state, isA<ExplorerAsking>());
    explorer.removeListener(_shown);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(lichess.asked, hasLength(1), reason: 'the pane went first');
    expect(explorer.state, isA<ExplorerIdle>());
  });

  test(
    'independent panes keep filters while sharing board navigation',
    () async {
      await start();
      final second = explorer.independent()..addListener(_shown);
      addTearDown(second.dispose);
      second.choose(
        const ExplorerChoice(source: ExplorerSource.lichess, ratings: {1600}),
      );
      await pumpEventQueue();
      expect(explorer.choice.source, ExplorerSource.masters);
      expect(settings.value.explorer.source, ExplorerSource.masters);
      explorer.choose(const ExplorerChoice(source: ExplorerSource.twic));
      await pumpEventQueue();
      expect(second.choice.source, ExplorerSource.lichess);
      expect(second.choice.ratings, {1600});
      fixture.session.cursor.forward();
      await pumpEventQueue();
      expect(second.ply, explorer.ply);
      expect(second.ply, 1);
    },
  );

  test('the table is the database\'s moves at the board, spelled for the '
      'position', () async {
    await start();
    final rows = shown().rows;
    expect(rows.map((r) => r.san), ['e4', 'd4']);
    expect(rows.first.share, '60%');
    expect(rows.first.after.value, startsWith('rnbqkbnr/pppppppp/8/8/4P3'));
    expect(shown().answer.games.single.id, 'abcd1234');
    expect(lichess.asked.single.masters, isTrue);
    expect(explorer.sources, contains(ExplorerSource.twic));
  });

  test('moving the cursor asks about the new position; coming back is '
      'answered from the cache without asking', () async {
    lichess.answer = (query) =>
        ExplorerFetched(query.fen == Fen.initial ? startAnswer : afterE4Answer);
    await start();
    fixture.session.cursor.forward();
    expect(explorer.state, isA<ExplorerAsking>());
    await pumpEventQueue();
    expect(shown().rows.single.san, 'e5');
    fixture.session.cursor.back();
    expect(shown().rows.first.san, 'e4', reason: 'at once');
    await pumpEventQueue();
    expect(lichess.asked, hasLength(2));
  });

  test('coming back to a position still being asked about does not ask '
      'again once it is answered', () {
    fakeAsync((async) {
      final held = HeldExplorerApi();
      explorer = explorerOver(
        fixture.session,
        settings: settings,
        lichess: held,
        book: book,
        thisFile: thisFile,
        myGames: myGames,
        debounce: const Duration(milliseconds: 250),
      )..addListener(_shown);
      async.elapse(const Duration(milliseconds: 250));
      expect(held.waiting, 1);
      fixture.session.cursor
        ..forward()
        ..back();
      held.answer(const ExplorerFetched(startAnswer));
      async.flushMicrotasks();
      expect(explorer.state, isA<ExplorerShown>());
      async.elapse(const Duration(seconds: 1));
      expect(held.waiting, 0);
      expect(explorer.state, isA<ExplorerShown>());
    });
  });

  test('a fetch that throws, one that returns nothing, a 429 and a 500 '
      'each say so, and Try again asks again', () async {
    lichess.throwing = StateError('boom');
    await start();
    expect(
      (explorer.state as ExplorerFailed).sentence,
      'Could not ask Masters.',
    );
    lichess.throwing = null;
    lichess.answer = (_) => const ExplorerFetched(ExplorerAnswer.empty);
    await explorer.retry();
    expect(
      (explorer.state as ExplorerNothing).sentence,
      'No games found for this position.',
    );
    lichess.answer = (_) =>
        const ExplorerNotFetched(ExplorerProblem.rateLimited);
    await explorer.retry();
    expect(
      (explorer.state as ExplorerFailed).sentence,
      'Lichess is rate-limiting requests.',
    );
    lichess.answer = (_) =>
        const ExplorerNotFetched(ExplorerProblem.http, status: 500);
    await explorer.retry();
    expect(
      (explorer.state as ExplorerFailed).sentence,
      'Lichess could not answer. It answered HTTP 500.',
    );
    expect(lichess.asked, hasLength(4));
  });

  test('offline, the sentence names TWIC when it is on this machine', () async {
    lichess.answer = (_) =>
        const ExplorerNotFetched(ExplorerProblem.unreachable);
    await start();
    expect(
      (explorer.state as ExplorerFailed).sentence,
      'Could not reach the Lichess database — it needs a connection. '
      'TWIC works offline.',
    );
    book.present = false;
    await explorer.retry();
    expect(
      (explorer.state as ExplorerFailed).sentence,
      'Could not reach the Lichess database — it needs a connection.',
    );
    expect(explorer.sources, contains(ExplorerSource.twic));
  });

  test(
    'an error object on refresh preserves rows until a valid empty answer',
    () async {
      var body = '{"moves":[{"uci":"e2e4","san":"e4","white":3}]}';
      final api = LichessExplorerApi(
        MockClient((_) async => http.Response(body, 200)),
        token: () async => null,
        wait: (_) async {},
      );
      explorer = explorerOver(fixture.session, settings: settings, lichess: api)
        ..addListener(_shown);
      await pumpEventQueue();
      expect(shown().rows.single.uci, 'e2e4');
      for (final malformed in [
        '{"error":"temporarily unavailable"}',
        '{"moves":[null]}',
        '{"moves":[{}]}',
        '{"moves":[{"uci":"e2e4","san":"e4","white":"bad"}]}',
      ]) {
        body = malformed;
        await explorer.retry();
        expect(explorer.state, isA<ExplorerShown>());
        expect(shown().rows.single.uci, 'e2e4');
        expect(explorer.notice, isNotNull);
      }

      body = '{"white":0,"draws":0,"black":0,"moves":[]}';
      await explorer.retry();
      expect(explorer.state, isA<ExplorerNothing>());
      expect(explorer.notice, isNull);
    },
  );

  test('a forced refresh that fails keeps the rows on the screen, with one '
      'line saying why; the next answer clears it', () async {
    await start();
    lichess.throwing = StateError('boom');
    await explorer.retry();
    expect(explorer.state, isA<ExplorerShown>(), reason: 'kept');
    expect(shown().rows.first.san, 'e4');
    expect(explorer.notice, 'Could not ask Masters.');
    lichess.throwing = null;
    await explorer.retry();
    expect(explorer.notice, isNull);
  });

  test('a failure takes nothing from the cache: a position answered before '
      'still shows when the cursor returns', () async {
    lichess.answer = (query) => query.fen == Fen.initial
        ? const ExplorerFetched(startAnswer)
        : const ExplorerNotFetched(ExplorerProblem.http, status: 500);
    await start();
    fixture.session.cursor.forward();
    await pumpEventQueue();
    expect(explorer.state, isA<ExplorerFailed>());
    fixture.session.cursor.back();
    expect(shown().rows.first.san, 'e4');
  });

  test('two services fail on their own: TWIC answers while Lichess cannot, '
      'and the choice is written to the settings', () async {
    lichess.answer = (_) =>
        const ExplorerNotFetched(ExplorerProblem.unreachable);
    await start();
    expect(explorer.state, isA<ExplorerFailed>());
    explorer.choose(explorer.choice.copyWith(source: ExplorerSource.twic));
    await pumpEventQueue();
    expect(settings.value.explorer.source, ExplorerSource.twic);
    expect(shown().rows.first.san, 'e4');
    expect(book.asked.single.$2, isFalse, reason: 'every game');
    explorer.choose(explorer.choice.copyWith(classicalOnly: true));
    await pumpEventQueue();
    expect(book.asked.last.$2, isTrue);
    explorer.choose(explorer.choice.copyWith(source: ExplorerSource.lichess));
    await pumpEventQueue();
    expect(explorer.state, isA<ExplorerFailed>());
    explorer.choose(explorer.choice.copyWith(source: ExplorerSource.twic));
    expect(shown().rows.first.san, 'e4', reason: 'from the cache');
  });

  test('a book that is unreadable or missing says so', () async {
    settings = SettingsStore(
      initial: const Settings(
        explorer: ExplorerChoice(source: ExplorerSource.twic),
      ),
    );
    book.answer = (_, _) => const BookUnreadable('locked');
    await start();
    expect(
      (explorer.state as ExplorerFailed).sentence,
      'The master database could not be read.',
    );
    book.answer = (_, _) => const BookAbsent();
    await explorer.retry();
    expect(
      (explorer.state as ExplorerFailed).sentence,
      'Download the TWIC database to explore master games offline.',
    );
    expect(explorer.recovery, ExplorerRecovery.download);
    book.answer = (_, _) => const BookClassicalIncomplete();
    await explorer.retry();
    expect(explorer.state, isA<ExplorerFailed>());
    expect(
      (explorer.state as ExplorerFailed).sentence,
      contains('classical index'),
    );
    expect(explorer.recovery, isNull);
  });

  test('after three empty answers going deeper the line is left alone, '
      'and Try again asks even so', () async {
    fixture = await openSession(longerLine);
    var empties = 0;
    lichess.answer = (query) {
      if (query.fen == Fen.initial) return const ExplorerFetched(startAnswer);
      empties++;
      return const ExplorerFetched(ExplorerAnswer.empty);
    };
    await start();
    for (var i = 0; i < 3; i++) {
      fixture.session.cursor.forward();
      await pumpEventQueue();
      expect(explorer.state, isA<ExplorerNothing>());
    }
    expect(empties, 3);
    fixture.session.cursor.forward();
    await pumpEventQueue();
    expect(explorer.state, isA<ExplorerNothing>());
    expect(empties, 3, reason: 'not asked again on this line');
    fixture.session.cursor.toStart();
    fixture.session.cursor.forward();
    await explorer.retry();
    expect(empties, 4);
  });

  test('three empty answers down one branch leave another branch to be '
      'asked, however deep', () async {
    fixture = await openSession(twoBranches);
    lichess.answer = (query) => query.fen == Fen.initial
        ? const ExplorerFetched(startAnswer)
        : const ExplorerFetched(ExplorerAnswer.empty);
    await start();
    for (var i = 0; i < 3; i++) {
      fixture.session.cursor.forward();
      await pumpEventQueue();
    }
    final asked = lichess.asked.length;
    fixture.session.cursor.forward();
    await pumpEventQueue();
    expect(lichess.asked, hasLength(asked), reason: 'this line is left');
    // 1. d4 d5 2. c4 e6: as deep, on the other branch.
    fixture.session.cursor.goTo(NodePath.of(const [1, 0, 0, 0]));
    await pumpEventQueue();
    expect(lichess.asked, hasLength(asked + 1));
    expect(lichess.asked.last.fen, fixture.session.cursor.fen);
  });

  test('a refresh that failed says so beside its own rows only', () async {
    await start();
    lichess.throwing = StateError('boom');
    await explorer.retry();
    expect(explorer.notice, 'Could not ask Masters.');
    lichess.throwing = null;
    fixture.session.cursor.forward();
    await pumpEventQueue();
    expect(explorer.notice, isNull);
  });

  group('an answer that lands after the board has moved on', () {
    late HeldExplorerApi held;

    /// The explorer over [held], with the start position and 1. e4 both
    /// answered and the board back at the start.
    Future<void> startHeld() async {
      held = HeldExplorerApi();
      explorer = Explorer(
        session: fixture.session,
        settings: settings,
        databases: ExplorerDatabases(
          lichess: held,
          book: book,
          thisFile: thisFile,
          myGames: myGames,
        ),
        debounce: Duration.zero,
      )..addListener(_shown);
      await pumpEventQueue();
      held.answer(const ExplorerFetched(startAnswer));
      await pumpEventQueue();
      fixture.session.cursor.forward();
      await pumpEventQueue();
      held.answer(const ExplorerFetched(afterE4Answer));
      await pumpEventQueue();
      fixture.session.cursor.back();
      expect(shown().rows.first.san, 'e4', reason: 'from the cache');
    }

    const failure = ExplorerNotFetched(ExplorerProblem.http, status: 500);

    test('a failure leaves the rows of the position on the board', () async {
      await startHeld();
      fixture.session.cursor.forward();
      fixture.session.cursor.forward();
      await pumpEventQueue();
      expect(held.waiting, 1, reason: '1. e4 e5 is being asked about');
      fixture.session.cursor.back();
      expect(shown().rows.single.san, 'e5', reason: 'from the cache');
      held.answer(failure);
      await pumpEventQueue();
      expect(shown().rows.single.san, 'e5');
      expect(explorer.notice, isNull);
    });

    test('Try again that fails after the board moved does not bring its '
        'rows to the new position', () async {
      await startHeld();
      final retrying = explorer.retry();
      await pumpEventQueue();
      expect(held.waiting, 1, reason: 'the start is being asked again');
      fixture.session.cursor.forward();
      expect(shown().rows.single.san, 'e5', reason: 'from the cache');
      held.answer(failure);
      await retrying;
      expect(shown().rows.single.san, 'e5');
      expect(explorer.notice, isNull);
    });

    test('Try again and a move before it asks: the position left is not '
        'asked about', () async {
      await startHeld();
      unawaited(explorer.retry());
      fixture.session.cursor.forward();
      await pumpEventQueue();
      expect(held.waiting, 0);
      expect(shown().rows.single.san, 'e5');
      expect(explorer.notice, isNull);
    });
  });

  test('past move 25 nothing is asked', () async {
    fixture = await openSession(deepChapter);
    await start();
    expect(explorer.ply, 50);
    expect(explorer.state, isA<ExplorerShown>(), reason: 'still asked');
    fixture.session.cursor.forward();
    await pumpEventQueue();
    expect(
      (explorer.state as ExplorerNothing).sentence,
      'The database is not asked past move 25.',
    );
    expect(lichess.asked, hasLength(1));
  });

  group('TWIC, whose table stops at move 15:', () {
    /// Knights out and back: a legal line as long as a test wants it.
    String dance(int plies) => [
      for (var ply = 0; ply < plies; ply++)
        '${ply.isEven ? '${ply ~/ 2 + 1}. ' : ''}'
            '${const ['Nf3', 'Nf6', 'Ng1', 'Ng8'][ply % 4]}',
    ].join(' ');

    Future<void> startAt(int plies, {bool classicalOnly = false}) async {
      fixture = await openSession(
        '[Event "Long"]\n[Result "*"]\n\n${dance(plies)} *\n',
      );
      fixture.session.cursor.toEnd();
      await start();
      explorer.choose(
        ExplorerChoice(
          source: ExplorerSource.twic,
          classicalOnly: classicalOnly,
        ),
      );
      await pumpEventQueue();
    }

    test('past it an empty answer says where the table stops, not that '
        'there are no games, and offers the position as a search', () async {
      book.answer = (_, _) => const BookFound(ExplorerAnswer.empty);
      await startAt(31);
      expect(
        (explorer.state as ExplorerNothing).sentence,
        'The TWIC table stops at move 15.',
      );
      expect(explorer.everyGame, GameFilter.none);
    });

    test('the search keeps to classical games when the table does', () async {
      book.answer = (_, _) => const BookFound(ExplorerAnswer.empty);
      await startAt(30, classicalOnly: true);
      expect(explorer.everyGame!.rules.single.field, gameTypeField);
      expect(explorer.everyGame!.rules.single.value, 'Classical');
    });

    test('inside it an empty answer is about the first 15 moves, and '
        'games may have got there later', () async {
      book.answer = (_, _) => const BookFound(ExplorerAnswer.empty);
      await startAt(29);
      expect(
        (explorer.state as ExplorerNothing).sentence,
        'No TWIC games reached this position by move 15.',
      );
      expect(explorer.everyGame, isNotNull);
      explorer.choose(explorer.choice.copyWith(classicalOnly: true));
      await pumpEventQueue();
      expect(
        (explorer.state as ExplorerNothing).sentence,
        'No classical TWIC games reached this position by move 15.',
      );
    });

    test('moves a quicker order reached still show past it, and say they '
        'are not all', () async {
      await startAt(32);
      expect(explorer.state, isA<ExplorerShown>());
      expect(explorer.countsFirstMoves, isTrue);
      expect(explorer.everyGame, isNotNull);
    });

    test('past it the games themselves answer, and an answer the board has '
        'left behind is not taken for one that found nothing', () async {
      book.answer = (_, _) => const BookFound(ExplorerAnswer.empty);
      final corpus = WholeCorpus();
      whole = WholeGames(corpus: corpus, path: '/master_games.db');
      await startAt(32);
      expect(corpus.reached.single, fixture.session.cursor.fen);
      fixture.session.cursor.back();
      await pumpEventQueue();
      corpus.answer(1, played: 'g1f3');
      await pumpEventQueue();
      fixture.session.cursor.forward();
      await pumpEventQueue();
      expect(corpus.reached, hasLength(3), reason: 'asked again');
      corpus.answer(2, played: 'g1f3');
      await pumpEventQueue();
      expect(shown().rows.single.san, 'Nf3');
      expect(shown().answer.games.single.white, 'Whole');
      expect(explorer.countsFirstMoves, isFalse);
    });

    test('what it said is asked again once the master games change, on the '
        'board and wherever else it was asked', () async {
      book.answer = (_, _) => const BookFound(ExplorerAnswer.empty);
      final corpus = WholeCorpus()..unplaced = 9;
      whole = WholeGames(corpus: corpus, path: '/master_games.db');
      await startAt(32);
      String said() => (explorer.state as ExplorerNothing).sentence;
      expect(said(), 'The TWIC table stops at move 15.');
      final deep = fixture.session.cursor.fen;
      fixture.session.cursor.back();
      await pumpEventQueue();
      expect(said(), 'The TWIC table stops at move 15.');

      corpus.unplaced = 0;
      masterGames.value++;
      await pumpEventQueue();
      expect(corpus.reached.single, fixture.session.cursor.fen);
      corpus.answer(0, played: 'g1f3');
      await pumpEventQueue();
      expect(explorer.state, isA<ExplorerShown>());
      fixture.session.cursor.forward();
      await pumpEventQueue();
      expect(corpus.reached.last, deep);
    });

    test('games that never get there say so of whole games', () async {
      book.answer = (_, _) => const BookFound(ExplorerAnswer.empty);
      final corpus = WholeCorpus();
      whole = WholeGames(corpus: corpus, path: '/master_games.db');
      await startAt(32);
      corpus.answer(0);
      await pumpEventQueue();
      expect(
        (explorer.state as ExplorerNothing).sentence,
        'No TWIC games reached this position.',
      );
    });

    test(
      'a line that comes back into the table after three positions '
      'outside it is asked about: asking this machine costs nothing',
      () async {
        book.answer = (fen, _) => BookFound(
          fen.ply > 0 && fen.ply < 4 ? ExplorerAnswer.empty : startAnswer,
        );
        fixture = await openSession(longerLine);
        await start();
        explorer.choose(const ExplorerChoice(source: ExplorerSource.twic));
        await pumpEventQueue();
        for (var i = 0; i < 4; i++) {
          fixture.session.cursor.forward();
          await pumpEventQueue();
        }
        expect(book.asked.last.$1, fixture.session.cursor.fen);
        expect(explorer.state, isA<ExplorerShown>());
      },
    );

    test('a position set up can be searched for as any other', () async {
      book.answer = (_, _) => const BookFound(ExplorerAnswer.empty);
      fixture = await openSession(deepChapter);
      await start();
      explorer.choose(const ExplorerChoice(source: ExplorerSource.twic));
      await pumpEventQueue();
      expect(
        (explorer.state as ExplorerNothing).sentence,
        'The TWIC table stops at move 15.',
      );
      expect(explorer.everyGame, GameFilter.none);
    });
  });

  test('closing the file asks about the analysis board instead', () async {
    await start();
    fixture.session.closed();
    expect(explorer.state, isNot(isA<ExplorerIdle>()));
  });

  group('the games on this machine:', () {
    Future<void> choose(ExplorerSource source) async {
      await start();
      explorer.choose(ExplorerChoice(source: source));
      await pumpEventQueue();
    }

    test('This file and My games are listed after the databases', () async {
      await start();
      expect(explorer.sources.skip(explorer.sources.length - 2), [
        ExplorerSource.thisFile,
        ExplorerSource.myGames,
      ]);
    });

    test('choosing one has it read its games, and says so meanwhile', () async {
      await choose(ExplorerSource.thisFile);
      expect(thisFile.wanted, greaterThan(0));
      final unbuilt = explorer.state as ExplorerReading;
      expect((unbuilt.done, unbuilt.total), (0, 0));
      thisFile.state = const TreeReading(200, 400);
      thisFile.changed();
      final reading = explorer.state as ExplorerReading;
      expect((reading.done, reading.total), (200, 400));
      expect(myGames.wanted, 0, reason: 'only the one on show is read');
    });

    test('once read, every position is answered at once and no database is '
        'asked', () async {
      await choose(ExplorerSource.myGames);
      lichess.asked.clear();
      book.asked.clear();
      myGames
        ..state = const TreeBuilt()
        ..answer = startAnswer
        ..summary = '2 games';
      myGames.changed();
      expect(shown().rows.map((r) => r.san), ['e4', 'd4']);
      expect(explorer.summary, '2 games');
      myGames.answer = afterE4Answer;
      fixture.session.cursor.forward();
      expect(shown().rows.single.san, 'e5', reason: 'no rest');
      expect(lichess.asked, isEmpty);
      expect(book.asked, isEmpty);
    });

    test('a row is played only while the games still have its move', () async {
      await choose(ExplorerSource.myGames);
      myGames
        ..state = const TreeBuilt()
        ..answer = startAnswer;
      myGames.changed();
      final e4 = shown().rows.firstWhere((row) => row.san == 'e4');
      expect(explorer.canPlay(e4), isTrue);
      myGames.answer = const ExplorerAnswer(
        moves: [
          ExplorerMove(uci: 'd2d4', san: 'd4', white: 1, draws: 0, black: 0),
        ],
      );
      expect(explorer.canPlay(e4), isFalse);
      myGames.answer = null;
      expect(explorer.canPlay(e4), isFalse);
    });

    test('a position the games never reached has nothing', () async {
      await choose(ExplorerSource.thisFile);
      thisFile
        ..state = const TreeBuilt()
        ..answer = ExplorerAnswer.empty;
      thisFile.changed();
      expect(
        (explorer.state as ExplorerNothing).sentence,
        'No games found for this position.',
      );
    });

    test('past the moves the games are counted to, the empty table says so '
        'rather than that there are no games', () async {
      final shuffle = [
        for (var n = 1; n <= 25; n++) n.isOdd ? '$n. Nf3 Nf6' : '$n. Ng1 Ng8',
      ].join(' ');
      fixture = await openSession(
        '[Event "Long"]\n[Result "*"]\n\n$shuffle 26. e4 *',
      );
      await choose(ExplorerSource.thisFile);
      thisFile
        ..state = const TreeBuilt()
        ..answer = ExplorerAnswer.empty;
      fixture.session.cursor.toEnd();
      expect(
        (explorer.state as ExplorerNothing).sentence,
        'Only the first 25 moves of each game are counted.',
      );
      fixture.session.cursor.back();
      fixture.session.cursor.back();
      expect(
        (explorer.state as ExplorerNothing).sentence,
        'No games found for this position.',
      );
    });

    test('a part that could not be read is a line beside the rows, and a '
        'tree that failed is a sentence whose Try again reads again', () async {
      await choose(ExplorerSource.myGames);
      myGames
        ..state = const TreeBuilt(notice: 'The database could not be read.')
        ..answer = startAnswer;
      myGames.changed();
      expect(explorer.notice, 'The database could not be read.');
      myGames
        ..state = const TreeFailed('Could not read your games.')
        ..answer = null;
      myGames.changed();
      expect(
        (explorer.state as ExplorerFailed).sentence,
        'Could not read your games.',
      );
      await explorer.retry();
      expect(myGames.forgotten, 1);
      expect(myGames.wanted, greaterThan(1));
    });

    test('a rebuild that failed leaves the rows it had, with the failure '
        'beside them', () async {
      await choose(ExplorerSource.thisFile);
      thisFile
        ..state = const TreeFailed('Could not read the games of this file.')
        ..answer = startAnswer;
      thisFile.changed();
      expect(shown().rows, hasLength(2));
      expect(explorer.notice, 'Could not read the games of this file.');
    });

    test('an empty tree says why', () async {
      await choose(ExplorerSource.myGames);
      myGames.state = const TreeEmpty('No games of yours are saved yet.');
      myGames.changed();
      expect(
        (explorer.state as ExplorerNothing).sentence,
        'No games of yours are saved yet.',
      );
    });

    test('a tree that changes while another source is chosen is not '
        'shown', () async {
      await start();
      thisFile
        ..state = const TreeBuilt()
        ..answer = afterE4Answer;
      thisFile.changed();
      expect(shown().rows.map((r) => r.san), ['e4', 'd4']);
    });
  });
}

/// A pane showing the table.
void _shown() {}
