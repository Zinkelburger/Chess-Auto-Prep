import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:chess_auto_prep/chess/training/training_options.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/trainer/trainer.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_scope.dart';
import 'package:chess_auto_prep/features/trainer/training_selection.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_repository.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/storage/training_rows.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../support/books_fixture.dart';
import '../../support/scripted_files.dart';
import '../../support/scripted_progress.dart';
import '../../support/scripted_store.dart';
import '../../support/session_fixture.dart';

const _main = '// Color: White\n[Event "First"]\n\n1. e4 e5 *';
const _other = '// Color: White\n[Event "Second"]\n\n1. d4 d5 *';

void main() {
  late SessionFixture session;
  late ScriptedFiles files;
  late ScriptedProgress progress;
  late EngineAnalysis analysis;
  late RepertoireCatalog catalog;
  late SettingsStore settings;
  late Trainer trainer;

  setUp(() async {
    session = await openSession(_main);
    session.store.documents[ref('KID', 'Other')] = Opened(
      _other,
      scriptedRevision(_other),
    );
    files = ScriptedFiles(
      listing: Repertoires([
        folder('KID', ['Main', 'Other']),
      ]),
    );
    progress = ScriptedProgress();
    analysis = EngineAnalysis(
      session.session,
      () async => const StartFailed('test'),
    );
    catalog = RepertoireCatalog(files: files, root: '/repertoires');
    await catalog.refresh();
    settings = SettingsStore();
    trainer = Trainer(
      session: session.session,
      chapters: ScopeReader(files: files, documents: session.store),
      files: progress,
      analysis: analysis,
      catalog: catalog,
      settings: settings,
      time: (now: () => DateTime.utc(2026), jitter: () => 0),
      books: booksWith(),
    );
    trainer.selection.showRepertoire(catalog.repertoires.single);
    await trainer.reload();
  });

  tearDown(() {
    trainer.dispose();
    settings.dispose();
    catalog.dispose();
    analysis.dispose();
    session.dispose();
  });

  /// The lines of the scope as they are read now.
  List<TrainingLine> lines() => (trainer.state as TrainerReady).lines;

  test('repertoire loads all chapters without requiring a selected line', () {
    expect(lines().map((l) => l.name), ['First', 'Second']);
    expect(trainer.queues.learnCount, 2);
    trainer.learn();
    expect(trainer.lesson!.line.name, 'First');
    expect(trainer.lesson!.left, 1);
  });

  Future<ChapterRef> listSingleCourse() async {
    final course = ChapterRef.at(p.join(catalog.root, 'Course.pgn'));
    session.store.documents[course] = Opened(_main, scriptedRevision(_main));
    files.listing = Repertoires([
      RepertoireFolder(
        name: course.name,
        path: course.path,
        modified: DateTime.utc(2026),
        chapters: [course],
      ),
    ]);
    await catalog.refresh();
    return course;
  }

  test('a saved directory selection loads its single paused course', () async {
    final course = await listSingleCourse();
    trainer.selection.followDocument();
    await settings.update(
      settings.value.copyWith(
        training: TrainingOptions(
          repertoirePath: catalog.root,
          pausedScopes: {catalog.root},
        ),
      ),
    );
    trainer.selection
      ..root = ''
      ..looksAt(session.session.source)
      ..enter(session.session.source)
      ..choose(TrainScope.repertoire);
    await trainer.reload();

    expect(lines().map((line) => line.key.source), [course.path]);
    expect(trainer.selection.scopePaused, isTrue);
    expect(trainer.queues.learnCount, 0);
  });

  test(
    'a root-level PGN trains only its own lines when chosen or already open',
    () async {
      RepertoireFolder loosePgn(String name, String text) {
        final chapter = ChapterRef(
          repertoire: name,
          name: name,
          path: p.join(catalog.root, '$name.pgn'),
        );
        session.store.documents[chapter] = Opened(text, scriptedRevision(text));
        return RepertoireFolder(
          name: name,
          path: chapter.path,
          modified: DateTime.utc(2026),
          chapters: [chapter],
        );
      }

      files.listing = Repertoires([
        ...catalog.repertoires,
        loosePgn('Course', _main),
        loosePgn('Other', _other),
      ]);
      await catalog.refresh();
      final course = catalog.repertoires.singleWhere((r) => r.name == 'Course');
      trainer.selection.showRepertoire(course);
      await trainer.reload();
      expect(lines().map((line) => line.key.source), [course.path]);

      trainer.selection.followDocument();
      await session.session.open(course.chapters.single);
      await settings.update(Settings.defaults);
      trainer.selection.enter(session.session.source);
      await trainer.reload();
      expect(lines().map((line) => line.key.source), [course.path]);

      // Older versions remembered the directory when a loose PGN was open.
      trainer.selection.followDocument();
      await settings.update(
        Settings.defaults.copyWith(
          training: TrainingOptions(repertoirePath: catalog.root),
        ),
      );
      trainer.selection
        ..root = ''
        ..looksAt(session.session.source)
        ..enter(session.session.source)
        ..choose(TrainScope.repertoire);
      await trainer.reload();
      expect(lines().map((line) => line.key.source), [
        course.path,
        p.join(catalog.root, 'Other.pgn'),
      ]);
    },
  );

  test(
    'completed lines stay learned after settings reload and browsing elsewhere',
    () async {
      final ready = trainer.state as TrainerReady;
      await ready.progress.mark([ready.lines.first], known: true);
      final saved = Settings.fromJson(settings.value.toJson());
      trainer.selection.followDocument();
      await settings.update(saved);
      trainer.selection.enter(null);
      await trainer.reload();
      expect(trainer.selection.root, '/repertoires/KID');
      trainer.learn();
      expect(trainer.lesson!.line.name, 'Second');
      expect(trainer.lesson!.left, 0);
    },
  );

  test(
    'due, all learned and selected review queues respect the chosen scope',
    () async {
      final ready = trainer.state as TrainerReady;
      await ready.progress.mark(ready.lines, known: true);
      expect(trainer.queues.reviewCount, 0);
      trainer.selection.update(trainer.options.copyWith(reviewAll: true));
      expect(trainer.queues.reviewCount, 2);
      trainer.selection.showChapter(ready.chapters.last.ref);
      await trainer.reload();
      expect(trainer.queues.reviewCount, 1);
      trainer.selection.choose(TrainScope.repertoire);
      await trainer.reload();
      trainer.selection.chooseLines(true);
      expect(trainer.queues.reviewCount, 0);
      trainer.selection.pick(ready.lines.last.key, true);
      trainer.review();
      expect(trainer.lesson!.line.name, 'Second');
      expect(trainer.lesson!.left, 0);
    },
  );

  test('a Choose lines selection left on ends with Train', () async {
    trainer.selection.chooseLines(true);
    expect(trainer.queues.learnCount, 0);
    trainer.selection.followDocument();
    expect(trainer.selection.choosing, isFalse);
    // Following the document reads the open chapter alone, as Study does.
    await trainer.reload();
    expect(lines().map((l) => l.name), ['First']);
    expect(trainer.queues.learnCount, 1);
    trainer.selection.choosing = true;
    expect(
      trainer.queues.learnCount,
      1,
      reason: 'picks apply only in Repertoires',
    );
    trainer.selection.enter(null);
    expect(trainer.selection.choosing, isFalse);
  });

  test(
    'chapter pauses preserve line pauses and apply after settings roundtrip',
    () async {
      final ready = trainer.state as TrainerReady;
      final first = ready.lines.first;
      await ready.progress.setExcluded(first, excluded: true);
      trainer.selection.pauseScope(true, chapter: ready.chapters.last.ref);
      expect(trainer.queues.learnCount, 0);
      final saved = Settings.fromJson(settings.value.toJson());
      expect(saved.training.pausedScopes, trainer.options.pausedScopes);
      trainer.selection.pauseScope(true);
      trainer.selection.pauseScope(false);
      expect(
        trainer.queues.learnCount,
        0,
        reason: 'resuming the repertoire keeps child pauses',
      );
      trainer.selection.pauseScope(false, chapter: ready.chapters.last.ref);
      expect(trainer.queues.learnCount, 1);
      expect(ready.progress.reviewOf(first).excluded, isTrue);
      await ready.progress.mark([first], known: true);
      expect(ready.progress.reviewOf(first).untrained, isFalse);
      expect(ready.progress.reviewOf(first).excluded, isTrue);
    },
  );

  test('a line marked untrained has the schedule it had when learned again '
      'after its repertoire was renamed', () async {
    final documents = DocumentRepository(session.store);
    addTearDown(documents.dispose);
    final catalog = RepertoireCatalog(
      files: files,
      documents: documents,
      root: '/repertoires',
    );
    addTearDown(catalog.dispose);
    await catalog.refresh();
    trainer.dispose();
    trainer = Trainer(
      session: session.session,
      chapters: ScopeReader(files: files, documents: documents),
      documents: documents,
      files: progress,
      analysis: analysis,
      catalog: catalog,
      settings: settings,
      time: (now: () => DateTime.utc(2026), jitter: () => 0),
      books: booksWith(),
    );
    trainer.selection.showRepertoire(catalog.repertoires.single);
    await trainer.reload();
    final line = lines().last;
    final had = Review(
      key: line.key,
      lineName: line.name,
      intervalDays: 40,
      due: DateTime.utc(2026, 2),
      lastRating: 'easy',
      passes: 6,
    );
    progress.reviews[line.key] = had;
    await trainer.reload();
    await (trainer.state as TrainerReady).progress.mark([line], known: false);
    expect(progress.reviews[line.key]!.untrained, isTrue);

    // No lesson is running: the scope is loaded afresh under the new name,
    // and the store moved the row with the files.
    final forgotten = progress.reviews.remove(line.key)!;
    final now = (source: ref('Indian', 'Other').path, id: line.key.id);
    progress.reviews[now] = reviewUnder(forgotten, now.source);
    files.listing = Repertoires([
      folder('Indian', ['Main', 'Other']),
    ]);
    await documents.moveFolder('/repertoires/KID', '/repertoires/Indian');
    await pumpEventQueue();
    final moved = lines().last;
    expect(moved.key, now);
    await (trainer.state as TrainerReady).progress.mark([moved], known: true);
    expect(progress.reviews.keys, [now]);
    expect(progress.reviews[now], reviewUnder(had, now.source));
  });

  test('a chapter that comes up is what is trained; one only looked at is '
      'not', () async {
    final other = ref('KID', 'Other');
    trainer.selection.looksAt(other);
    await session.session.open(other);
    trainer.selection.enter(other);
    await trainer.reload();
    expect(trainer.selection.scope, TrainScope.repertoire);
    expect(lines(), hasLength(2));

    trainer.selection.enter(session.ref);
    await trainer.reload();
    expect(trainer.selection.scope, TrainScope.chapter);
    expect(lines().single.name, 'First');
  });

  test('entered with nothing chosen, the only repertoire is the choice', () {
    trainer.selection.followDocument();
    trainer.selection
      ..root = ''
      ..update(trainer.options.copyWith(repertoirePath: ''));
    trainer.selection.enter(null);
    expect(trainer.selection.root, '/repertoires/KID');
    expect(settings.value.training.repertoirePath, '/repertoires/KID');
  });

  test('old settings load with no repertoire chosen and due review', () {
    final options = TrainingOptions.fromJson({'rateReviews': true});
    expect(options.repertoirePath, isEmpty);
    expect(options.reviewAll, isFalse);
    expect(options.pausedScopes, isEmpty);
    expect(options.rateReviews, isTrue);
  });
}
