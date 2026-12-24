import 'dart:async';

import 'package:chess_auto_prep/chess/training/drill.dart';
import 'package:chess_auto_prep/chess/training/line_order.dart';
import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/chess/training/sitting.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/trainer/lesson.dart';
import 'package:chess_auto_prep/features/trainer/trainer.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_scope.dart';
import 'package:chess_auto_prep/features/trainer/training_selection.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/storage/training_progress.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_catalog.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:dartchess/dartchess.dart' show Chess, Setup;
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/books_fixture.dart';
import '../../support/gen/repertoire_gen.dart';
import '../../support/props.dart';
import '../../support/scripted_files.dart';
import '../../support/scripted_progress.dart';
import '../../support/scripted_store.dart';
import '../../support/session_fixture.dart';

/// The trainer over a document that is edited, saved, swapped and read again
/// while sittings run: it always knows whether it holds the board, takes the
/// lines it counted, and has the rows the files have.

final _start = DateTime.utc(2026, 9, 22, 12);

enum Act {
  learn,
  review,
  line,
  right,
  any,
  wait,
  next,
  skip,
  restart,
  rate,
  retry,
  leave,
  suspend,
  resume,
  exclude,
  pauseLine,
  mark,
  deleteLine,
  playMove,
  externalEdit,
  openOther,
  openMain,
  reload,
  scope,
  pauseChapter,
  order,
  limits,
  failWrite,
  days,
}

typedef Step = (Act act, int pick);

final class Case {
  const Case(this.main, this.other, this.steps, {required this.slow});

  final RepertoireSpec main;
  final RepertoireSpec other;
  final List<Step> steps;

  /// Whether a write takes a while, so other things happen during it.
  final bool slow;

  @override
  String toString() =>
      'slow=$slow ${[for (final (act, pick) in steps) '${act.name}:$pick'].join(' ')}\n'
      'Main:\n$main\nOther:\n$other';
}

Step _step(Rand rand) => (
  rand.chance(45)
      ? rand.pick(const [Act.right, Act.right, Act.any, Act.next, Act.wait])
      : rand.pick(Act.values),
  rand.nextInt(1000),
);

final _cases = Generator<Case>(
  (rand) => Case(repertoires.sample(rand), repertoires.sample(rand), [
    for (var i = rand.between(1, 60); i > 0; i--) _step(rand),
  ], slow: rand.chance(40)),
  shrinker: (c) sync* {
    for (var size = c.steps.length; size > 0; size ~/= 2) {
      for (var at = 0; at < c.steps.length; at += size) {
        yield Case(c.main, c.other, [
          ...c.steps.take(at),
          ...c.steps.skip(at + size),
        ], slow: c.slow);
      }
    }
    for (final less in repertoires.shrink(c.main)) {
      yield Case(less, c.other, c.steps, slow: c.slow);
    }
    for (final less in repertoires.shrink(c.other)) {
      yield Case(c.main, less, c.steps, slow: c.slow);
    }
  },
);

final class _Run {
  _Run(this.c, this.async) {
    if (c.slow) files.takes = const Duration(milliseconds: 150);
    unawaited(openSession(c.main.render()).then((f) => fixture = f));
    async.flushMicrotasks();
    fixture.store.documents[other] = Opened(
      c.other.render(),
      scriptedRevision(c.other.render()),
    );
    analysis = EngineAnalysis(
      fixture.session,
      () async => const StartFailed('no engine in this test'),
    );
    final listed = ScriptedFiles(
      listing: Repertoires([
        folder('KID', ['Main', 'Other']),
      ]),
    );
    catalog = RepertoireCatalog(files: listed, root: '/repertoires');
    unawaited(catalog.refresh());
    trainer = Trainer(
      session: fixture.session,
      settings: settings,
      catalog: catalog,
      chapters: ScopeReader(files: listed, documents: fixture.store),
      files: files,
      analysis: analysis,
      time: (now: () => _start.add(skipped + async.elapsed), jitter: () => 0),
      books: booksWith({'KID'}),
    )..show();
    async.flushMicrotasks();
  }

  final Case c;
  final FakeAsync async;
  final files = ScriptedProgress();
  final settings = SettingsStore();
  final other = chapterRef('KID', 'Other');
  late SessionFixture fixture;
  late final EngineAnalysis analysis;
  late final RepertoireCatalog catalog;
  late final Trainer trainer;
  var skipped = Duration.zero;

  /// What the repertoire plays as its files stand.
  Set<(String, String)> get repertoire => {
    for (final line in ready?.lines ?? const <TrainingLine>[])
      if (!line.modelGame)
        for (final (ply, move) in line.moves.indexed)
          if (line.moverAt(ply) == line.side)
            (line.fenBefore(ply).position, move.fen.position),
  };

  TrainerReady? get ready => switch (trainer.state) {
    final TrainerReady ready => ready,
    _ => null,
  };

