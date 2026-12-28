import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/features/study/quiz_menu.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/study_fixture.dart';

void main() {
  late StudyFixture study;
  final firstMove = NodePath.of(const [0]);
  late bool marks;

  setUp(() async {
    marks = true;
    study = await openStudy(twoChapterStudy);
  });
  tearDown(() => study.dispose());

  List<String> labels() => [
    for (final action in quizMenuItems(study.session, firstMove, marks: marks))
      action.label,
  ];

  Future<void> press(String label) async {
    quizMenuItems(
      study.session,
      firstMove,
      marks: marks,
    ).singleWhere((action) => action.label == label).run!();
    await study.saver.flush();
  }

  test('the start of the game offers no quiz markers', () {
    expect(
      quizMenuItems(study.session, const NodePath.root(), marks: marks),
      isEmpty,
    );
  });

  test('an unmarked move offers to start and to end a quiz there', () {
    expect(labels(), ['Start quiz from this move', 'End quiz after this move']);
  });

  test(
    'starting a quiz marks the move, and the entry then takes it off',
    () async {
      await press('Start quiz from this move');
      expect(study.onDisk, contains('1. e4 {[%tstart]} e5'));
      expect(labels(), ['Remove quiz start', 'End quiz after this move']);

      await press('Remove quiz start');
      expect(study.onDisk, isNot(contains('[%tstart]')));
      expect(labels(), [
        'Start quiz from this move',
        'End quiz after this move',
      ]);
    },
  );

  test(
    'ending a quiz marks the move, and the entry then takes it off',
    () async {
      await press('End quiz after this move');
      expect(study.onDisk, contains('1. e4 {[%tend]} e5'));
      expect(labels(), ['Start quiz from this move', 'Remove quiz end']);

      await press('Remove quiz end');
      expect(study.onDisk, isNot(contains('[%tend]')));
      expect(labels(), [
        'Start quiz from this move',
        'End quiz after this move',
      ]);
    },
  );

  test('without the setting only a marker that is there is offered, to be '
      'taken off', () async {
    await press('End quiz after this move');
    marks = false;
    expect(labels(), ['Remove quiz end']);
    await press('Remove quiz end');
    expect(study.onDisk, isNot(contains('[%tend]')));
    expect(labels(), isEmpty);
  });
}
