import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../chess/pgn/chapter.dart';
import '../chess/pgn/study.dart';
import '../chess/players/player.dart';
import '../diagnostics/log.dart';
import '../features/players/player_analysis.dart';
import '../features/players/players.dart';
import '../features/players/prep_sheet.dart';
import '../features/study/studies.dart';
import '../features/study/studies_state.dart';
import '../features/trainer/trainer.dart';
import '../storage/chapter_files.dart';
import '../storage/pgn_document_store.dart';
import '../ui/file_names.dart';
import '../workspace/document/study_choice.dart';
import '../workspace/document/study_drafts.dart';
import '../workspace/workspace.dart';
import 'environment.dart';
import 'workspace_requests.dart';

/// The studies prepared against a person or a group: found or made, linked
/// from their record, opened, trained, added to and exported.
///
/// It crosses modes, so it is the window's and not Players': the studies are
/// Study's files, the lines come off the board, and what is wrong is said in
/// the bar. A study made and not linked, because the record could not be
/// saved, is found again under its name the next time.
final class PrepStudies {
  PrepStudies({
    required this.env,
    required this.workspace,
    required this.requests,
    required this.studies,
    required this.trainer,
    required this.directory,
    required this.analysis,
  });

  final AppEnvironment env;
  final Workspace workspace;
  final WorkspaceRequests requests;
  final Studies studies;
  final Trainer trainer;
  final Players directory;
  final PlayerAnalysis analysis;
  bool _disposed = false;

  void dispose() => _disposed = true;

  /// The app waits for [work] before it closes: it is several writes, each
  /// begun after the one before, and stopping between them would leave a
  /// file that nothing names.
  Future<T> _owed<T>(Future<T> work) {
    env.pendingWrites.watch(this, work);
    return work;
  }

  /// [player]'s prep study: the linked one when it is there, otherwise made
  /// under its usual name (or adopted when that file is already there) and
  /// linked. Null after saying why not.
  Future<ChapterRef?> _study(Player player) async {
    player =
        directory.players.where((p) => p.id == player.id).firstOrNull ?? player;
    final linked = player.text('prep_file');
    final usable = await _linked(linked, '${player.name}’s prep study');
    if (_disposed || usable == null) return null;
    if (usable) return ChapterRef.at(linked);
    final name = 'Prep – ${player.name}';
    final ref = ChapterRef.at(
      p.join(
        env.folders.studies,
        '${safeFileName(name, fallback: 'Prep-${player.id}')}.pgn',
      ),
    );
    final text = [
      for (final side in Side.values)
        newStudyChapterText(
          study: name,
          chapter: side == Side.white ? 'As White' : 'As Black',
          orientation: side,
        ),
    ].join('\n\n');
    final made = await env.store.create(ref, '$text\n');
    if (_disposed) return null;
    // A file already under this name was made by an earlier click whose
    // link was not saved; it is adopted unless someone else links it.
    if (made is! Created &&
        (made is! Collision || _linkedElsewhere(ref, except: player.id))) {
      requests.status.say(
        'Could not create the prep study. A file with that name may already exist; use Link study to open it.',
      );
      return null;
    }
    unawaited(studies.refresh());
    final saved = await directory.save(
      player.edited({'prep_file': ref.path}),
      expected: player,
    );
    if (!saved) {
      requests.status.say(
        directory.needsRetry
            ? 'The prep study is saved, but the link to ${player.name} was not. Retry the player save.'
            : 'The prep study is saved, but the link to ${player.name} was not. Press Prep study again to link it.',
      );
      return null;
    }
    return ref;
  }

  /// Whether the study linked at [path] opens: false when there is no link
  /// or its file is gone, so a new one may be made; null after saying that
  /// the file is there but cannot be read, which is never replaced.
  Future<bool?> _linked(String path, String what) async {
    if (path.isEmpty) return false;
    switch (await env.store.open(ChapterRef.at(path))) {
      case Opened():
        return true;
      case Absent():
        return false;
      case Unreadable():
        if (!_disposed) {
          requests.status.say(
            '$what ${p.basename(path)} could not be read. Unlink it to start a new one.',
          );
        }
        return null;
    }
  }

