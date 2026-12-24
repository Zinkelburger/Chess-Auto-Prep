// A paused sitting over real files: whatever the app does to the repertoire
// meanwhile, the sitting goes on over what the files give now, and every
// grade lands on the line it was given for.
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/training/drill.dart';
import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/features/library/library.dart';
import 'package:chess_auto_prep/features/trainer/lesson.dart';
import 'package:chess_auto_prep/features/trainer/trainer.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_selection.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/training_progress.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/store_fixture.dart';
import '../support/native_window_fixture.dart';
import '../workspace/gap_hunt_test.dart' show TwoPositions;

String _line(String name, String id, String moves, {String? chapter}) =>
    '[Event "$name"]\n'
    '${chapter == null ? '' : '[ChapterName "$chapter"]\n'}'
    '[LineID "$id"]\n\n$moves *\n\n';

const _side = '// Color: White\n\n';
final _course =
    _side +
    _line('Ruy', 'ruy', '1. e4 e5 2. Nf3 Nc6 3. Bb5', chapter: 'Open') +
    _line('Italian', 'italian', '1. e4 e5 2. Nf3 Nc6 3. Bc4', chapter: 'Open') +
    _line('Gambit', 'gambit', '1. d4 d5 2. c4', chapter: 'Closed');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StoreFixture disk;
  late NativeWindowFixture app;
  setUp(() async {
    disk = await StoreFixture.create();
    app = NativeWindowFixture(disk, policy: TwoPositions());
  });
  tearDown(() async {
    app.dispose();
    await disk.dispose();
  });

  Trainer trainer() => app.parts.training.lines;
  DocumentSession session() => app.parts.session;
  Library library() => app.parts.documents.library;
  ChapterRef at(String path, [String? section]) =>
      ChapterRef.at(disk.ref('repertoires/$path').path, section: section);

  /// Waits out the writes and reads an edit starts.
  Future<void> settled() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(trainer().state, isNot(isA<TrainerLoading>()));
  }

  Future<void> saved() async {
    await app.parts.saver.flush();
    expect(app.parts.saver.settled, isTrue);
    await settled();
  }

  /// A review of every line of [scope], with [open] on the board, paused as
  /// the card is turned to Edit.
  Future<Lesson> pausedReview(
    ChapterRef open, {
    TrainScope scope = TrainScope.repertoire,
  }) async {
    await app.ready();
    await session().open(open);
    trainer().selection
      ..enter(open)
      ..choose(scope);
    await trainer().reload();
    final ready = trainer().state as TrainerReady;
    expect(
      await ready.progress.mark(ready.lines, known: true),
      isA<ProgressWritten>(),
    );
    trainer().selection.update(
      trainer().options.copyWith(
        reviewAll: true,
        replyMillis: 200,
        replayMistakes: false,
      ),
    );
    trainer().review();
    final lesson = trainer().lesson!;
    trainer().suspend();
    return lesson;
  }

  NodePath pathOf(List<String> sans) {
    var path = const NodePath.root();
    var children = session().tree!.children;
    for (final san in sans) {
      final at = children.indexWhere((node) => node.san == san);
      expect(at, isNot(-1), reason: san);
      path = path.child(at);
      children = children[at].children;
    }
    return path;
  }

  void edit(List<String> sans, String uci) {
    session().cursor.goTo(pathOf(sans));
    session().playMove(uci);
    expect(session().refusedEdit, isNull);
  }

  /// Plays [moves] as they are asked for, waiting out what goes on between.
  Future<void> playOut(Lesson lesson, List<String> moves) async {
    Future<void> asked() async {
      for (var i = 0; i < 400; i++) {
        if (lesson.drill.stage is Showing) lesson.next();
        if (lesson.drill.stage is Asking || lesson.state is SittingOver) return;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    for (final uci in moves) {
      await asked();
      lesson.play(uci);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    for (var i = 0; i < 400 && lesson.state is! SittingOver; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Review? review(String id) => (trainer().state as TrainerReady)
      .progress
      .reviews
      .values
      .where((r) => r.key.id == id)
      .firstOrNull;

  test('a move written into a course file leaves the lesson paused', () async {
    await disk.put(at('KID/Course.pgn'), _course);
    final lesson = await pausedReview(at('KID/Course.pgn', 'Open'));
    edit(['e4', 'e5', 'Nf3'], 'g8f6');
    await saved();
    expect(trainer().lesson, same(lesson));
    trainer().resume();
    expect(lesson.suspended, isFalse);
    expect(lesson.left, 2);
  });

  test('a chapter of its file renamed leaves the lesson paused', () async {
    await disk.put(at('KID/Course.pgn'), _course);
    final lesson = await pausedReview(at('KID/Course.pgn', 'Open'));
    await library().renameChapter(at('KID/Course.pgn', 'Closed'), 'Queen');
    await settled();
    expect(trainer().lesson, same(lesson));
  });

  test('a chapter file being trained renamed leaves the lesson paused, and '
      'its grades land on the renamed lines', () async {
    await disk.put(
      at('KID/Main.pgn'),
      _side + _line('Ruy', 'ruy', '1. e4 e5 2. Nf3'),
    );
    final lesson = await pausedReview(
      at('KID/Main.pgn'),
      scope: TrainScope.chapter,
    );
    await library().renameChapter(at('KID/Main.pgn'), 'Spanish');
    await settled();
    expect(trainer().lesson, same(lesson));
    trainer().resume();
    await playOut(lesson, ['d2d4', 'e2e4', 'g1f3', 'e2e4']);
    expect(lesson.state, isA<SittingOver>());
    expect(review('ruy')!.key.source, at('KID/Spanish.pgn').path);
    expect(review('ruy')!.fails, 1);
    expect(review('ruy')!.passes, 1, reason: 'it came round again');
  });

  group('a line corrected on Edit', () {
    const ref = 'KID/Main.pgn';
    setUp(
      () => disk.put(
        at(ref),
        _side +
            _line('Ruy', 'ruy', '1. e4 e5 2. Nf3 Nc6 3. Bb5') +
            _line('Sicilian', 'sicilian', '1. e4 c5 2. Nf3'),
      ),
    );

    test('is asked as the file has it now', () async {
      final lesson = await pausedReview(at(ref));
      expect(lesson.line.key.id, 'ruy');
      expect(
        deleteFrom(session(), pathOf(['e4', 'e5', 'Nf3', 'Nc6', 'Bb5'])),
        isNull,
      );
      edit(['e4', 'e5', 'Nf3', 'Nc6'], 'f1c4');
      await saved();
      trainer().resume();
      expect(trainer().lesson, same(lesson));
      await playOut(lesson, ['e2e4', 'g1f3', 'f1c4', 'e2e4', 'g1f3']);
      expect(lesson.recap.misses, isEmpty);
      expect(lesson.state, isA<SittingOver>());
      expect(review('ruy')!.lastRating, 'good');
    });

    test('and one deleted there is not asked', () async {
      final lesson = await pausedReview(at(ref));
      expect(deleteLine(session(), 1), isNull);
      await saved();
      trainer().resume();
      expect(lesson.left, 0);
      expect(deleteLine(session(), 0), isNull);
    });

    test('a note written there is under the move', () async {
      final lesson = await pausedReview(at(ref));
      expect(session().setComment(pathOf(['e4']), 'Best by test'), isTrue);
      await saved();
      trainer().resume();
      expect(lesson.line.moves.first.comment, contains('Best by test'));
    });
  });
}
