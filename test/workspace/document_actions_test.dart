import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/document/document_actions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';
import '../support/session_fixture.dart';
import '../support/viewer_fixture.dart';

void main() {
  late SessionFixture fixture;
  late EngineAnalysis analysis;
  late ValueNotifier<bool> editing;

  setUp(() async {
    fixture = await openSession(blackChapter);
    analysis = EngineAnalysis(
      fixture.session,
      () async => const StartFailed('no engine in this test'),
    );
    editing = ValueNotifier(false);
  });

  tearDown(() {
    editing.dispose();
    analysis.dispose();
    fixture.dispose();
  });

  List<String> labels(SessionFixture of) => [
    for (final action in documentActions(
      session: of.session,
      analysis: analysis,
      editing: editing,
      onSaveCopy: () {},
    ))
      action.run == null ? '${action.label} (off)' : action.label,
  ];

  test('the menu keeps its shape; what cannot be done now is off', () {
    expect(labels(fixture), [
      'Edit',
      'Undo (off)',
      'Redo (off)',
      'Save a copy…',
      'Flip board',
      'Engine on',
      'Copy game PGN',
      'Copy FEN',
    ]);
    editing.value = true;
    expect(labels(fixture).first, 'Done editing');
  });

  test('the engine cannot be turned on while part of the game is hidden', () {
    fixture.session.showOnlyTo(NodePath.of([0]));
    expect(labels(fixture), contains('Engine on (off)'));
    fixture.session.showOnlyTo(null);
    expect(labels(fixture), contains('Engine on'));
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

  test('Edit turns editing on and off again', () {
    final edit = documentActions(
      session: fixture.session,
      analysis: analysis,
      editing: editing,
      onSaveCopy: () {},
    ).first;
    edit.run!();
    expect(editing.value, isTrue);
    documentActions(
      session: fixture.session,
      analysis: analysis,
      editing: editing,
      onSaveCopy: () {},
    ).first.run!();
    expect(editing.value, isFalse);
  });

  test('a document holding its edits offers Undo only while editing', () {
    fixture.session.holdsEdits = true;
    expect(labels(fixture), isNot(contains('Undo (off)')));
    editing.value = true;
    expect(labels(fixture), contains('Undo (off)'));
  });

  test('Engine on asks for an engine', () async {
    var asked = 0;
    final counted = EngineAnalysis(fixture.session, () async {
      asked++;
      return const StartFailed('no engine in this test');
    });
    addTearDown(counted.dispose);
    documentActions(
      session: fixture.session,
      analysis: counted,
      editing: editing,
      onSaveCopy: () {},
    ).firstWhere((action) => action.label == 'Engine on').run!();
    await Future<void>.delayed(Duration.zero);
    expect(asked, 1);
  });
}
