// The ways into training and out of it: the switch at the foot of the card,
// what the list starts, a line read only when it opened, a course imported
// and trained whole, and a lesson studied on the Analysis tab, with the
// engine on only on Train, and not at all once the lesson is gone.
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/mode_view.dart';
import 'package:chess_auto_prep/app/repertoire_views.dart';
import 'package:chess_auto_prep/app/train_doors.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_selection.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/reading/edit_switch.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/repertoire_sides.dart';
import '../support/scripted_files.dart';
import '../support/scripted_store.dart';
import '../support/window_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WindowFixture w;
  late TrainingView training;
  late RepertoiresView building;
  late ValueNotifier<bool> editing;
  late TrainDoors doors;
  ModeView view() => w.requests.training ? training : building;

  setUp(() async {
    w = WindowFixture();
    await w.library.refresh();
    await w.requests.open(kidMain);
    w.requests.toTrain();
    w.lineTrainer.selection.enter(kidMain);
    editing = ValueNotifier(false);
    doors = TrainDoors(
      requests: w.requests,
      workspace: w.parts.workspace,
      trainer: w.lineTrainer,
      editing: editing,
      view: view,
      mounted: () => true,
    );
    training = TrainingView(
      w.parts.workspace,
      w.requests,
      w.parts.documents,
      w.parts.training,
      () => doors,
    );
    building = RepertoiresView(
      w.parts.workspace,
      w.requests,
      w.parts.documents,
      w.parts.training,
      editing,
      () => doors,
    );
  });
  tearDown(() {
    training.dispose();
    building.dispose();
    editing.dispose();
    w.dispose();
  });

  group('the switch', () {
    test(
      'turns to Train and back to either side, the chapter staying up',
      () async {
        await doors.turn(CardSide.edit);
        expect((w.requests.training, editing.value), (false, true));
        await doors.turn(CardSide.read);
        expect((w.requests.training, editing.value), (false, false));
        await doors.turn(CardSide.train);
        expect(w.requests.training, isTrue);
        expect(w.session.source, kidMain);
        expect(w.requests.backTo?.mode, isNot(Mode.repertoires));
      },
    );

    test('does nothing from another mode', () async {
      w.requests.switchTo(Mode.study);
      await doors.turn(CardSide.train);
      expect(w.requests.mode, Mode.study);
    });
  });

  test('a repertoire trained from the list is trained whole', () async {
    final benko = w.library.repertoires.firstWhere((r) => r.name == 'benko');
    doors.trainRepertoire(benko);
    expect(w.lineTrainer.selection.repertoire, benko);
    expect(w.lineTrainer.selection.scope, TrainScope.repertoire);
    expect(w.session.source, kidMain, reason: 'nothing else opens');
  });

  test(
    'a repertoire trained while a sitting waits shows that sitting',
    () async {
      await w.lineTrainer.reload();
      w.lineTrainer.learn();
      final lesson = w.lineTrainer.lesson;
      w.requests.train(false);
      doors.trainRepertoire(
        w.library.repertoires.firstWhere((r) => r.name == 'benko'),
      );
      expect(w.requests.training, isTrue);
      expect(w.lineTrainer.lesson, same(lesson));
      expect(w.lineTrainer.selection.repertoire?.name, 'KID');
    },
  );

  test('a line that does not open leaves the card as it was', () async {
    final gone = ref('KID', 'Gone');
    await doors.readLine((
      ref: gone,
      game: null,
      sans: const ['c5'],
      place: ReadIn.moves,
    ));
    expect(w.requests.training, isTrue);
    expect(training.tabs.selected, WorkspaceTab.train);
  });

  test(
    'a line read is on the board on Read or Edit, with its moves up',
    () async {
      building.tabs.show(WorkspaceTab.notes);
      await doors.readLine((
        ref: kidMain,
        game: null,
        sans: const ['c5'],
        place: ReadIn.moves,
      ));
      expect(w.requests.training, isFalse);
      expect(building.tabs.selected, WorkspaceTab.moves);
      expect(w.session.cursor.currentMove?.san, 'c5');
    },
  );

  test('the place of a mistake is shown without leaving Train or changing '
      'what is trained', () async {
    w.lineTrainer.selection.choose(TrainScope.repertoire);
    await doors.readLine((
      ref: benkoMain,
      game: null,
      sans: const [],
      place: ReadIn.board,
    ));
    expect(w.requests.training, isTrue);
    expect(w.session.source, benkoMain);
    w.lineTrainer.selection.enter(w.session.source);
    expect(w.lineTrainer.selection.repertoire?.name, 'KID');
    expect(w.lineTrainer.selection.scope, TrainScope.repertoire);
  });

  group('lines picked out of the book', () {
    test('are trained over the book and stay ticked', () async {
      await doors.trainChosen((book) => [book.last]);
      final trainer = w.lineTrainer;
      expect(trainer.selection.scope, TrainScope.book);
      expect(trainer.selection.choosing, isTrue);
      expect(trainer.selection.picked, {trainer.lesson!.line.key});
      expect(w.requests.status.text, isNull);
    });

    test('while a sitting waits, that sitting comes up instead', () async {
      await w.lineTrainer.reload();
      w.lineTrainer.learn();
      final lesson = w.lineTrainer.lesson;
      w.requests.switchTo(Mode.players);
      await doors.trainChosen((book) => [book.last]);
      expect(w.requests.training, isTrue);
      expect(w.lineTrainer.lesson, same(lesson));
      expect(w.lineTrainer.selection.picked, isEmpty);
    });

    test('none of which can be trained, says so and starts nothing', () async {
      var asked = 0;
      await doors.trainChosen((book) {
        asked++;
        return const [];
      });
      expect(asked, 1);
      expect(w.lineTrainer.lesson, isNull);
      expect(
        w.requests.status.text,
        'Your book has only model games or paused lines there.',
      );
    });

    test('left before the book is read, starts nothing and says '
        'nothing', () async {
      final training = doors.trainChosen((book) => const []);
      w.requests.switchTo(Mode.study);
      await training;
      expect(w.lineTrainer.lesson, isNull);
      expect(w.requests.status.text, isNull);
    });
  });

  group('a course', () {
    const course = '[Event "Italian"]\n[Result "*"]\n\n1. e4 e5 2. Nf3 Nc6 *\n';

    void offer() {
      w.libraryPicker.answer = '/downloads/Italian.pgn';
      w.store.documents[const DocumentRef('/downloads/Italian.pgn')] = Opened(
        course,
        scriptedRevision(course),
        readOnly: 'outside Documents',
      );
      w.chapterFiles.listing = Repertoires([
        folder('benko', ['Main']),
        folder('KID', ['Main']),
        folder('Italian', ['Main']),
      ]);
    }

    test('not chosen, changes nothing', () async {
      final scope = w.lineTrainer.selection.scope;
      await doors.importCourse();
      expect(w.lineTrainer.selection.scope, scope);
      expect(w.session.source, kidMain);
    });

    test('is trained whole, its first chapter on the board', () async {
      offer();
      await doors.importCourse();
      await pumpEventQueue();
      expect(w.session.source?.path, '/repertoires/Italian/Main.pgn');
      expect(w.lineTrainer.selection.repertoire?.name, 'Italian');
      expect(w.lineTrainer.selection.scope, TrainScope.repertoire);
      expect(w.requests.training, isTrue);
    });
  });

  group('a lesson studied', () {
    setUp(() async {
      await w.lineTrainer.reload();
      w.lineTrainer.learn();
      await pumpEventQueue();
      expect(w.lineTrainer.lesson, isNotNull);
    });

    test('comes up on the Analysis tab with the engine on', () async {
      await doors.studyLesson();
      expect(training.layout.isOpen(WorkspaceTab.analysis), isTrue);
      expect(w.analysis.enabled, isTrue);
    });

    test(
      'left for another mode on the way, leaves the engine as it was',
      () async {
        final studying = doors.studyLesson();
        w.requests.switchTo(Mode.study);
        await studying;
        expect(w.analysis.enabled, isFalse);
      },
    );

    test('given up on the way, opens no tab', () async {
      final studying = doors.studyLesson();
      w.lineTrainer.leave();
      await studying;
      expect(training.layout.isOpen(WorkspaceTab.analysis), isFalse);
      expect(w.analysis.enabled, isFalse);
    });
  });
}
