import 'dart:async';

import 'package:flutter/foundation.dart';

import '../chess/training/training_line.dart';
import '../features/trainer/trainer.dart';
import '../features/trainer/trainer_state.dart';
import '../storage/chapter_files.dart';
import '../workspace/reading/edit_switch.dart';
import '../workspace/workspace.dart';
import '../workspace/workspace_tabs.dart';
import 'mode.dart';
import 'mode_view.dart';
import 'workspace_requests.dart';

/// The ways into training and out of it: the switch at the foot of the card
/// in Repertoires, what the list starts, and what a lesson or the lines send
/// to the rest of the window.
final class TrainDoors {
  TrainDoors({
    required this.requests,
    required this.workspace,
    required this.trainer,
    required this.editing,
    required this.view,
    required this.mounted,
  });

  final WorkspaceRequests requests;
  final Workspace workspace;
  final Trainer trainer;

  /// Whether the mode on screen is on Edit.
  final ValueNotifier<bool> editing;

  /// The mode on screen now.
  final ModeView Function() view;

  /// Whether the window is still there to answer.
  final bool Function() mounted;

  /// Turns the card of Repertoires. Leaving a lesson for Read or Edit pauses
  /// it and puts its line on the board at the move it had come to, so what
  /// is noted there is noted on the line being trained; Back goes to the
  /// lesson. A line whose file has gone leaves the board as it is, and one
  /// the user would not leave a draft for leaves everything.
  Future<void> turn(CardSide side) async {
    if (requests.mode != Mode.repertoires) return;
    if (side == CardSide.train) return requests.train(true);
    final line = requests.training && trainer.underWay
        ? trainer.lessonToRead
        : null;
    if (line != null && line.game == null) {
      final board = workspace.session.source;
      trainer.suspend();
      trainer.selection.looksAt(line.ref);
      final result = await requests.readInRepertoires(line.ref, line.sans);
      if (!mounted()) return;
      if (result is RequestDropped) {
        if (requests.training && workspace.session.source == board) {
          trainer.resume();
        }
        return;
      }
    }
    requests.train(false);
    if (requests.mode != Mode.repertoires) return;
    editing.value = side == CardSide.edit;
  }

  /// A line sent to be read: its chapter on the board at the position, and
  /// its moves up unless only the board was to move.
  Future<void> readLine(LineToRead line) async {
    if (requests.training) trainer.selection.looksAt(line.ref);
    final result = await requests.openAt(line.ref, line.sans, game: line.game);
    if (!mounted() || result is! RequestDone || line.place == ReadIn.board) {
      return;
    }
    requests.train(false);
    view().show(WorkspaceTab.moves);
  }

  /// A chapter just made, up to be written in.
  Future<void> write(ChapterRef ref) async {
    requests.train(false);
    await requests.open(ref);
  }

  /// One chapter trained alone, and on the board.
  Future<void> trainChapter(ChapterRef ref) async {
    trainer.selection.showChapter(ref);
    await requests.open(ref);
  }

  /// [repertoire] trained whole. A sitting that is not over comes back up
  /// instead: it is not put away for another unasked.
  void trainRepertoire(RepertoireFolder repertoire) {
    _toTrain();
    if (!trainer.underWay) trainer.selection.showRepertoire(repertoire);
  }

  /// A sitting over the opening book in use: its lines due, or new ones.
  Future<void> startToday({required bool due}) async {
    _toTrain();
    await trainer.startBook(due: due, wanted: () => requests.training);
  }

  /// A sitting over the lines [pick] takes out of the opening book in use:
  /// the ones an opponent is likely to go into. The chapter that comes back
  /// up with Repertoires is not what is trained. As in [trainRepertoire], a
  /// sitting that is not over comes back up instead.
  Future<void> trainChosen(
    List<TrainingLine> Function(List<TrainingLine> book) pick,
  ) async {
    var nothing = false;
    if (!trainer.underWay) {
      trainer.selection.looksAt(requests.documents.latestIn(Mode.repertoires));
    }
    _toTrain();
    if (trainer.underWay) return;
    await trainer.startChosen((book) {
      final lines = pick(book);
      nothing = lines.isEmpty;
      return lines;
    }, wanted: () => requests.training);
    if (nothing && mounted()) {
      requests.status.say(
        'Your book has only model games or paused lines there.',
      );
    }
  }

  /// Back to the paused sitting, going on.
  void resume() {
    _toTrain();
    trainer.resume();
  }

  void _toTrain() {
    requests
      ..switchTo(Mode.repertoires)
      ..train(true);
    view().show(WorkspaceTab.train);
  }

  /// A PGN from a file into the repertoires, trained whole at once.
  Future<void> importCourse() async {
    final result = await requests.imports.importFile();
    if (!mounted() || result is! RequestDone || !requests.training) return;
    final source = workspace.session.source;
    final selection = trainer.selection;
    final folder = selection.repertoires
        .where((r) => r.chapters.any((c) => c.path == source?.path))
        .firstOrNull;
    if (folder == null) return;
    selection
      ..looksAt(source)
      ..showRepertoire(folder);
  }

  Future<void> studyLesson() async {
    final trainer = this.trainer;
    final lesson = trainer.lesson;
    if (lesson == null || lesson.suspended) return;
    final line = lesson.line;
    final shown = lesson.drill.shown;
    trainer.suspend();
    final result = await requests.analysis.openLine(
      root: line.start,
      sans: line.moves.map((m) => m.san).toList(),
      ply: shown,
      side: line.side,
    );
    if (!mounted() || trainer.lesson != lesson) return;
    if (result is! RequestDone) {
      trainer.resume();
      return;
    }
    if (!requests.training) return;
    if (!view().layout.isOpen(WorkspaceTab.analysis)) {
      view().layout.reveal(WorkspaceTab.analysis);
    }
    unawaited(workspace.analysis.enable());
  }
}
