import 'dart:async';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart' show MoveNode;
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show moveNode;
import 'package:chess_auto_prep/chess/training/drill.dart';
import 'package:chess_auto_prep/chess/training/records.dart';
import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/chess/training/sitting.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:chess_auto_prep/chess/training/training_options.dart';
import 'package:chess_auto_prep/features/trainer/lesson.dart';
import 'package:chess_auto_prep/features/trainer/progress.dart';
import 'package:chess_auto_prep/storage/training_progress.dart';
import 'package:dartchess/dartchess.dart' show Chess, Setup;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/gen/repertoire_gen.dart';
import '../../support/props.dart';
import '../../support/scripted_progress.dart';

/// Random sittings over random repertoires, held to what a user may count on:
/// whatever they do, a sitting ends, never calls a move of the repertoire
/// wrong, never forgets a miss, and grades what was answered.

const _source = '/repertoires/KID/Main.pgn';
final _start = DateTime.utc(2026, 9, 22, 12);

enum Act {
  right,
  wrong,
  sibling,
  illegal,
  next,
  hint,
  space,
  blink,
  wait,
  skip,
  restart,
  exclude,
  excludeOther,
  suspend,
  resume,
  rate,
  retry,
  failWrite,
  failLogs,
  days,
}

typedef Step = (Act act, int pick);

final class Case {
  const Case({
    required this.repertoire,
    required this.kind,
    required this.rows,
    required this.rateReviews,
    required this.replay,
    required this.steps,
    required this.dice,
    this.dispose = false,
    this.slow = false,
  });

  final RepertoireSpec repertoire;
  final SittingKind kind;

  /// What each line's row says before the sitting: 0 nothing, 1 good and due,
  /// 2 good and not due, 3 again, 4 paused, 5 good and not due for long.
  final List<int> rows;
  final bool rateReviews;
  final bool replay;
  final List<Step> steps;

  /// What the spread of the schedule is drawn from.
  final int dice;

  /// Whether the sitting is left where [steps] end instead of played out.
  final bool dispose;

  /// Whether a write takes a while, so other things happen during it.
  final bool slow;

  Case copyWith({
    RepertoireSpec? repertoire,
    List<int>? rows,
    List<Step>? steps,
    bool? rateReviews,
  }) => Case(
    repertoire: repertoire ?? this.repertoire,
    kind: kind,
    rows: rows ?? this.rows,
    rateReviews: rateReviews ?? this.rateReviews,
    replay: replay,
    steps: steps ?? this.steps,
    dice: dice,
    dispose: dispose,
    slow: slow,
  );

  @override
  String toString() =>
      '${kind.name} rows=$rows rate=$rateReviews replay=$replay '
      'dispose=$dispose slow=$slow dice=$dice\n'
      'steps: ${[for (final (act, pick) in steps) '${act.name}:$pick'].join(' ')}'
      '\n$repertoire';
}

const _weighted = [
  (Act.right, 34),
  (Act.wrong, 9),
  (Act.sibling, 8),
  (Act.illegal, 2),
  (Act.next, 6),
  (Act.hint, 3),
  (Act.space, 6),
  (Act.blink, 5),
  (Act.wait, 14),
  (Act.skip, 2),
  (Act.restart, 2),
  (Act.exclude, 1),
  (Act.excludeOther, 1),
  (Act.suspend, 2),
  (Act.resume, 3),
  (Act.rate, 5),
  (Act.retry, 4),
  (Act.failWrite, 2),
  (Act.failLogs, 2),
  (Act.days, 1),
];

Step _step(Rand rand) {
  var n = rand.nextInt(_weighted.fold(0, (sum, w) => sum + w.$2));
  for (final (act, weight) in _weighted) {
    if (n < weight) return (act, rand.nextInt(1000));
    n -= weight;
  }
  throw StateError('unreachable');
}

