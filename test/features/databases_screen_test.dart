// The Databases page: the summary line of what the master games hold, the
// game rows and their pages, the filters each search carries, what the list
// says when it is empty, the empty database and the Storage dialog.
import 'dart:async';
import 'dart:typed_data';

import 'package:chess_auto_prep/chess/explorer_answer.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart';
import 'package:chess_auto_prep/features/databases/database_library.dart';
import 'package:chess_auto_prep/features/databases/databases_screen.dart';
import 'package:chess_auto_prep/features/databases/found_games.dart';
import 'package:chess_auto_prep/features/databases/found_moves.dart';
import 'package:chess_auto_prep/features/databases/position_board.dart';
import 'package:chess_auto_prep/features/databases/shown_game.dart';
import 'package:chess_auto_prep/features/databases/storage_list.dart';
import 'package:chess_auto_prep/features/databases/twic_download.dart';
import 'package:chess_auto_prep/storage/disk_usage.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/ui/search_field.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/ui/toggle_chip.dart';
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer_rows.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/databases_page.dart';
import '../support/scripted_corpus.dart';
import '../support/scripted_explorer.dart' show startAnswer;
import '../support/scripted_store.dart';
import '../support/viewer_fixture.dart';

CorpusGame _game(int id, {int whiteElo = 2400, String eco = 'B22'}) => (
  id: id,
  white: 'White $id',
  black: 'Black $id',
  event: 'Open',
  date: '2026.09.27',
  eco: eco,
  result: '1-0',
  whiteElo: whiteElo,
  blackElo: 2300,
  moves: '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6',
);

const _someGames = (
  games: 250,
  unindexed: 0,
  unplaced: 0,
  bytes: 3 << 20,
  firstDate: '',
  lastDate: '',
  firstIssue: 0,
  lastIssue: 0,
  imports: 0,
);

/// [total] games, a hundred to a page, and [answer] for the size.
final class _Corpus extends ScriptedCorpus {
  _Corpus({this.total = 250, this.answer = _someGames, this.imports = false}) {
    counted = total;
  }
  final int total;

  /// How many games each indexing batch reads.
  int batch = 100;
  int batches = 0;

  /// While set, a search for a position waits here.
  Completer<void>? looking;

  @override
  Future<CorpusResult<CorpusPosition>> reaching(
    String path,
    Fen position, {
    Future<void>? cancel,
  }) async {
    await looking?.future;
    return super.reaching(path, position, cancel: cancel);
  }

  /// While set, an indexing batch waits here.
  Completer<void>? indexing;

  /// Whether an import finishes; otherwise it runs until the test ends.
  final bool imports;
  CorpusSize answer;
  final searched = <CorpusFilter>[];

  /// While set, a game asked for is held here.
  Completer<CorpusResult<String>>? held;

  @override
  Future<CorpusResult<CorpusSize>> size(String path) async =>
      CorpusRead(answer);

  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async {
    searched.add(filter);
    final end = (filter.offset + 100).clamp(0, total);
    return CorpusRead((
      games: [
        for (var id = filter.offset; id < end; id++)
          if (id == 0)
            _game(0, whiteElo: 0)
          else
            _game(id, eco: id == 3 ? '' : 'B22'),
      ],
      more: end < total,
    ));
  }

  @override
  Future<CorpusResult<String>> game(String path, int id) =>
      held?.future ?? Future.value(const CorpusRead('1. e4 *'));

  @override
  Future<CorpusResult<(int, int)>> importPgn(String source, String path) =>
      imports
      ? Future.value(const CorpusRead((5, 0)))
      : Completer<CorpusResult<(int, int)>>().future;

  @override
  Future<CorpusResult<({int indexed, int left})>> indexGames(
    String path,
  ) async {
    await indexing?.future;
    batches++;
    final read = batch.clamp(0, answer.unindexed);
    answer = (
      games: answer.games,
      unindexed: answer.unindexed - read,
      unplaced: answer.unplaced - read,
      bytes: answer.bytes,
      firstDate: answer.firstDate,
      lastDate: answer.lastDate,
      firstIssue: answer.firstIssue,
      lastIssue: answer.lastIssue,
      imports: answer.imports,
    );
    return CorpusRead((indexed: read, left: answer.unindexed));
  }
}

/// The box a player is searched for with.
final _player = find.descendant(
  of: find.byType(SearchField),
  matching: find.byType(TextField),
);

/// What the button that opens the rules says.
Finder _filters([int on = 0]) =>
    find.text(on == 0 ? 'Filters' : 'Filters ($on)');

