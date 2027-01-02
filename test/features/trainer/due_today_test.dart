import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/trainer/due_today.dart';
import 'package:chess_auto_prep/features/trainer/trainer.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_scope.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/books_fixture.dart';
import '../../support/scripted_files.dart';
import '../../support/scripted_progress.dart';
import '../../support/session_fixture.dart';

const _main = '''
// Color: White

[Event "Ruy"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 *

[Event "Italian"]

1. e4 e5 2. Nf3 Nc6 3. Bc4 *
''';

void main() {
  test('a sitting put down does not keep the list from counting', () async {
    final session = await openSession(_main);
    addTearDown(session.dispose);
    final files = ScriptedFiles(
      listing: Repertoires([
        folder('KID', const ['Main']),
      ]),
    );
    final catalog = RepertoireCatalog(files: files, root: '/repertoires');
    addTearDown(catalog.dispose);
    await catalog.refresh();
    final analysis = EngineAnalysis(
      session.session,
      () async => const StartFailed('test'),
    );
    addTearDown(analysis.dispose);
    final progress = ScriptedProgress();
    final reader = ScopeReader(files: files, documents: session.store);
    final books = booksWith();
    var now = DateTime.utc(2026, 9, 22, 12);
    final trainer = Trainer(
      session: session.session,
      chapters: reader,
      files: progress,
      analysis: analysis,
      catalog: catalog,
      time: (now: () => now, jitter: () => 0),
      books: books,
    );
    addTearDown(trainer.dispose);
    trainer.selection.showRepertoire(catalog.repertoires.single);
    await trainer.reload();
    final lines = (trainer.state as TrainerReady).lines;
    for (final line in lines) {
      progress.reviews[line.key] = Review(
        key: line.key,
        lineName: line.name,
        intervalDays: 1,
        lastRating: 'good',
        due: now,
      );
    }
    await trainer.reload();
    final due = DueToday(
      trainer: trainer,
      files: progress,
      reader: reader,
      catalog: catalog,
      books: books,
      now: () => now,
    );
    addTearDown(due.dispose);
    int? counted() => due.inRepertoire(catalog.repertoires.single);

    // Counted first with the sitting put down already.
    trainer
      ..review()
      ..suspend();
    due.watch(true);
    await pumpEventQueue();
    expect(counted(), 2);

    // What a sitting has done by the time it is put down is counted.
    trainer.resume();
    final line = trainer.lesson!.line;
    await (trainer.state as TrainerReady).progress.finished(
      line,
      Rating.good,
      clean: true,
    );
    trainer.suspend();
    await pumpEventQueue();
    expect(counted(), 1);

    // It can be put down for days, over which more comes due.
    now = now.add(const Duration(days: 3));
    await due.refresh();
    expect(counted(), 2);
  });
}