final _cases = Generator<Case>(
  (rand) {
    final repertoire = repertoires.sample(rand);
    return Case(
      repertoire: repertoire,
      kind: rand.pick(SittingKind.values),
      rows: [for (final _ in repertoire.lines) rand.nextInt(6)],
      rateReviews: rand.chance(30),
      replay: rand.chance(70),
      steps: [for (var i = rand.between(0, 70); i > 0; i--) _step(rand)],
      dice: rand.nextInt(1 << 20),
      dispose: rand.chance(20),
      slow: rand.chance(40),
    );
  },
  shrinker: (c) sync* {
    final steps = c.steps;
    for (var size = steps.length; size > 0; size ~/= 2) {
      for (var at = 0; at < steps.length; at += size) {
        yield c.copyWith(steps: [...steps.take(at), ...steps.skip(at + size)]);
      }
    }
    for (final less in repertoires.shrink(c.repertoire)) {
      yield c.copyWith(repertoire: less);
    }
    for (final (i, row) in c.rows.indexed) {
      if (row > 0) yield c.copyWith(rows: [...c.rows]..[i] = 0);
    }
    if (c.rateReviews) yield c.copyWith(rateReviews: false);
  },
);

typedef _Move = (String, String);

/// Plays a [Case] and keeps, on its own, the tally the laws are read from.
final class _Run {
  _Run(this.c, this.async) {
    lines = c.repertoire.read(_source);
    for (final (i, line) in lines.indexed) {
      final row = c.rows[i % c.rows.length];
      if (row == 0) continue;
      files.reviews[line.key] = Review(
        key: line.key,
        lineName: line.name,
        intervalDays: switch (row) {
          3 => 0,
          5 => 100,
          _ => 4,
        },
        lastRating: row == 3 ? 'again' : 'good',
        lastReviewed: _start.subtract(Duration(days: row == 2 ? 1 : 5)),
        due: _start.add(
          Duration(
            days: switch (row) {
              2 => 3,
              5 => 95,
              _ => -1,
            },
          ),
        ),
        excluded: row == 4,
      );
    }
    late ProgressRead read;
    unawaited(files.read({_source}).then((r) => read = r));
    async.flushMicrotasks();
    progress = TrainingProgress(
      files: files,
      loaded: read as ProgressLoaded,
      time: (
        now: () => _start.add(skipped + async.elapsed),
        jitter: () => dice.nextDouble() * 2 - 1,
      ),
    );
    if (c.slow) files.takes = const Duration(milliseconds: 150);
    // Asked of the whole repertoire here and now, not of the lesson.
    repertoire = {
      for (final line in lines)
        if (!line.modelGame)
          for (final (ply, move) in line.moves.indexed)
            if (line.moverAt(ply) == line.side)
              (line.fenBefore(ply).position, move.fen.position),
    };
    known = {
      for (final line in lines)
        if (!line.modelGame && files.reviews[line.key]?.lastRating == 'good')
          for (final (ply, _) in line.moves.indexed)
            if (line.isYours(ply)) moveAt(line, ply),
    };
  }

  final Case c;
  final FakeAsync async;
  final files = ScriptedProgress();
  late final dice = Rand(c.dice);
  var skipped = Duration.zero;
  late final List<TrainingLine> lines;
  late final TrainingProgress progress;
  late final Lesson lesson;
  late final Set<_Move> repertoire;
  late final Set<_Move> known;

  /// Answered right in the quiz of an earlier or this line, or in a
  /// walkthrough, and not missed since.
  final answered = <_Move>{}, taught = <_Move>{};

  /// Missed in a quiz and not asked for again yet, by the line missed in.
  final owed = <(LineKey, _Move)>{};

  /// The line on the board since it came up or was restarted.
  late Drill seen;
  Set<_Move> before = {};
  var misses = 0, rights = 0, finishedRound = false;
  final rounds = <LineKey, int>{};

  /// Lines graded and then started again or taken out before the grade was
  /// seen to land: done, if it does.
  final left = <LineKey>{};
  bool restarted = false;

  /// Whether the line was missed before it was started again, which is not
  /// forgotten when it then goes well.
  bool missedBefore = false;
  bool get missed => missedBefore || misses > 0;

  /// The line on the board is started again or taken out: its grade, if it
  /// has one, may still be on its way.
  bool leaving = false;

  /// The grade the line on the board has been given; again after it only a
  /// worse one counts.
  Rating? grading;

  /// Whether the line was graded after its last start. A run through it that
  /// goes no worse than the graded one is practice: its answers are logged,
  /// and its streaks go out with the line's next grade.
  bool graded = false;

  /// When an answer last could not be logged, and when the save under way
  /// began: a save tries the answers not logged once, before its rows.
  var logsFailed = const Duration(days: -1);
  var savingSince = Duration.zero;

