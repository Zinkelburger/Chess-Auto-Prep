import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/trainer/trainer.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_scope.dart';
import 'package:chess_auto_prep/storage/book_file.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/book/books.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/scripted_files.dart';
import '../../support/scripted_progress.dart';
import '../../support/session_fixture.dart';

const _chapter = '''
// Color: White

[Event "Ruy"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 *

[Event "Italian"]

1. e4 e5 2. Nf3 Nc6 3. Bc4 *
''';

/// The trainer asks what the chapter's file holds, not what is only tried.
void main() {
  test('moves held on Read are not lines to train until they are '
      'saved', () async {
    final fixture = await openSession(_chapter);
    addTearDown(fixture.dispose);
    final analysis = EngineAnalysis(
      fixture.session,
      () async => const StartFailed('no engine in this test'),
    );
    addTearDown(analysis.dispose);
    final trainer = Trainer(
      session: fixture.session,
      chapters: ScopeReader(files: ScriptedFiles(), documents: fixture.store),
      files: ScriptedProgress(),
      analysis: analysis,
      time: (now: () => DateTime.utc(2026, 9, 22, 12), jitter: () => 0),
      books: Books(store: MemoryBooks(), root: '/repertoires'),
    )..show();
    addTearDown(trainer.dispose);
    await pumpEventQueue();
    final before = trainer.state;
    expect(before, isA<TrainerReady>());

    fixture.session.holdsEdits = true;
    fixture.session.playMove('d2d4');
    await pumpEventQueue();
    expect(trainer.state, same(before));
    expect(trainer.queues.untrained.length, 2);

    fixture.session.keepHeld();
    await pumpEventQueue();
    expect(trainer.queues.untrained.length, 3);
  });
}