  /// Whether a player or group already links [ref], as a prep study or
  /// through Link study, so that a file found under a derived name is theirs
  /// and not one to adopt. The player [except] may adopt a file they linked
  /// themselves. Case is ignored: names differing only by case share one
  /// file on Windows and macOS.
  bool _linkedElsewhere(ChapterRef ref, {String? except}) {
    bool same(Object? path) =>
        path is String &&
        path.isNotEmpty &&
        p.equals(path.toLowerCase(), ref.path.toLowerCase());
    return directory.players.any(
          (person) =>
              same(person.text('prep_file')) ||
              (person.id != except &&
                  person.studies.any((link) => same(link.path))),
        ) ||
        directory.groups.any((g) => same(g.study));
  }

  Future<void> openStudy(Player player) async {
    final ref = await _owed(_study(player));
    if (_disposed || ref == null) return;
    await requests.openStudy(ref);
  }

  Future<void> openLinkedStudy(String path, String? chapter) async {
    final ref = ChapterRef.at(path);
    var index = 0;
    if (chapter != null) {
      final read = await env.store.open(ref);
      if (read is! Opened || _disposed) {
        requests.status.say('This linked study could not be read.');
        return;
      }
      final parsed = await readChapter(name: ref.name, text: read.text);
      final match = studyChapters(
        parsed.lines,
      ).where((c) => c.name == chapter).firstOrNull;
      if (match == null) {
        requests.status.say(
          'The linked chapter "$chapter" is no longer in this study.',
        );
        return;
      }
      index = match.index;
    }
    if (_disposed) return;
    await requests.openStudy(ref, chapter: index);
  }

  Future<void> openGroupStudy(PlayerGroup group) async {
    final made = await _owed(_groupStudy(group));
    if (_disposed || made == null) return;
    await openLinkedStudy(made.ref.path, null);
    _sayLeftOut(made.leftOut);
  }

  /// The group study in Study’s Train pane, every chapter as a line
  /// trained from its own side, created first when the group has none.
  Future<void> trainGroupStudy(
    PlayerGroup group, {
    VoidCallback? onOpened,
  }) async {
    final made = await _owed(_groupStudy(group));
    if (_disposed || made == null) return;
    final opened = await requests.openStudy(made.ref);
    if (_disposed || opened is! RequestDone) return;
    trainer.trainStudy();
    onOpened?.call();
    _sayLeftOut(made.leftOut);
  }

  /// Said after the study opens, since opening clears the status bar.
  void _sayLeftOut(List<String> names) {
    if (names.isEmpty || _disposed) return;
    requests.status.say(
      'Left out ${names.join(', ')}: their prep study is missing or unreadable.',
    );
  }

  /// Every member's study as chapters of the group study [name], and the
  /// members whose study could not be read.
  Future<({List<String> chapters, List<String> skipped})> _memberChapters(
    PlayerGroup group,
    String name,
  ) async {
    final chapters = <String>[];
    final skipped = <String>[];
    for (final person in directory.players.where((p) => group.contains(p.id))) {
      if (person.text('prep_file').isEmpty) continue;
      final read = await env.store.open(
        ChapterRef.at(person.text('prep_file')),
      );
      // A missing or unreadable member study is left out, not fatal.
      if (read is! Opened) {
        skipped.add(person.name);
        continue;
      }
      final study = await readChapter(name: person.name, text: read.text);
      for (final chapter in studyChapters(study.lines)) {
        final tree = study.lines[chapter.index].tree;
        if (tree == null || tree.isEmpty) continue;
        chapters.add(
          newStudyChapterText(
            study: name,
            chapter: '${person.name} · ${chapter.name}',
            orientation: chapter.orientation,
            root: tree.rootFen,
            moves: tree,
          ),
        );
      }
    }
    return (chapters: chapters, skipped: skipped);
  }