  /// Every answer given, by line, and the streaks they come to.
  final given = <LineKey, List<String>>{};
  final streaks = <(LineKey, int), MoveStreak>{};

  static _Move moveAt(TrainingLine line, int ply) =>
      (line.fenBefore(ply).position, line.moves[ply].fen.position);

  List<TrainingLine> get queue => switch (c.kind) {
    SittingKind.learn => toLearn(lines, progress.reviews, progress.now),
    SittingKind.review => dueNow(lines, progress.reviews, progress.now),
    SittingKind.line => [
      ...lines.where(
        (l) =>
            !l.modelGame &&
            l.yourMoves > 0 &&
            progress.status(l) != LineStatus.excluded,
      ),
    ].take(1).toList(),
  };

  void run() {
    countsMatchQueues();
    final sitting = queue;
    if (sitting.isEmpty) return progress.dispose();
    lesson = Lesson(
      kind: c.kind,
      lines: sitting,
      scope: lines,
      progress: progress,
      options: TrainingOptions(
        rateReviews: c.rateReviews,
        replayMistakes: c.replay,
      ),
    );
    startLine();
    lesson.addListener(listen);
    for (final step in c.steps) {
      act(step);
      settled();
      countsMatchQueues();
    }
    if (!c.dispose) playOut();
    lesson
      ..removeListener(listen)
      ..dispose();
    progress.dispose();
    // Whatever was still on its way must not reach a listener now: a
    // disposed notifier throws.
    async.elapse(const Duration(minutes: 5));
  }

  // ------------------------------------------------------------------ steps

  /// Mostly, a user answers when asked: on to the next question first.
  void toQuestion() {
    for (var i = 0; i < 40 && !asking && lesson.state is Drilling; i++) {
      if (lesson.suspended) return;
      if (lesson.drill.stage is Showing) lesson.next();
      elapse(const Duration(seconds: 1));
      settled();
    }
  }

  void act(Step step) {
    final (kind, pick) = step;
    if (kind.index <= Act.sibling.index && pick % 5 > 0) toQuestion();
    switch (kind) {
      case Act.right:
        if (asking) play(expected.uci);
      case Act.wrong || Act.sibling:
        final moves = legal(sibling: kind == Act.sibling);
        if (moves.isNotEmpty) play(moves[pick % moves.length].uci);
      case Act.illegal:
        final held = lesson.drill;
        lesson.play('a1a1');
        expect(lesson.drill, same(held), reason: 'an illegal move is nothing');
      case Act.next:
        lesson.next();
      case Act.hint:
        hint();
      case Act.space:
        proceed();
      case Act.blink:
        elapse(const Duration(milliseconds: 90));
      case Act.wait:
        elapse(const Duration(seconds: 3));
      case Act.skip:
        if (canLeave) forgive(lesson.line.key);
        lesson.skip();
      case Act.restart:
        final fresh = canLeave;
        if (fresh) {
          restarted = true;
          missedBefore = missed;
          leaving = true;
        }
        lesson.restart();
        if (fresh) startLine();
        if (fresh) graded = lesson.drill.settled != null;
        leaving = false;
      case Act.exclude:
        if (canLeave) forgive(lesson.line.key);
        leaving = true;
        unawaited(lesson.exclude());
        leaving = false;
      case Act.excludeOther:
        final line = lines[pick % lines.length];
        if (line.key != lesson.line.key) {
          forgive(line.key);
          unawaited(progress.setExcluded(line, excluded: true));
        }
      case Act.suspend:
        lesson.suspend();
      case Act.resume:
        lesson.resume();
      case Act.rate:
        rate(Rating.values[pick % 4]);
      case Act.retry:
        lesson.retry();
      case Act.failWrite:
        files.nextWrite = const ProgressFailed('disk full');
      case Act.failLogs:
        logsFailed = async.elapsed;
        files.logAs = files.logAs == null
            ? const ProgressFailed('disk full')
            : null;
      case Act.days:
        skipped += Duration(hours: pick % 100);
    }
  }

  bool get canLeave =>
      !lesson.suspended &&
      lesson.state is! SavingLine &&
      lesson.state is! SittingOver;

  void forgive(LineKey key) => owed.removeWhere((o) => o.$1 == key);