/// Two games of three people, two of them of one surname.
final class _NamedCorpus extends _Corpus {
  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async => CorpusRead((
    games: [
      for (final (id, white, whiteElo, black, blackElo) in const [
        (1, 'Carlsen,Magnus', 2830, 'Polgar,Judit', 2675),
        (2, 'Polgar,Susan', 2560, 'Carlsen,Magnus', 2830),
      ])
        (
          id: id,
          white: white,
          black: black,
          event: 'Open',
          date: '2026.09.27',
          eco: 'B22',
          result: '1/2-1/2',
          whiteElo: whiteElo,
          blackElo: blackElo,
          moves: '1. e4 e5',
        ),
    ],
    more: false,
  ));
}

/// A rule row's boxes, once the rules are open: its field, how it compares,
/// its value.
Finder _box(int row, int part) => find.descendant(
  of: find.byType(ChoiceField).at(row * 3 + part),
  matching: find.byType(TextField),
);
Finder _field(int row) => _box(row, 0);
Finder _rule(int row) => _box(row, 1);
Finder _value(int row) => _box(row, 2);

/// Counts for ever, as a pattern that never ends does.
final class _EndlessCorpus extends _Corpus {
  @override
  Future<CorpusResult<CorpusCount>> count(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async {
    await cancel;
    return const CorpusFailure('');
  }
}

/// The row of the game [id].
Finder _row(int id) => find.byKey(ValueKey('corpus-game-$id'));

void main() {
  late List<CorpusGame> opened;
  late PositionBoard board;

  DatabaseLibrary library(
    _Corpus corpus, {
    String? path = '/master_games.db',
    TwicDownload? download,
    StoragePlaces? places,
    Future<List<StoreUsage>> Function(StoragePlaces)? measure,
  }) {
    final library = DatabaseLibrary(
      path: path,
      corpus: corpus,
      picker: ScriptedPicker('/games.pgn'),
      documents: ScriptedDocumentStore(),
      collections: '/collections',
      pending: PendingWrites(),
      download: download,
      places: places,
      measureWith: measure ?? (_) async => const [],
    );
    addTearDown(library.dispose);
    return library;
  }

  Future<void> show(WidgetTester tester, DatabaseLibrary library) async {
    opened = [];
    board = PositionBoard(library);
    addTearDown(board.dispose);
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      DatabasesPage(library, board: board, onOpen: opened.add),
    );
    await tester.runAsync(library.refresh);
    await tester.pump();
  }

  Future<void> openRules(WidgetTester tester) async {
    await tester.tap(_filters());
    await tester.pump();
  }

  /// The Storage dialog, which the File menu opens.
  Future<void> openStorage(WidgetTester tester, DatabaseLibrary library) async {
    final context = tester.element(find.byType(DatabasesScreen));
    unawaited(showStorage(context, library));
    await tester.pumpAndSettle();
  }

  /// Lets a search typed or pressed for run and be shown.
  Future<void> searched(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }

  bool enabled(WidgetTester tester, String label) =>
      tester
          .widget<ButtonStyleButton>(
            find.ancestor(
              of: find.text(label),
              matching: find.bySubtype<ButtonStyleButton>(),
            ),
          )
          .onPressed !=
      null;