  void run() {
    laws();
    for (final step in c.steps) {
      act(step);
      async.flushMicrotasks();
      laws();
    }
    // Whatever went on, reading it all again gives the lines back.
    files.nextWrite = null;
    unawaited(trainer.reload());
    async.elapse(const Duration(seconds: 5));
    laws();
    expect(trainer.lesson, isNull);
    expect(ready, isNotNull, reason: '${trainer.state}');
    rowsAgree();
    // Left in the middle of a sitting, nothing is told any more.
    trainer.learn();
    trainer.lesson?.next();
    async.elapse(Duration(milliseconds: 100 * (c.steps.length % 20)));
    trainer.dispose();
    catalog.dispose();
    analysis.dispose();
    fixture.dispose();
    settings.dispose();
    async.elapse(const Duration(minutes: 5));
  }

  void act(Step step) {
    final (kind, pick) = step;
    final lesson = trainer.lesson;
    final line = picked(pick);
    switch (kind) {
      case Act.learn:
        takes(trainer.queues.learnCount, trainer.learn, {LineStatus.untrained});
      case Act.review:
        takes(trainer.queues.reviewCount, trainer.review, {
          LineStatus.due,
          if (trainer.options.reviewAll) LineStatus.learned,
        });
      case Act.line:
        if (line != null) trainer.trainLine(line);
      case Act.right:
        if (lesson?.drill.stage is Showing) lesson!.next();
        if (lesson?.claim.onMove case final play?) {
          play(lesson!.line.moves[lesson.drill.shown].uci);
          // Now and then only as far as a line being saved.
          async.elapse(Duration(milliseconds: pick % 4 == 0 ? 1750 : 3000));
        }
      case Act.any:
        if (lesson != null) any(lesson, pick);
      case Act.wait:
        async.elapse(Duration(milliseconds: pick * 3));
      case Act.next:
        lesson?.proceed();
      case Act.skip:
        lesson?.skip();
      case Act.restart:
        lesson?.restart();
      case Act.rate:
        lesson?.rate(Rating.values[pick % 4]);
      case Act.retry:
        lesson?.retry();
      case Act.leave:
        trainer.leave();
      case Act.suspend:
        // Away while the line is being saved, which only slow writes allow.
        if (lesson != null && pick % 3 == 0) untilSaving(lesson);
        trainer.suspend();
      case Act.resume:
        trainer.resume();
      case Act.exclude:
        if (lesson != null) unawaited(lesson.exclude());
      case _:
        around(kind, pick);
    }
  }

  TrainingLine? picked(int pick) {
    final lines = ready?.lines ?? const <TrainingLine>[];
    return lines.isEmpty ? null : lines[pick % lines.length];
  }

  /// What goes on around the lesson: other lines, the document, the scope.
  void around(Act kind, int pick) {
    final line = picked(pick);
    switch (kind) {
      case Act.pauseLine:
        if (line != null) {
          unawaited(ready!.progress.setExcluded(line, excluded: pick.isEven));
        }
      case Act.mark:
        if (line != null) {
          unawaited(ready!.progress.mark([line], known: pick.isEven));
        }
      case Act.deleteLine:
        final count = fixture.session.chapter?.lines.length ?? 0;
        if (count > 1) deleteLine(fixture.session, pick % count);
        if (pick.isEven) async.elapse(const Duration(milliseconds: 1));
      case Act.playMove:
        any(null, pick);
        if (pick.isEven) async.elapse(const Duration(milliseconds: 1));
      case Act.externalEdit:
        final edited = fixture.session.source == other ? other : fixture.ref;
        final text = '${c.other.render()}\n[Event "More"]\n\n1. h4 h5 *\n';
        fixture.store.documents[edited] = Opened(text, scriptedRevision(text));
        unawaited(fixture.session.reloadFromDisk());
      case Act.openOther:
        unawaited(fixture.session.open(other));
      case Act.openMain:
        unawaited(fixture.session.open(fixture.ref));
      case Act.reload:
        unawaited(trainer.reload());
      case Act.scope:
        switch (pick % 5) {
          // Study's Train tab, and back.
          case 0:
            trainer.trainStudy(whole: pick.isEven);
          case 1:
            trainer.selection.enter(fixture.session.source);
          default:
            trainer.selection
              ..enter(fixture.session.source)
              ..choose(TrainScope.values[pick % 5 - 2]);
        }
      case Act.pauseChapter:
        trainer.selection.pauseScope(
          pick.isEven,
          chapter: switch (pick % 3) {
            0 => null,
            1 => other,
            _ => fixture.ref,
          },
        );
      case Act.order:
        trainer.order = LineOrder.values[pick % LineOrder.values.length];
      case Act.limits:
        trainer.selection.update(
          trainer.options.copyWith(
            learnLimit: pick % 3,
            reviewLimit: pick % 4,
            reviewAll: pick % 5 == 0,
            rateReviews: pick % 7 == 0,
            replayMistakes: pick % 2 == 0,
          ),
        );
      case Act.failWrite:
        files.nextWrite = const ProgressFailed('disk full');
      case Act.days:
        skipped += Duration(hours: pick % 100);
      case _:
        throw StateError('$kind is the lesson\'s');
    }
  }