  void rate(Rating rating) {
    final waits = !lesson.suspended && lesson.state is AwaitingRating;
    // The user's own word: what they call known is no longer owed.
    if (waits && !c.replay && rating != Rating.again) forgive(lesson.line.key);
    if (waits) chosen = rating;
    lesson.rate(rating);
  }

  void proceed() {
    if (!lesson.suspended && lesson.state is AwaitingRating) {
      return rate(missed ? Rating.again : Rating.good);
    }
    lesson.proceed();
  }

  void elapse(Duration time) {
    final held = lesson.suspended ? (lesson.drill, lesson.state) : null;
    async.elapse(time);
    // A grade under way may still be refused, which puts its line up again.
    final refused = held?.$2 is! LineNotSaved && lesson.state is LineNotSaved;
    if (held != null && !refused) {
      expect(lesson.drill, same(held.$1), reason: 'time passed while away');
    }
  }

  /// Everything mended, a user who knows it all plays to the end.
  void playOut() {
    if (files.logAs != null) logsFailed = async.elapsed;
    files
      ..nextWrite = null
      ..logAs = null;
    lesson.resume();
    var turns = 0;
    while (lesson.state is! SittingOver) {
      expect(++turns, lessThan(1500), reason: 'the sitting never ends');
      switch (lesson.state) {
        case AwaitingRating():
          proceed();
        case LineNotSaved():
          lesson.retry();
        case _ when lesson.drill.stage is Showing:
          lesson.next();
        case _ when asking:
          play(expected.uci);
        case _:
          break;
      }
      async.elapse(const Duration(seconds: 2));
      settled();
    }
    async.elapse(const Duration(seconds: 2));
    if (c.kind == SittingKind.line && !c.replay) owed.clear();
    expect(owed, isEmpty, reason: 'missed and never asked again');
    expect(files.reviews, progress.reviews, reason: 'rows on disk');
    expect(
      lesson.recap.lines,
      inInclusiveRange(rounds.length, {...rounds.keys, ...left}.length),
    );
    if (left.isEmpty) {
      expect(
        lesson.recap.clean,
        rounds.keys.where((key) => outcomes[key]!.every((o) => !o.$2)).length,
      );
    }
  }

  // ---------------------------------------------------------------- answers

  bool get asking => lesson.claim.onMove != null;
  MoveNode get expected => lesson.line.moves[lesson.drill.shown];

  /// The legal moves here that are not the line's: those another line of the
  /// repertoire plays, or those none does.
  List<MoveNode> legal({required bool sibling}) {
    if (!asking) return const [];
    final fen = lesson.drill.fen;
    return [
      for (final move in legalMovesOf(
        Chess.fromSetup(Setup.parseFen(fen.value)),
      ))
        if (moveNode(fen, move) case final node?)
          if (node.fen.position != expected.fen.position)
            if (repertoire.contains((fen.position, node.fen.position)) ==
                sibling)
              node,
    ];
  }

  /// The move of a quiz the user did not know.
  void forgot(TrainingLine line, _Move move) {
    misses++;
    answered.remove(move);
    taught.remove(move);
    known.remove(move);
    owed.add((line.key, move));
  }

  void hint() {
    final drill = lesson.drill;
    final asked =
        !lesson.suspended && lesson.state is Drilling && drill.stage is Asking;
    lesson.hint();
    if (!asked) return expect(lesson.drill, same(drill));
    if (drill.pass == Pass.quiz) {
      forgot(lesson.line, moveAt(lesson.line, drill.shown));
    }
  }

