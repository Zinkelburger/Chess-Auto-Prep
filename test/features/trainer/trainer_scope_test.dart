import 'dart:async';

import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/trainer/trainer.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_scope.dart';
import 'package:chess_auto_prep/features/trainer/training_selection.dart';
import 'package:chess_auto_prep/storage/book_file.dart';
import 'package:chess_auto_prep/storage/book_list.dart';
import 'package:chess_auto_prep/storage/book_snapshot.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_repository.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/book/books.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_catalog.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/scripted_files.dart';
import '../../support/scripted_progress.dart';
import '../../support/scripted_store.dart';
import '../../support/session_fixture.dart';

const _text = '// Color: White\n\n[Event "Line"]\n\n1. e4 e5 2. Nf3 *';

void main() {
  late SessionFixture session;
  late ScriptedFiles chapters;
  late ScriptedProgress progress;
  late EngineAnalysis analysis;
  late Books books;
  late _HeldBooks bookStore;
  late RepertoireCatalog catalog;
  late Trainer trainer;

  setUp(() async {
    session = await openSession(_text);
    chapters = ScriptedFiles(
      listing: Repertoires([
        folder('KID', ['Main', 'Other']),
      ]),
    );
    session.store.documents[ref('KID', 'Other')] = Opened(
      _text,
      scriptedRevision(_text),
    );
    progress = ScriptedProgress();
    analysis = EngineAnalysis(
      session.session,
      () async => const StartFailed('test'),
    );
    bookStore = _HeldBooks();
    books = Books(store: bookStore, root: '/repertoires');
    await books.load();
    catalog = RepertoireCatalog(files: chapters, root: '/repertoires');
    await catalog.refresh();
    trainer = Trainer(
      session: session.session,
      chapters: ScopeReader(files: chapters, documents: session.store),
      files: progress,
      analysis: analysis,
      catalog: catalog,
      time: (now: () => DateTime.utc(2026), jitter: () => 0),
      books: books,
    );
  });

  /// Train comes up over the open chapter, and [scope] is chosen there.
  void train(TrainScope scope) => trainer.selection
    ..enter(session.session.source)
    ..choose(scope);

  tearDown(() {
    trainer.dispose();
    catalog.dispose();
    books.dispose();
    analysis.dispose();
    session.dispose();
  });

  test(
    'a line sent to train skips model games, excluded lines and other starts',
    () async {
      const text = '''
// Color: White

[Event "Playable"]
[LineID "play"]

1. e4 e5 2. Nf3 *

[Event "Model"]
[ModelGameResult "1-0"]

1. e4 *

[Event "Excluded"]
[LineID "excluded"]

1. e4 c5 *

[Event "Different start"]
[SetUp "1"]
[FEN "rnbqkbnr/1ppppppp/p7/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 2"]

2. e4 *
''';
      session.externalEdit(text);
      await session.session.reloadFromDisk();
      final key = (source: session.ref.path, id: 'excluded');
      progress.reviews[key] = Review(
        key: key,
        lineName: 'Excluded',
        excluded: true,
      );
      expect(await trainer.trainLineThrough(['e4']), isTrue);
      expect(trainer.lesson!.line.key.id, 'play');
    },
  );

  test('a late prefix request cannot replace the newer lesson', () async {
    const text =
        '$_text\n\n[Event "Queen pawn"]\n[LineID "queen"]\n\n1. d4 d5 *';
    session.externalEdit(text);
    await session.session.reloadFromDisk();
    train(TrainScope.repertoire);
    await trainer.reload();
    final older = trainer.trainLineThrough(['e4']);
    final newer = trainer.trainLineThrough(['d4']);
    expect(await newer, isTrue);
    expect(trainer.lesson!.line.key.id, 'queen');
    expect(await older, isFalse);
    expect(trainer.lesson!.line.key.id, 'queen');
  });

  test('an unreadable chapter is left out and the rest are trained', () {
    fakeAsync((clock) {
      session.store.documents[ref('KID', 'Other')] = const Unreadable(
        'disk denied',
      );
      train(TrainScope.repertoire);
      clock.flushMicrotasks();
      final ready = trainer.state as TrainerReady;
      expect(ready.chapters.map((c) => c.ref.name), ['Main']);
    });
  });

  test('a repertoire list that cannot be read is said so, and the open '
      'chapter is still trained', () {
    fakeAsync((clock) {
      chapters.listing = const RepertoiresUnreadable('folder denied');
      train(TrainScope.repertoire);
      clock.flushMicrotasks();
      expect(trainer.state, isA<TrainerFailed>());
      trainer.selection.choose(TrainScope.chapter);
      clock.flushMicrotasks();
      final ready = trainer.state as TrainerReady;
      expect(ready.chapters.map((c) => c.ref.name), ['Main']);
    });
  });

  test(
    'reloading a populated training book reports a catalog read failure',
    () {
      fakeAsync((clock) {
        train(TrainScope.book);
        clock.flushMicrotasks();
        expect((trainer.state as TrainerReady).chapters, hasLength(2));
        chapters.listing = const RepertoiresUnreadable('folder denied');
        unawaited(trainer.reload());
        clock.flushMicrotasks();
        expect(trainer.state, isA<TrainerFailed>());
      });
    },
  );

  test('a chapter of another repertoire coming up on the board is what is '
      'trained, and then its repertoire', () {
    fakeAsync((clock) {
      final benko = ref('benko', 'Other');
      session.store.documents[benko] = Opened(_text, scriptedRevision(_text));
      chapters.listing = Repertoires([
        folder('KID', ['Main', 'Other']),
        folder('benko', ['Other']),
      ]);
      unawaited(catalog.refresh());
      train(TrainScope.repertoire);
      clock.flushMicrotasks();
      expect((trainer.state as TrainerReady).chapters, hasLength(2));
      unawaited(session.session.open(benko));
      clock.flushMicrotasks();
      trainer.selection.enter(benko);
      expect(trainer.selection.scope, TrainScope.chapter);
      expect(trainer.selection.chapter, benko);
      trainer.selection.choose(TrainScope.repertoire);
      clock.flushMicrotasks();
      expect((trainer.state as TrainerReady).chapters.map((c) => c.ref), [
        benko,
      ]);
    });
  });

  test('a change under the repertoire being trained reads it again; one '
      'elsewhere does not', () {
    fakeAsync((clock) {
      final benko = ref('benko', 'Other');
      session.store.documents[benko] = Opened(_text, scriptedRevision(_text));
      chapters.listing = Repertoires([
        folder('KID', ['Main', 'Other']),
        folder('benko', ['Other']),
      ]);
      final repository = DocumentRepository(session.store);
      addTearDown(repository.dispose);
      final catalog = RepertoireCatalog(
        files: chapters,
        documents: repository,
        root: '/repertoires',
      );
      addTearDown(catalog.dispose);
      unawaited(catalog.refresh());
      clock.flushMicrotasks();
      final watching = Trainer(
        session: session.session,
        chapters: ScopeReader(files: chapters, documents: session.store),
        files: progress,
        analysis: analysis,
        catalog: catalog,
        time: (now: () => DateTime.utc(2026), jitter: () => 0),
        books: books,
      );
      addTearDown(watching.dispose);
      watching.selection
        ..enter(session.ref)
        ..choose(TrainScope.repertoire);
      clock.flushMicrotasks();
      final reads = progress.reads;

      unawaited(
        repository.save(
          benko,
          '$_text\n',
          expected: scriptedRevision(_text),
          scope: const WholeDocument(),
        ),
      );
      clock.flushMicrotasks();
      expect(progress.reads, reads, reason: 'another repertoire changed');

      const slav = '$_text\n\n[Event "Slav"]\n\n1. d4 d5 2. c4 c6 *\n';
      unawaited(
        repository.save(
          ref('KID', 'Other'),
          slav,
          expected: scriptedRevision(_text),
          scope: const WholeDocument(),
        ),
      );
      clock.flushMicrotasks();
      expect(progress.reads, reads + 1);
      expect(
        (watching.state as TrainerReady).lines.map((l) => l.name),
        contains('Slav'),
      );
    });
  });

  test('progress read again twice waits for the change being written', () {
    fakeAsync((clock) {
      progress.takes = const Duration(milliseconds: 100);
      trainer.show();
      clock.flushMicrotasks();
      final state = trainer.state as TrainerReady;
      unawaited(state.progress.mark(state.lines, known: true));
      clock.flushMicrotasks();
      unawaited(trainer.reload());
      unawaited(trainer.reload());
      clock.elapse(const Duration(seconds: 1));
      final again = trainer.state as TrainerReady;
      expect(progress.reviews, hasLength(1));
      expect(again.progress.reviews, progress.reviews);
      expect(trainer.queues.untrained.length, 0);
    });
  });

  test('a book being trained follows an edit of the book, and only then', () {
    fakeAsync((clock) {
      final kid = (chapters.listing as Repertoires).folders.single;
      trainer.show();
      clock.flushMicrotasks();
      final reads = progress.reads;
      books.setChapter(books.chosen!, kid, ref('KID', 'Other'), false);
      clock.flushMicrotasks();
      expect(
        progress.reads,
        reads,
        reason: 'the chapter is trained, not the book',
      );

      train(TrainScope.book);
      clock.flushMicrotasks();
      expect((trainer.state as TrainerReady).chapters.map((c) => c.ref.name), [
        'Main',
      ]);
      books.setChapter(books.chosen!, kid, ref('KID', 'Other'), true);
      clock.flushMicrotasks();
      expect((trainer.state as TrainerReady).chapters.map((c) => c.ref.name), [
        'Main',
        'Other',
      ]);
    });
  });

  test('a book whose last edit did not save is still trained', () {
    fakeAsync((clock) {
      bookStore.fail = true;
      books.rename(books.chosen!, 'Retained name');
      train(TrainScope.book);
      clock.flushMicrotasks();
      expect(books.canRetry, isTrue);
      final ready = trainer.state as TrainerReady;
      expect(ready.chapters.map((c) => c.ref.name), ['Main', 'Other']);
      bookStore.fail = false;
      unawaited(trainer.reload());
      clock.flushMicrotasks();
      expect(books.canRetry, isFalse);
      expect(bookStore.value.activeBook!.name, 'Retained name');
      expect(trainer.state, isA<TrainerReady>());
    });
  });

  test('lines picked out of the book are asked for among those that can be '
      'trained, due or not, and are what is trained', () async {
    const text =
        '// Color: White\n\n[Event "A"]\n[LineID "a"]\n\n1. e4 e5 *\n\n'
        '[Event "B"]\n[LineID "b"]\n\n1. d4 d5 *\n\n'
        '[Event "Model"]\n[ModelGameResult "1-0"]\n\n1. c4 *\n';
    session.store.documents[ref('KID', 'Other')] = Opened(
      text,
      scriptedRevision(text),
    );
    final offered = <String>[];
    final started = await trainer.startChosen((book) {
      offered.addAll([
        for (final line in book)
          if (line.key.source == ref('KID', 'Other').path) line.name,
      ]);
      return [book.lastWhere((line) => line.name == 'B')];
    });
    expect(started, isTrue);
    expect(offered, ['A', 'B']);
    expect(trainer.lesson!.line.name, 'B');
    expect([for (final key in trainer.selection.picked) key.id], ['b']);
    expect(await trainer.startChosen((_) => const []), isFalse);
  });

  test('a book edit still being written does not hold training up', () {
    fakeAsync((clock) {
      bookStore.hold = Completer<void>();
      books.rename(books.chosen!, 'Uncommitted');
      train(TrainScope.book);
      clock.flushMicrotasks();
      expect(trainer.state, isA<TrainerReady>());
      bookStore.hold!.complete();
      clock.flushMicrotasks();
      expect(trainer.state, isA<TrainerReady>());
    });
  });
}

final class _HeldBooks implements BookStore {
  BookList value = const BookList(
    active: 'a',
    books: [
      Book(id: 'a', name: 'A', repertoires: {'KID'}),
    ],
  );
  Completer<void>? hold;
  bool fail = false;

  @override
  Future<BookList> read() async => value;
  @override
  Future<BookSnapshot> snapshot() async => BookSnapshot(value: value);
  @override
  Future<BookSnapshot> write(BookList books) async {
    await hold?.future;
    if (fail) throw StateError('book write failed');
    value = books;
    return BookSnapshot(value: books);
  }
}