  testWidgets('rules that take long say how to stop them', (tester) async {
    final databases = library(_EndlessCorpus());
    await show(tester, databases);
    const said =
        'This search is taking long. Change or clear the rules to stop it.';
    await databases.search(
      const CorpusFilter(
        rules: GameFilter(
          rules: [HeaderRule(field: 'White', value: 'White')],
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 9));
    expect(find.text(said), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Counting games…'), findsOneWidget);
    expect(find.text(said), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await searched(tester);
    expect(find.text(said), findsNothing);
    expect(find.text('250 games'), findsOneWidget);
  });

  group('the summary says what the master games hold', () {
    Future<void> expectSummary(
      WidgetTester tester,
      CorpusSize size,
      String summary,
    ) async {
      final databases = library(_Corpus(answer: size));
      await show(tester, databases);
      expect(find.byTooltip('$summary\n$databaseAbout'), findsOneWidget);
      final years = summary.split(' · ').skip(2).firstOrNull;
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('corpus-count'))).data,
        ['${formatGames(size.games)} games', ?years].join(' · '),
      );
    }

    testWidgets('everything known', (tester) async {
      await expectSummary(
        tester,
        (
          games: 1944320,
          unindexed: 0,
          unplaced: 0,
          bytes: 2147483648,
          firstDate: '2020.01.05',
          lastDate: '2026.12.28',
          firstIssue: 1340,
          lastIssue: 1612,
          imports: 2,
        ),
        'Master games · 2.0 GB · Jan 2020 – Dec 2026 · '
        'TWIC issues 1340–1612 · 2 PGN files imported',
      );
    });

    testWidgets('one issue, one import, one gigabyte, one month', (
      tester,
    ) async {
      await expectSummary(
        tester,
        (
          games: 5,
          unindexed: 0,
          unplaced: 0,
          bytes: 1 << 30,
          firstDate: '2026.09.01',
          lastDate: '2026.09.30',
          firstIssue: 1500,
          lastIssue: 1500,
          imports: 1,
        ),
        'Master games · 1.0 GB · Sep 2026 · TWIC issue 1500 · '
        '1 PGN file imported',
      );
    });

    testWidgets('only one readable date, in megabytes', (tester) async {
      await expectSummary(tester, (
        games: 5,
        unindexed: 0,
        unplaced: 0,
        bytes: 3 << 20,
        firstDate: '????.??.??',
        lastDate: '2026.09.30',
        firstIssue: 0,
        lastIssue: 0,
        imports: 0,
      ), 'Master games · 3.0 MB · Sep 2026');
    });

    testWidgets('years whose months cannot be read', (tester) async {
      await expectSummary(tester, (
        games: 5,
        unindexed: 0,
        unplaced: 0,
        bytes: 3 << 20,
        firstDate: '2025.13.01',
        lastDate: '2026.00.01',
        firstIssue: 0,
        lastIssue: 0,
        imports: 0,
      ), 'Master games · 3.0 MB · 2025 – 2026');
    });

    testWidgets('a year alone, and no date at all', (tester) async {
      await expectSummary(tester, (
        games: 5,
        unindexed: 0,
        unplaced: 0,
        bytes: 3 << 20,
        firstDate: '2024',
        lastDate: '',
        firstIssue: 0,
        lastIssue: 0,
        imports: 0,
      ), 'Master games · 3.0 MB · 2024');
    });

    testWidgets('a month without its day', (tester) async {
      await expectSummary(tester, (
        games: 5,
        unindexed: 0,
        unplaced: 0,
        bytes: 3 << 20,
        firstDate: '2024.05',
        lastDate: '',
        firstIssue: 0,
        lastIssue: 0,
        imports: 0,
      ), 'Master games · 3.0 MB · May 2024');
    });

    testWidgets('no readable date', (tester) async {
      await expectSummary(tester, _someGames, 'Master games · 3.0 MB');
    });
  });

  testWidgets('a row names the players with the ratings known, how the game '
      'went and when; a click puts the game on the board', (tester) async {
    final databases = library(_Corpus());
    await show(tester, databases);
    Finder says(int id, String text) => find.descendant(
      of: _row(id),
      matching: find.text(text, findRichText: true),
    );
    expect(says(0, 'White 0 – Black 0 (2300)'), findsOneWidget);
    expect(says(1, 'White 1 (2400) – Black 1 (2300)'), findsOneWidget);
    const moves = '1.e4 e5 2.Nf3 Nc6 …';
    expect(says(1, '$moves   B22 · Open'), findsOneWidget);
    // A game without an opening code leaves no gap where it would be.
    expect(says(3, '$moves   Open'), findsOneWidget);
    expect(says(1, '2026.09.27'), findsOneWidget);
    await tester.tap(_row(1));
    await tester.pump();
    expect(board.game!.id, 1);
    expect(opened, isEmpty);
    await tester.tap(find.text('Open in PGN Viewer'));
    expect(opened.single.id, 1);
  });

  testWidgets('while one game opens the button says so and opens no other', (
    tester,
  ) async {
    final corpus = _Corpus()..held = Completer();
    final databases = library(corpus);
    await show(tester, databases);
    await tester.tap(_row(1));
    await tester.pump();
    final keeping = databases.keep(_game(1));
    await tester.pump();
    expect(enabled(tester, 'Opening…'), isFalse);
    corpus.held!.complete(const CorpusRead('1. e4 *'));
    await tester.runAsync(() => keeping);
    await tester.pump();
    expect(find.text('Opening…'), findsNothing);
    expect(enabled(tester, 'Open in PGN Viewer'), isTrue);
  });

  testWidgets('Next and Previous turn the pages and keep the rules', (
    tester,
  ) async {
    final corpus = _Corpus();
    final databases = library(corpus);
    await show(tester, databases);
    await openRules(tester);
    await tester.enterText(_field(0), 'Event');
    await tester.enterText(_value(0), 'Open');
    await searched(tester);
    expect(find.text('Page 1 of 3'), findsOneWidget);
    expect(enabled(tester, 'Previous'), isFalse);
    expect(enabled(tester, 'Next'), isTrue);

    await tester.tap(find.text('Next'));
    await searched(tester);
    expect(corpus.searched.last.offset, 100);
    expect(ruleValue(corpus.searched.last, 'Event'), 'Open');
    expect(find.text('Page 2 of 3'), findsOneWidget);
    expect(_row(100), findsOneWidget);
    expect(enabled(tester, 'Previous'), isTrue);
    expect(corpus.counts.length, 1, reason: 'a page turned counts nothing');

    await tester.tap(find.text('Next'));
    await searched(tester);
    expect(find.text('Page 3 of 3'), findsOneWidget);
    expect(enabled(tester, 'Next'), isFalse, reason: 'the last page');

    await tester.tap(find.text('Previous'));
    await searched(tester);
    expect(corpus.searched.last.offset, 100);
    expect(ruleValue(corpus.searched.last, 'Event'), 'Open');
    expect(find.text('Page 2 of 3'), findsOneWidget);
  });