  void play(String uci) {
    final drill = lesson.drill;
    final line = lesson.line;
    final node = legalNode(drill.fen, uci);
    final right = node.fen.position == expected.fen.position;
    final theirs = repertoire.contains((drill.fen.position, node.fen.position));
    final move = moveAt(line, drill.shown);
    final missed = lesson.recap.misses.length;
    if (drill.stage is Correcting && !right) {
      lesson.play(uci);
      expect(lesson.drill, same(drill), reason: 'the right one is waited for');
      return;
    }
    final helped = switch (drill.stage) {
      Correcting() || Asking(hinted: true) => right,
      _ => false,
    };
    // A move played with help proves nothing but in a walkthrough.
    final counts = !helped || drill.pass == Pass.walkthrough;
    if (counts && (right || !theirs)) {
      final quiz = drill.pass == Pass.quiz;
      if (quiz && right) {
        rights++;
        answered.add(move);
      } else if (quiz) {
        forgot(line, move);
      } else if (right && drill.pass == Pass.walkthrough) {
        taught.add(move);
      }
      (given[line.key] ??= []).add('${drill.shown}:${node.san}');
      if (drill.pass != Pass.walkthrough) {
        streaks[(line.key, drill.shown)] = streakAfter(
          streaks[(line.key, drill.shown)],
          key: line.key,
          ply: drill.shown,
          correct: right,
        );
      }
    }
    // An earlier answer the log did not take may be logged now.
    int wrongs() => files.attempts
        .where((a) => !a.correct && a.fen == drill.fen && a.played == node.san)
        .length;
    final before = wrongs();
    lesson.play(uci);
    settled();
    if (right || theirs) {
      expect(lesson.drill.stage, isNot(isA<Missed>()), reason: 'told wrong');
      expect(lesson.recap.misses, hasLength(missed), reason: 'told wrong');
      expect(wrongs(), before);
    } else if (lesson.state is! LineNotSaved) {
      expect(lesson.drill.stage, isA<Missed>());
    }
    if (theirs && !right) {
      expect(lesson.drill.missed, drill.missed);
    }
  }

  static MoveNode legalNode(Fen fen, String uci) => moveNode(
    fen,
    legalMovesOf(
      Chess.fromSetup(Setup.parseFen(fen.value)),
    ).firstWhere((move) => move.uci == uci),
  )!;

  // ------------------------------------------------------------------- laws

  void startLine() {
    seen = lesson.drill;
    final key = seen.line.key;
    final unsaved = (outcomes[key] ?? []).skip(
      files.history.where((row) => row.key == key).length,
    );
    rowBefore = unsaved.any((grade) => grade.$1 == Rating.again.name)
        ? null
        : files.reviews[key];
    before = {...answered};
    misses = rights = 0;
    finishedRound = false;
    stage(lesson.drill);
  }

  Object? broken;
  StackTrace? brokenAt;

  /// A notifier reports what a listener throws and goes on, so the first law
  /// broken is kept for [settled].
  void listen() {
    try {
      watch();
    } on Object catch (error, at) {
      broken ??= error;
      brokenAt ??= at;
    }
  }

  void settled() {
    async.flushMicrotasks();
    if (broken case final error?) Error.throwWithStackTrace(error, brokenAt!);
    for (final key in outcomes.keys) {
      landed(key);
    }
  }

  /// The lesson changed: each stage it goes through is held to the laws.
  void watch() {
    final drill = lesson.drill;
    if (!lesson.suspended) {
      expect(
        lesson.claim.onMove != null,
        lesson.state is Drilling && drill.takesMoves,
      );
    }
    saved();
    if (identical(drill, seen) || lesson.state is SittingOver) return;
    if (!identical(drill.line, seen.line) || finishedRound) {
      restarted = missedBefore = false;
      grading = null;
      startLine();
      return;
    }
    seen = drill;
    stage(drill);
  }

  void stage(Drill drill) {
    final line = drill.line;
    final again = rounds.containsKey(line.key);
    switch (drill.stage) {
      case Passing() when line.isYours(drill.ply):
        final move = moveAt(line, drill.ply);
        expect(
          answered.contains(move) ||
              drill.pass == Pass.walkthrough &&
                  (taught.contains(move) || known.contains(move)),
          isTrue,
          reason: 'played for the user, who never got it right',
        );
        expect(c.kind, isNot(SittingKind.line));
      case Showing() when c.kind != SittingKind.line && !restarted:
        final move = moveAt(line, drill.ply);
        expect(
          known.contains(move) ||
              taught.contains(move) ||
              answered.contains(move),
          isFalse,
          reason: 'taught twice',
        );
      // The same question, once the piece has been shown.
      case Asking(hinted: true):
        break;
      case Asking():
        final move = moveAt(line, drill.shown);
        owed.removeWhere((o) => o.$2 == move);
        if (drill.pass != Pass.quiz || again || restarted) break;
        if (c.kind == SittingKind.line || !before.contains(move)) break;
        final last = [
          for (var ply = 0; ply < line.moves.length; ply++)
            if (line.isYours(ply)) ply,
        ].last;
        expect(drill.shown, last, reason: 'asked over again');
      case _:
        break;
    }
  }