  /// The group's study, created once from its members' non-empty prep
  /// chapters and linked from the group, with the members whose prep study
  /// could not be read and was left out; null after saying why not.
  Future<({ChapterRef ref, List<String> leftOut})?> _groupStudy(
    PlayerGroup group,
  ) async {
    final linked = group.study;
    final usable = await _linked(linked, 'The group study');
    if (_disposed || usable == null) return null;
    if (usable) return (ref: ChapterRef.at(linked), leftOut: const <String>[]);
    final name = 'Prep – ${group.name}';
    try {
      final (:chapters, :skipped) = await _memberChapters(group, name);
      if (_disposed) return null;
      if (chapters.isEmpty) {
        chapters.add(newStudyText(study: name, chapter: 'Preparation'));
      }
      final ref = ChapterRef.at(
        p.join(
          env.folders.studies,
          '${safeFileName(name, fallback: 'Group-${group.id}')}.pgn',
        ),
      );
      final made = await env.store.create(ref, '${chapters.join('\n\n')}\n');
      // As for a player's study: one left by a link that was not saved.
      if (made is! Created && (made is! Collision || _linkedElsewhere(ref))) {
        if (!_disposed) {
          requests.status.say(
            'A study with this name already exists. Rename the group or link its existing study.',
          );
        }
        return null;
      }
      if (_disposed) return null;
      if (!await directory.saveGroup(
        group.edited({'study': ref.path}),
        expected: group,
      )) {
        return null;
      }
      await studies.refresh();
      // An adopted study was seeded earlier, not from what was read now.
      return (ref: ref, leftOut: made is Created ? skipped : const <String>[]);
    } on Object catch (error) {
      log.w('make the study of ${group.name}', error);
      if (!_disposed) requests.status.say('Could not make the group study.');
      return null;
    }
  }

  Future<void> exportGroup(PlayerGroup group, {bool copy = false}) async {
    try {
      final text = await prepSheet(group, directory.players, env.store);
      if (_disposed) return;
      if (copy) {
        await Clipboard.setData(ClipboardData(text: text));
        if (!_disposed) {
          requests.status.say(
            'Prep sheet copied, including saved lines.',
            problem: false,
          );
        }
        return;
      }
      final exporter = env.exportText;
      if (exporter == null) {
        requests.status.say('File export is unavailable. Use Copy prep sheet.');
        return;
      }
      final path = await exporter(
        '${safeFileName(group.name, fallback: 'Prep-sheet')}.md',
        text,
      );
      if (!_disposed && path != null) {
        requests.status.say('Saved $path', problem: false);
      }
    } on Object catch (error) {
      log.w('export the prep sheet of ${group.name}', error);
      if (!_disposed) {
        requests.status.say('Could not export the prep sheet: $error');
      }
    }
  }

  /// Whether the board has moves on it that [saveLine] could add.
  bool get hasLine =>
      workspace.session.cursor.value.indexes.isNotEmpty ||
      workspace.session.cursor.commentLine.value != null;

  /// Adds the line on the board to the prep study of the person open. They
  /// stay up; the bar says it was added, with the way there.
  Future<void> saveLine() async {
    final player = analysis.player;
    if (player == null) return;
    final side = analysis.side.opposite;
    final cursor = workspace.session.cursor;
    // Taken now: the user may open another document while the study is made.
    final board = foundLineDraft(workspace.session);
    if (board == null) return;
    final shown = cursor.commentLine.value;
    final at = [
      for (final move in workspace.session.tree!.lineTo(cursor.value)) move.san,
      if (shown != null)
        for (final move in shown.moves.take(shown.at + 1)) move.san,
    ];
    final as = side == Side.white ? 'As White' : 'As Black';
    final added = await _owed(
      _addToStudy(
        player,
        ChapterDraft(
          name: board.name.isEmpty ? as : '$as, ${board.name}',
          orientation: side,
          moves: board.moves,
          tags: board.tags,
          result: board.result,
        ),
      ),
    );
    if (_disposed || added == null) return;
    switch (added.result) {
      case StudyDone(:final chapter):
        requests.status.say(
          'Added to the prep study.',
          action: (
            label: 'Open',
            onPressed: () => unawaited(
              requests.openStudy(added.ref, chapter: chapter ?? 0, at: at),
            ),
          ),
          problem: false,
        );
      case StudyProblem(:final sentence):
        requests.status.say(sentence);
    }
  }

  /// [chapter] added to [player]'s prep study, made first when they have
  /// none; null when it could not be, which has been said.
  Future<({ChapterRef ref, StudyResult result})?> _addToStudy(
    Player player,
    ChapterDraft chapter,
  ) async {
    final ref = await _study(player);
    if (_disposed || ref == null) return null;
    final result = await studies.addChapters(IntoStudy(ref), [chapter]);
    return (ref: ref, result: result);
  }
}