  testWidgets('the count says how many games the rules keep', (tester) async {
    final corpus = _Corpus()..counted = 1204;
    final databases = library(corpus);
    await show(tester, databases);
    String count() =>
        tester.widget<Text>(find.byKey(const ValueKey('corpus-count'))).data!;
    expect(count(), '250 games');
    expect(corpus.counts, isEmpty, reason: 'no rule, nothing to count');
    await tester.enterText(_player, 'Carlsen');
    await tester.pump();
    await searched(tester);
    expect(count(), '1,204 of 250 games');
  });

  testWidgets('typing a value searches once the typing rests, and from the '
      'first page', (tester) async {
    final corpus = _Corpus();
    final databases = library(corpus);
    await show(tester, databases);
    await tester.tap(find.text('Next'));
    await searched(tester);
    final before = corpus.searched.length;
    await tester.enterText(_player, 'Car');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(_player, 'Carlsen');
    await tester.pump(const Duration(milliseconds: 100));
    expect(corpus.searched.length, before, reason: 'still typing');
    await searched(tester);
    expect(corpus.searched.length, before + 1);
    expect(ruleValue(corpus.searched.last, playerField), 'Carlsen');
    expect(corpus.searched.last.offset, 0);
  });

  testWidgets('each rule is carried into the search, and Clear filters '
      'takes every one away', (tester) async {
    final corpus = _Corpus();
    final databases = library(corpus);
    await show(tester, databases);
    expect(find.text('Clear filters'), findsNothing);
    await tester.enterText(_player, 'Carlsen');
    await tester.pump();
    await openRules(tester);
    await tester.enterText(_field(0), 'ECO');
    await tester.enterText(_rule(0), 'starts with');
    await tester.enterText(_value(0), 'B2');
    await tester.pump();
    expect(_filters(1), findsOneWidget);
    await tester.tap(find.text('Add rule'));
    await tester.pump();
    expect(find.byType(ChoiceField), findsNWidgets(6));
    expect(_filters(1), findsOneWidget, reason: 'a blank row says nothing');
    await tester.ensureVisible(find.text('Strongest first'));
    await tester.tap(find.text('Strongest first'));
    await searched(tester);
    final asked = corpus.searched.last;
    expect(asked.rules.active, const [
      HeaderRule(value: 'Carlsen'),
      HeaderRule(field: 'ECO', rule: FilterRule.startsWith, value: 'B2'),
    ]);
    expect(asked.strongestFirst, isTrue);
    expect(_filters(2), findsOneWidget);
    expect(asked.rules.any, isFalse);

    await tester.ensureVisible(find.text('Any'));
    await tester.tap(find.text('Any'));
    await searched(tester);
    expect(corpus.searched.last.rules.any, isTrue);

    await tester.tap(find.text('Clear filters'));
    await searched(tester);
    final cleared = corpus.searched.last;
    expect(cleared.rules.isEmpty, isTrue);
    expect(cleared.strongestFirst, isFalse);
    expect(tester.widget<TextField>(_player).controller!.text, isEmpty);
    expect(_filters(), findsOneWidget);
    expect(find.text('Clear filters'), findsNothing);
  });

  testWidgets('a field picked sets how it is usually compared, and the '
      'database offers only the headers it keeps', (tester) async {
    final databases = library(_Corpus());
    await show(tester, databases);
    await openRules(tester);
    await tester.enterText(_field(0), 'Both ratings');
    await tester.pump();
    expect(tester.widget<TextField>(_rule(0)).controller!.text, '≥');
    await tester.enterText(_field(0), 'Castling');
    await tester.pump();
    expect(tester.widget<TextField>(_rule(0)).controller!.text, 'is');
    final fields = tester.widget<ChoiceField>(find.byType(ChoiceField).first);
    expect(fields.options, contains('Material'));
    expect(fields.options, isNot(contains('Opening')));
  });