  /// What each line was graded, oldest first, whether or not it is saved, and
  /// the rating the user chose for the one on the board.
  final outcomes = <LineKey, List<(String, bool)>>{};
  Rating? chosen;
  LessonState state = const Drilling();

  /// The row of the line on the board as it came up, and when its save began.
  /// None when a miss of the line still waits to be saved: it lands first and
  /// starts the line over, whatever the row on disk says.
  Review? rowBefore;
  late DateTime savedAt;

  /// Remembering a line before it was due never brings it back sooner,
  /// however the schedule is spread.
  void neverSooner(Review now) {
    final was = rowBefore;
    if (was == null || was.untrained || was.dueAt(savedAt)) return;
    if (now.lastRating == Rating.again.name) return;
    expect(now.intervalDays, greaterThanOrEqualTo(was.intervalDays));
    expect(now.due!.isBefore(was.due!), isFalse, reason: 'due sooner');
  }

  /// The history of [key] says what the line was graded, in order, with
  /// nothing twice and nothing made up.
  List<(String, bool)> landed(LineKey key) {
    final rows = [
      for (final row in files.history)
        if (row.key == key) (row.rating, row.mistake),
    ];
    expect(outcomes[key]!.take(rows.length), rows);
    return rows;
  }

  /// A line is graded on what was answered: by the lesson as soon as nothing
  /// more is asked of it, or by the user. Once the next one is up, the files
  /// hold all of it.
  void saved() {
    final was = state;
    state = lesson.state;
    final drill = lesson.drill;
    if (c.rateReviews) {
      if (state is SavingLine && was is AwaitingRating) grade(chosen!);
    } else if (state is Drilling && drill.settled != null) {
      final rating = missed ? Rating.again : Rating.good;
      if (grading == null || rating.index < grading!.index) grade(rating);
      grading ??= rating;
      if (rating == Rating.again) grading = rating;
    }
    if (state is LineNotSaved) grading = null;
    final wentOn =
        (was is SavingLine ||
            !c.rateReviews && was is Drilling && seen.settled != null) &&
        (state is SittingOver && was is! SittingOver ||
            state is Drilling && drill.settled == null);
    if (wentOn) leaving ? left.add(seen.line.key) : written(seen.line.key);
  }

  void grade(Rating rating) {
    savingSince = async.elapsed;
    savedAt = progress.now;
    graded = true;
    expect(rights + misses, greaterThan(0), reason: 'graded on nothing');
    (outcomes[lesson.line.key] ??= []).add((rating.name, missed));
  }

  void written(LineKey key) {
    expect(landed(key), outcomes[key], reason: 'the grade was not written');
    expect(files.reviews[key], progress.reviews[key]);
    neverSooner(files.reviews[key]!);
    for (final MapEntry(key: (line, ply), :value) in streaks.entries) {
      if (line != key || !graded) continue;
      expect(files.streaks[(line: line, ply: ply)], value);
    }
    final logged = [
      for (final a in files.attempts)
        if (a.key == key) '${a.ply}:${a.played}',
    ];
    if (files.logAs != null) logsFailed = async.elapsed;
    // Practice after the grade may still be on its way to the log.
    if (graded && savingSince > logsFailed + files.takes) {
      expect(logged..sort(), [...?given[key]]..sort());
    }
    if (outcomes[key]!.last.$1 != 'again') forgive(key);
    rounds[key] = (rounds[key] ?? 0) + 1;
    finishedRound = true;
  }

  void countsMatchQueues() {
    final counts = countsOf(lines, progress.reviews, progress.now);
    expect(
      counts[LineStatus.untrained],
      toLearn(lines, progress.reviews, progress.now).length,
    );
    expect(
      counts[LineStatus.due],
      dueNow(lines, progress.reviews, progress.now).length,
    );
  }
}

void main() {
  forAll(
    'whatever the user does, a sitting is fair, remembers and ends',
    _cases,
    (c) => fakeAsync((async) => _Run(c, async).run()),
    runs: 500,
    regressionSeeds: [
      701345,
      806681,
      806705,
      806528,
      806659,
      806683,
      100817,
      150061,
    ],
  );
}
