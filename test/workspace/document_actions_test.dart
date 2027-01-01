import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:chess_auto_prep/workspace/document/document_actions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';
import '../support/session_fixture.dart';
import '../support/viewer_fixture.dart';

void main() {
  late SessionFixture fixture;
  late ValueNotifier<bool> editing;

  setUp(() async {
    fixture = await openSession(blackChapter);
    editing = ValueNotifier(false);
  });

  tearDown(() {
    editing.dispose();
    fixture.dispose();
  });

  List<AppAction> actions({bool editSwitch = false}) => documentActions(
    session: fixture.session,
    editing: editing,
    editSwitch: editSwitch,
    onSaveCopy: () {},
    board: [AppAction('Edit position', () {}, menu: TopMenu.board)],
  );
  List<String> labels({bool editSwitch = false}) => [
    for (final action in actions(editSwitch: editSwitch))
      action.run == null ? '${action.label} (off)' : action.label,
  ];

  test('a copy, the board, and Edit where the card has no switch for it', () {
    expect(labels(), [
      'Save a copy',
      'Flip board',
      'Edit position',
      'Copy FEN',
      'Copy game PGN',
      'Edit moves',
    ]);
    expect(labels(editSwitch: true), isNot(contains('Edit moves')));
    expect(
      [for (final action in actions()) action.menu],
      [TopMenu.file, ...List.filled(5, TopMenu.board)],
    );
  });

  test('the arrows of the move on the board are taken off from here', () async {
    final session = fixture.session..cursor.goTo(NodePath.of([0]));
    expect(labels(), isNot(contains('Remove arrows')));
    session.setComment(NodePath.of([0]), 'Hold d5. [%cal Ge4d5]');
    final entry = actions().singleWhere((a) => a.label == 'Remove arrows');
    entry.run!();
    expect(session.commentAt(NodePath.of([0])), startsWith('Hold d5.'));
    expect(session.commentAt(NodePath.of([0])), isNot(contains('%cal')));
    expect(labels(), isNot(contains('Remove arrows')));
  });

  test('a hidden game takes no edits, so Edit is away', () {
    fixture.session.showOnlyTo(NodePath.of([0]));
    expect(labels(), isNot(contains('Edit moves')));
  });

  test('the text copied for a merged chapter is the whole file', () {
    expect(gameText(fixture.session), blackChapter);
  });

  test('the text copied for a viewed game is that game alone', () async {
    final viewed = await viewerOver(threeGameFile);
    addTearDown(viewed.dispose);
    await viewed.open(game: 1);
    expect(gameText(viewed.session), startsWith('[Event "Tata Steel"]'));
    expect(gameText(viewed.session), contains('Ding, Liren'));
    expect(gameText(viewed.session), isNot(contains('Carlsen')));
  });

  test('Edit moves opens the strip, which closes itself', () {
    actions().firstWhere((a) => a.label == 'Edit moves').run!();
    expect(editing.value, isTrue);
    expect(labels(), isNot(contains('Edit moves')));
  });

  test('Undo and Redo are offered with the strip open or shut, once there '
      'is something to step to', () async {
    AppAction named(String label) =>
        actions().singleWhere((a) => a.label == label);
    expect(labels(), isNot(contains('Undo')));
    fixture.session.setComment(NodePath.of([0]), 'A note');
    await fixture.saver.flush();
    expect(labels(), contains('Undo'));
    expect(labels(), isNot(contains('Redo')));
    editing.value = true;
    expect(labels(), contains('Undo'));
    named('Undo').run!();
    await pumpEventQueue();
    expect(fixture.session.commentAt(NodePath.of([0])), isNot('A note'));
    expect(labels(), contains('Redo'));
  });
}