  group('games not indexed', () {
    const unindexed = (
      games: 250,
      unindexed: 250,
      unplaced: 250,
      bytes: 3 << 20,
      firstDate: '',
      lastDate: '',
      firstIssue: 0,
      lastIssue: 0,
      imports: 0,
    );

    testWidgets('are said, with the way to index them', (tester) async {
      final databases = library(_Corpus(answer: unindexed));
      await show(tester, databases);
      expect(
        find.text(
          '250 games are not indexed. Searches for a position, material or '
          'castling skip them.',
        ),
        findsOneWidget,
      );
      expect(enabled(tester, 'Index games'), isTrue);
    });

    testWidgets('Index games reads them a batch at a time, says how many '
        'are left, and searches again when done', (tester) async {
      final corpus = _Corpus(answer: unindexed)..indexing = Completer();
      final databases = library(corpus);
      await show(tester, databases);
      await openRules(tester);
      await tester.enterText(_field(0), 'Castling');
      await tester.enterText(_value(0), 'opposite sides');
      await searched(tester);
      final searches = corpus.searched.length;

      await tester.tap(find.text('Index games'));
      await tester.pump();
      expect(find.text('Indexing games · 250 left'), findsOneWidget);
      expect(find.text('Stop'), findsOneWidget);
      expect(databases.canImport, isFalse);

      corpus.indexing!.complete();
      for (var i = 0; i < 6 && databases.indexing; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      await searched(tester);
      expect(corpus.batches, 3);
      expect(databases.size.unindexed, 0);
      expect(find.text('Indexed 250 games.'), findsOneWidget);
      expect(find.text('Index games'), findsNothing);
      expect(corpus.searched.length, greaterThan(searches));
    });

    testWidgets('while they are being indexed the table can be played from', (
      tester,
    ) async {
      final corpus = _Corpus(answer: unindexed)..indexing = Completer();
      final databases = library(corpus);
      await show(tester, databases);
      await tester.tap(find.text('Index games'));
      await tester.pump();
      final after = BoardLine(
        Fen.initial,
        lineTree(Fen.initial, const ['e4']).mainLine,
      );
      corpus.positions[after.fen.position] = (
        games: PositionGames.none,
        answer: const ExplorerAnswer(
          white: 3,
          moves: [
            ExplorerMove(uci: 'e7e5', san: '', white: 3, draws: 0, black: 0),
          ],
        ),
      );
      board.put(after);
      await searched(tester);
      expect(databases.answered, isTrue);
      final first = corpus.indexing!;
      corpus.indexing = Completer();
      first.complete();
      await searched(tester);
      expect(databases.indexing, isTrue);
      expect(databases.size.unindexed, 150);
      expect(databases.answered, isTrue);
      await tester.tap(find.text('e5'));
      await searched(tester);
      expect(board.line.moves, hasLength(2));
      final edition = databases.edition.value;
      databases.stopIndexing();
      corpus.indexing!.complete();
      await searched(tester);
      expect(databases.indexing, isFalse);
      expect(databases.edition.value, edition + 1);
    });

    testWidgets('are said in a narrow window too, whether the rules are open '
        'or not', (tester) async {
      final databases = library(_Corpus(answer: unindexed, total: 0));
      await show(tester, databases);
      await tester.binding.setSurfaceSize(const Size(760, 640));
      board.play('e2e4');
      await searched(tester);
      expect(find.text('Index games').hitTestable(), findsOneWidget);
      expect(
        find.text('No indexed games reached this position.'),
        findsOneWidget,
      );
      await openRules(tester);
      expect(find.text('Index games').hitTestable(), findsOneWidget);
      expect(find.text('Add rule'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Stop keeps the batches read and says how to go on', (
      tester,
    ) async {
      final corpus = _Corpus(answer: unindexed)..indexing = Completer();
      final databases = library(corpus);
      await show(tester, databases);
      await openRules(tester);
      await tester.enterText(_field(0), 'Material');
      await tester.enterText(_value(0), 'RP vs R');
      await searched(tester);
      await tester.tap(find.text('Index games'));
      await tester.pump();
      await tester.tap(find.text('Stop'));
      await tester.pump();
      expect(enabled(tester, 'Stop'), isFalse, reason: 'the batch finishes');
      corpus.indexing!.complete();
      for (var i = 0; i < 6 && databases.indexing; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      await searched(tester);
      expect(corpus.batches, 1);
      expect(databases.size.unindexed, 150);
      expect(find.text('Stopped. Index games again to go on.'), findsOneWidget);
      expect(enabled(tester, 'Index games'), isTrue);
    });
  });

  group('the board stands beside the games', () {
    for (final (size, name) in const [
      (Size(1280, 680), 'the usual window'),
      (Size(1920, 1040), 'a large one'),
      (Size(640, 560), 'a narrow one'),
      (Size(700, 1000), 'a tall one'),
    ]) {
      testWidgets('in $name', (tester) async {
        final databases = library(_Corpus());
        await show(tester, databases);
        await tester.binding.setSurfaceSize(size);
        await tester.pump();
        final square = tester.getRect(find.byType(BoardView));
        final list = tester.getRect(find.byType(ListView).last);
        expect(square.width, square.height);
        expect(square.width, greaterThan(size.width * 0.3));
        expect(square.right, lessThan(list.left));
        expect(list.height, greaterThan(4 * twoLineRowHeight));
        await tester.tap(_row(1));
        await tester.pump();
        expect(find.text('Open in PGN Viewer').hitTestable(), findsOneWidget);
        expect(tester.getRect(find.byType(BoardView)), square);
        expect(tester.getRect(find.byType(ListView).last), list);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('with the moves beside the games, whose table stays where it '
        'is when a game comes up under it', (tester) async {
      final corpus = _Corpus();
      corpus.positions[Fen.initial.position] = (
        games: PositionGames.none,
        answer: startAnswer,
      );
      final databases = library(corpus);
      await show(tester, databases);
      await searched(tester);
      final table = tester.getRect(find.byType(FoundMoves));
      final games = tester.getRect(find.byType(FoundGames));
      expect(table.right, lessThan(games.left));
      expect(table.top, games.top);
      final first = tester.getRect(find.byType(ExplorerMoveRow).first);
      await tester.tap(_row(1));
      await tester.pump();
      expect(tester.getRect(find.byType(ExplorerMoveRow).first), first);
      expect(tester.getRect(find.byType(FoundGames)), games);
      expect(
        tester.getRect(find.byType(ShownGame)).top,
        greaterThan(first.bottom),
      );
    });

    testWidgets('and where the two do not fit side by side, the moves are over '
        'the games and a game looked at takes their place', (tester) async {
      final databases = library(_Corpus());
      await show(tester, databases);
      await tester.binding.setSurfaceSize(const Size(700, 700));
      await tester.pump();
      expect(
        tester.getRect(find.byType(FoundMoves)).bottom,
        lessThan(tester.getRect(find.byType(FoundGames)).top),
      );
      await tester.tap(_row(1));
      await tester.pump();
      expect(find.byType(FoundMoves), findsNothing);
      expect(find.text('Open in PGN Viewer').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Back to the position (Esc)'));
      await tester.pump();
      expect(board.game, isNull);
      expect(find.byType(FoundMoves), findsOneWidget);
    });

    testWidgets('and the open rules never push the games off the page', (
      tester,
    ) async {
      final databases = library(_Corpus());
      await show(tester, databases);
      await tester.binding.setSurfaceSize(const Size(640, 560));
      await openRules(tester);
      for (var i = 0; i < 6; i++) {
        await tester.ensureVisible(find.text('Add rule'));
        await tester.tap(find.text('Add rule'));
        await tester.pump();
      }
      expect(_row(0).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('the player box', () {
    testWidgets('is the first rule, whatever rules were handed over', (
      tester,
    ) async {
      final corpus = _Corpus();
      final databases = library(corpus);
      await show(tester, databases);
      const classical = HeaderRule(
        field: gameTypeField,
        rule: FilterRule.equals,
        value: 'Classical',
      );
      await tester.runAsync(
        () => databases.search(
          const CorpusFilter(rules: GameFilter(rules: [classical])),
        ),
      );
      await tester.pump();
      expect(tester.widget<TextField>(_player).controller!.text, isEmpty);
      expect(_filters(1), findsOneWidget);
      await tester.enterText(_player, 'Carlsen');
      await searched(tester);
      expect(corpus.searched.last.rules.active, const [
        HeaderRule(value: 'Carlsen'),
        classical,
      ]);
      expect(_filters(1), findsOneWidget);
    });

    testWidgets('says who is searched for when another part of the app asks', (
      tester,
    ) async {
      final databases = library(_Corpus());
      await show(tester, databases);
      await tester.runAsync(
        () => databases.search(
          const CorpusFilter(
            rules: GameFilter(rules: [HeaderRule(value: 'Anand')]),
          ),
        ),
      );
      await tester.pump();
      expect(tester.widget<TextField>(_player).controller!.text, 'Anand');
    });

    testWidgets('leaves a second player in a row of the rules, where it was '
        'typed', (tester) async {
      final corpus = _Corpus();
      final databases = library(corpus);
      await show(tester, databases);
      await openRules(tester);
      await tester.enterText(_field(0), 'Player');
      await tester.enterText(_value(0), 'Caruana');
      await searched(tester);
      expect(tester.widget<TextField>(_player).controller!.text, isEmpty);
      expect(tester.widget<TextField>(_value(0)).controller!.text, 'Caruana');
      await tester.enterText(_player, 'Carlsen');
      await searched(tester);
      expect(corpus.searched.last.rules.active.map((rule) => rule.value), [
        'Carlsen',
        'Caruana',
      ]);
      await tester.tap(find.byTooltip('Remove this rule'));
      await searched(tester);
      expect(corpus.searched.last.rules.active, const [
        HeaderRule(value: 'Carlsen'),
      ]);
    });
  });

  testWidgets('a row calls the players by surname, and says the whole names '
      'on hover', (tester) async {
    final databases = library(_NamedCorpus());
    await show(tester, databases);
    expect(find.text('Carlsen (2830) – Polgar J (2675)'), findsOneWidget);
    expect(find.text('Polgar S (2560) – Carlsen (2830)'), findsOneWidget);
    expect(find.text('½-½'), findsNWidgets(2));
    expect(
      find.byTooltip('Magnus Carlsen – Judit Polgar\n2026.09.27 · Open · B22'),
      findsOneWidget,
    );
    await tester.tap(_row(1));
    await tester.pump();
    expect(
      find.text('Magnus Carlsen (2830) – Judit Polgar (2675)'),
      findsOneWidget,
    );
  });

  testWidgets('the table is the explorer’s, over the games found: a click '
      'plays the move and searches there, and the rows wait dimmed', (
    tester,
  ) async {
    final corpus = _Corpus();
    corpus.positions[Fen.initial.position] = (
      games: PositionGames.none,
      answer: startAnswer,
    );
    final databases = library(corpus);
    await show(tester, databases);
    await searched(tester);
    expect(find.text('e4'), findsOneWidget);
    expect(find.text('180 · 60%'), findsOneWidget);
    corpus.looking = Completer();
    await tester.tap(find.text('e4'));
    await tester.pump();
    expect(databases.answered, isFalse);
    expect(databases.position.value, contains('4P3'));
    expect(board.line.last!.san, 'e4');
    await tester.tap(find.text('d4'), warnIfMissed: false);
    expect(board.line.moves, hasLength(1), reason: 'of the last position');
    corpus.looking!.complete();
    await searched(tester);
    expect(databases.answered, isTrue);
    expect(find.text('d4'), findsNothing);
  });

  testWidgets('a row says how its game went on from the position', (
    tester,
  ) async {
    final corpus = _Corpus(total: 1);
    final after = lineTree(Fen.initial, ['e4', 'e5', 'Nf3']).mainLine;
    corpus.positions[after.last.fen.position] = (
      games: PositionGames(
        Int32List.fromList([0]),
        Uint16List.fromList([3]),
        Uint16List.fromList([0]),
        Uint8List.fromList([0]),
      ),
      answer: ExplorerAnswer.empty,
    );
    final databases = library(corpus);
    await show(tester, databases);
    board.put(BoardLine(Fen.initial, after));
    await searched(tester);
    Finder says(String moves) => find.textContaining(moves, findRichText: true);
    expect(says('2...Nc6 3.Bb5 a6 4.Ba4 …'), findsOneWidget);
    // Three moves of each side where the row has the room.
    await tester.binding.setSurfaceSize(const Size(1900, 900));
    await tester.pump();
    expect(says('2...Nc6 3.Bb5 a6 4.Ba4 Nf6'), findsOneWidget);
    await tester.tap(_row(0));
    await tester.pump();
    expect(board.line.last!.san, 'Nf3');
  });

  testWidgets('an import that clears the filters shows Strongest first off '
      'again', (tester) async {
    final databases = library(_Corpus(imports: true));
    await show(tester, databases);
    await openRules(tester);
    await tester.tap(find.text('Strongest first'));
    await searched(tester);
    expect(databases.filter.strongestFirst, isTrue);
    unawaited(databases.importFile());
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(databases.message, 'Imported 5 games · 0 skipped.');
    expect(databases.filter.strongestFirst, isFalse);
    expect(
      tester.widget<ToggleChip>(find.byType(ToggleChip)).selected,
      isFalse,
    );
  });

  group('an empty database is only the way to fill it', () {
    testWidgets('with TWIC offered', (tester) async {
      final databases = library(
        _Corpus(total: 0, answer: emptyCorpus),
        download: TwicDownload('/master_games.db'),
      );
      await show(tester, databases);
      expect(
        find.widgetWithText(FilledButton, 'Download TWIC…'),
        findsOneWidget,
      );
      expect(enabled(tester, 'Import PGN…'), isTrue);
      for (final dead in [BoardView, SearchField, FoundMoves, FoundGames]) {
        expect(find.byType(dead), findsNothing);
      }
    });

    testWidgets('without TWIC', (tester) async {
      final databases = library(_Corpus(total: 0, answer: emptyCorpus));
      await show(tester, databases);
      expect(find.widgetWithText(FilledButton, 'Import PGN…'), findsOneWidget);
      expect(find.text('Download TWIC…'), findsNothing);
    });

    testWidgets('and an import says that it runs', (tester) async {
      final databases = library(_Corpus(total: 0, answer: emptyCorpus));
      await show(tester, databases);
      await tester.tap(find.text('Import PGN…'));
      await tester.pump();
      expect(find.text('Importing games…'), findsOneWidget);
      expect(enabled(tester, 'Import PGN…'), isFalse);
    });

    testWidgets('once it has games the page is up', (tester) async {
      final corpus = _Corpus(answer: emptyCorpus);
      final databases = library(corpus);
      await show(tester, databases);
      expect(find.byType(BoardView), findsNothing);
      corpus.answer = _someGames;
      await tester.runAsync(databases.refresh);
      await tester.pump();
      expect(find.byType(BoardView), findsOneWidget);
      expect(_row(1), findsOneWidget);
    });
  });

  group('an empty list says why', () {
    testWidgets('when the filters match nothing', (tester) async {
      final databases = library(_Corpus(total: 0));
      await show(tester, databases);
      await tester.enterText(_player, 'Magnus Carlsen');
      await searched(tester);
      expect(
        find.text('No games of “Magnus Carlsen”. Try the surname alone.'),
        findsOneWidget,
      );
      await openRules(tester);
      await tester.enterText(_value(0), '2020');
      await searched(tester);
      expect(find.text('No games match these filters.'), findsOneWidget);
    });
  });

  testWidgets('an import under way says so and holds the page still', (
    tester,
  ) async {
    final databases = library(
      _Corpus(),
      download: TwicDownload('/master_games.db'),
    );
    await show(tester, databases);
    expect(databases.canImport, isTrue);
    expect(databases.canDownload, isTrue);
    unawaited(databases.importFile());
    await tester.pump();
    expect(find.text('Importing games…'), findsOneWidget);
    expect(databases.canImport, isFalse);
    expect(databases.canDownload, isFalse);
    expect(enabled(tester, 'Next'), isFalse);
    await tester.tap(_row(1));
    expect(board.game, isNull);
  });

  testWidgets('with no database to keep there is nothing to import into', (
    tester,
  ) async {
    final databases = library(_Corpus(), path: null);
    await show(tester, databases);
    expect(enabled(tester, 'Import PGN…'), isFalse);
  });

  testWidgets('Storage says it is measuring until the first sizes come, and '
      'lists only the stores that hold something', (tester) async {
    final sizes = Completer<List<StoreUsage>>();
    final databases = library(
      _Corpus(),
      places: (support: '/support', derived: const [], stores: const []),
      measure: (_) => sizes.future,
    );
    await show(tester, databases);
    unawaited(databases.measure());
    await openStorage(tester, databases);
    expect(find.text('Storage · measuring…'), findsOneWidget);
    sizes.complete(const [
      (name: 'Master games', path: '/m', bytes: 2048, removable: true),
      (name: 'Explorer', path: '/e', bytes: 0, removable: true),
      (name: 'Repertoires', path: '/r', bytes: 1, removable: false),
    ]);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text('Storage · 2.0 KB'), findsOneWidget);
    expect(find.byKey(const ValueKey('store-Master games')), findsOneWidget);
    expect(find.byKey(const ValueKey('store-Repertoires')), findsOneWidget);
    expect(find.byKey(const ValueKey('store-Explorer')), findsNothing);
  });

  testWidgets('deleting a leftover copy and deleting a database are each '
      'explained before they are done', (tester) async {
    final databases = library(
      _Corpus(),
      places: (support: '/support', derived: const [], stores: const []),
      measure: (_) async => const [
        (name: 'Master games', path: '/m', bytes: 2048, removable: true),
        (
          name: 'Leftover master_games.db.bak',
          path: '/l',
          bytes: 1024,
          removable: true,
        ),
      ],
    );
    await show(tester, databases);
    await tester.runAsync(databases.measure);
    await tester.pump();
    await openStorage(tester, databases);
    expect(find.text('Storage · 3.0 KB'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete Leftover master_games.db.bak…'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'A copy left beside a database the app rebuilds. '
        'Deleting it frees 1.0 KB.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Delete Master games…'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Frees 2.0 KB. Download TWIC'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('while one store is being deleted no other can be', (
    tester,
  ) async {
    final databases = library(
      _Corpus(),
      places: (support: '/support', derived: const [], stores: const []),
      measure: (_) async => const [
        (name: 'Master games', path: '/m', bytes: 2048, removable: true),
        (name: 'Explorer', path: '/e', bytes: 1024, removable: true),
      ],
    );
    await show(tester, databases);
    await tester.runAsync(databases.measure);
    await tester.pump();
    await openStorage(tester, databases);
    expect(find.text('Storage · 3.0 KB'), findsOneWidget);
    bool deletable(String name) =>
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('Delete $name…'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed !=
        null;
    expect(deletable('Master games'), isTrue);
    await tester.tap(find.byTooltip('Delete Explorer…'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pump();
    expect(databases.removing, '/e');
    expect(deletable('Master games'), isFalse);
    for (var i = 0; i < 100 && databases.removing != null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(deletable('Master games'), isTrue);
  });
}