  void untilSaving(Lesson lesson) {
    for (var i = 0; i < 200 && lesson.state is Drilling; i++) {
      if (lesson.suspended) return;
      if (lesson.drill.stage is Showing) lesson.next();
      if (lesson.claim.onMove != null) {
        lesson.play(lesson.line.moves[lesson.drill.shown].uci);
      }
      async.elapse(const Duration(milliseconds: 100));
    }
  }

  /// [start] begins a sitting of the [count] lines the button said, each
  /// standing where the button takes them from.
  void takes(int count, void Function() start, Set<LineStatus> of) {
    final was = trainer.lesson;
    start();
    if (count == 0 || (ready?.progress.stale ?? true)) {
      expect(trainer.lesson, same(was));
      return;
    }
    final lesson = trainer.lesson!;
    expect(lesson, isNot(same(was)));
    expect(1 + lesson.left, count);
    expect(of, contains(ready!.progress.status(lesson.line)));
  }

  /// Some legal move, on the lesson's board or, without one, the document's.
  void any(Lesson? lesson, int pick) {
    final fen = lesson?.drill.fen ?? fixture.session.cursor.fen;
    if (lesson != null && lesson.claim.onMove == null) return;
    final position = Chess.fromSetup(Setup.parseFen(fen.value));
    final moves = legalMovesOf(position);
    if (moves.isEmpty) return;
    final move = moves[pick % moves.length];
    if (lesson == null) return fixture.session.playMove(move.uci);
    final line = lesson.line;
    final asked = (fen.position, line.moves[lesson.drill.shown].fen.position);
    final held = lesson.drill;
    lesson.play(move.uci);
    final shown = lesson.drill;
    if (held.stage is Correcting && shown.stage is Correcting) {
      return expect(shown, same(held), reason: 'only the right move is taken');
    }
    final ours = repertoire.contains((asked.$1, shown.fen.position));
    expect(
      shown.stage is Missed,
      shown.fen.position != asked.$2 && !ours,
      reason: '${move.uci} is ${ours ? 'in the repertoire' : 'nowhere'}',
    );
  }

  void laws() {
    final lesson = trainer.lesson;
    final held =
        lesson != null && !lesson.suspended && lesson.state is! SittingOver;
    expect(trainer.board.value != null, held, reason: 'holds the board');
    // Over, its recap has the board until a step in the file.
    final recapped = trainer.recap.value != null;
    if (recapped) expect(lesson?.state, isA<SittingOver>());
    expect(analysis.paused, held, reason: 'the engine would tell');
    if (recapped) expect(analysis.position, trainer.recap.value!.fen);
    expect(
      trainer.queues.learnCount,
      lessThanOrEqualTo(trainer.queues.untrained.length),
    );
    if (ready case final ready?) {
      // A paused chapter's lines are in no queue and no count of what is due.
      final selection = trainer.selection;
      final counts = countsOf(
        [
          for (final chapter in ready.chapters)
            if (!selection.active || !selection.chapterPaused(chapter.ref))
              ...chapter.lines,
        ],
        ready.progress.reviews,
        ready.progress.now,
      );
      expect(trainer.queues.untrained.length, counts[LineStatus.untrained]);
      expect(trainer.queues.due.length, counts[LineStatus.due]);
      expect(trainer.queues.scopeDue, trainer.queues.due.length);
      expect(
        {for (final line in ready.lines) line.key}.length,
        ready.lines.length,
        reason: 'two lines share a row',
      );
    }
    trainer.lessonToRead;
    if (!c.slow) rowsAgree();
  }

  void rowsAgree() {
    final progress = ready?.progress;
    if (progress == null) return;
    final sources = {for (final line in ready!.lines) line.key.source};
    expect(
      {
        for (final row in progress.reviews.values)
          if (sources.contains(row.key.source)) row.key: row,
      },
      {
        for (final row in files.reviews.values)
          if (sources.contains(row.key.source)) row.key: row,
      },
    );
  }
}

void main() {
  forAll(
    'the trainer keeps its board, counts and rows through any use',
    _cases,
    (c) {
      // A notifier reports what a listener throws and goes on.
      final reported = <FlutterErrorDetails>[];
      final before = FlutterError.onError;
      FlutterError.onError = reported.add;
      try {
        fakeAsync((async) => _Run(c, async).run());
      } finally {
        FlutterError.onError = before;
      }
      expect(reported.map((r) => r.exception), isEmpty);
    },
    runs: 300,
    // Read again twice while a change was still being written.
    regressionSeeds: [806542, 806487, 806513],
  );
}
