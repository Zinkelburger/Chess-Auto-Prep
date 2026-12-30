import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../chess/opponent_model.dart';
import '../chess/pgn/chapter.dart';
import '../chess/pgn/study.dart';
import '../chess/players/download_range.dart';
import '../chess/players/player.dart';
import '../diagnostics/log.dart';
import '../engines/move_policy.dart';
import '../features/players/master_player_games.dart';
import '../features/players/player_analysis.dart';
import '../features/players/player_book.dart';
import '../features/players/player_hunt.dart';
import '../features/players/players.dart';
import '../features/players/prep_sheet.dart';
import '../features/players/saved_games.dart';
import '../features/study/studies.dart';
import '../features/study/studies_state.dart';
import '../features/trainer/trainer.dart';
import '../storage/chapter_files.dart';
import '../storage/master_players.dart' show MasterPerson;
import '../storage/my_games_files.dart';
import '../storage/pgn_document_store.dart';
import '../storage/pgn_file_import.dart';
import '../ui/file_names.dart';
import '../workspace/document/study_choice.dart';
import '../workspace/document/study_drafts.dart';
import '../workspace/workspace.dart';
import 'environment.dart';
import 'mode.dart';
import 'workspace_requests.dart';

/// Composition and cross-mode doors for the shared player directory and
/// corpus. Who is open is the window's to know ([WorkspaceRequests.opened]);
/// this reads their games once they are on screen.
final class PlayerModes {
  PlayerModes(
    this.env,
    this.workspace,
    this.requests,
    this.studies,
    GamesCache cache,
    this.trainer,
  ) {
    directory = Players(
      env.players,
      env.pendingWrites,
      lookupRating: env.playerRating,
      findPlayers: env.findPlayers,
    );
    analysis = PlayerAnalysis(
      documents: env.store,
      cache: cache,
      sites: env.gameSites,
      pending: env.pendingWrites,
    );
    hunt = PlayerHunt(
      analysis,
      () => env.startJobEngine(),
      jobs: workspace.jobs,
      model: ChosenModel(env.models, _chosenModel),
      chosenModel: _chosenModel,
      reports: env.playerReports,
    );
    book = PlayerBook(
      analysis,
      workspace.tree.moves,
      workspace.shelf,
      workspace.books,
    );
    saved = SavedGames(
      directory,
      cache,
      env.store,
      env.playerReports,
      env.accounts,
    );
    requests
      ..openedName = _nameOf
      ..addListener(_followOpened);
    analysis.addListener(_readNext);
    directory
      ..addListener(_followDirectory)
      ..addListener(_followOpened)
      ..addListener(nameTabs);
    env.settings.addListener(_followSettings);
  }

  OpponentModel _chosenModel() => env.settings.value.opponentModel;

  /// A report made with one opponent model gives way when another is chosen.
  void _followSettings() => hunt.configure();

  final AppEnvironment env;
  final Workspace workspace;
  final WorkspaceRequests requests;
  final Studies studies;
  final Trainer trainer;
  late final Players directory;
  late final PlayerAnalysis analysis;
  late final PlayerHunt hunt;
  late final PlayerBook book;
  late final SavedGames saved;

  /// Players' games out of the master games database.
  late final master = MasterPlayerGames(
    corpus: env.masterCorpus,
    database: env.masterGames,
    documents: env.store,
    folder: p.join(env.folders.collections, 'master games'),
    pending: env.pendingWrites,
  );
  bool _disposed = false;

  /// The id of somebody added just now, whose games are fetched as they are
  /// opened.
  String? _added;

  /// The player under analysis as the directory has them now: what is
  /// edited is what the next reload, download or retry uses, and a new
  /// account, name, ID or file reads the open person's games again.
  void _followDirectory() {
    final chosen = analysis.player;
    if (_disposed || chosen == null) return;
    final current = directory.players
        .where((p) => p.id == chosen.id)
        .firstOrNull;
    if (current == null || identical(current, chosen)) return;
    analysis.follow(
      current,
      shown: requests.opened(Mode.players) == current.id,
    );
  }

  String? _nameOf(Mode mode, String id) => mode == Mode.players
      ? directory.players.where((p) => p.id == id).firstOrNull?.name
      : null;

  /// The tabs of what is up beside people go by those there are, once they
  /// are read.
  void nameTabs() {
    if (!_disposed && directory.loaded) requests.documents.openedChanged();
  }

  /// Reads the games of the person open in Players once they are on screen
  /// and the directory is read, not before. Someone removed since is let go,
  /// which leaves the mode on its list.
  void _followOpened() {
    final id = requests.opened(Mode.players);
    if (_disposed || id == null || !directory.loaded) return;
    final player = directory.players.where((p) => p.id == id).firstOrNull;
    if (player == null) {
      log.i('players: the person open is no longer saved');
      return requests.openedGone(Mode.players);
    }
    if (requests.mode != Mode.players || analysis.player?.id == id) return;
    hunt.stop();
    unawaited(
      analysis.select(
        player,
        download: id == _added && player.accounts.isNotEmpty,
      ),
    );
  }

  /// Once the person open in a group is read, so is the next in it.
  void _readNext() {
    if (_disposed || analysis.busy || analysis.corpus == null) return;
    final next = directory.after(analysis.player?.id);
    if (next != null) analysis.readAhead(next);
  }

  /// Opens [player]. Their games are read again when they are the person
  /// opened last, since they may have changed on disk, but a read or an
  /// engine run under way goes on.
  void choose(Player player) {
    final again =
        analysis.player?.id == player.id && !analysis.busy && !hunt.running;
    requests.openFromPage(Mode.players, player.id);
    if (again) unawaited(analysis.select(player));
  }

  /// Opens [player], added just now, and gets their games from the accounts
  /// they were given, as far back as Get games starts with.
  void openAdded(Player player) {
    _added = player.id;
    choose(player);
    _added = null;
  }

  /// Back to the list, as it was left.
  void showDirectory() => requests.showPage(Mode.players);

  Future<void> download(PlayerDownloadRange range) async {
    final chosen = analysis.player;
    if (chosen == null || analysis.busy) return;
    final current =
        directory.players.where((p) => p.id == chosen.id).firstOrNull ?? chosen;
    final next = current.edited({'download': range.json});
    if (await directory.save(next, expected: current) &&
        !_disposed &&
        analysis.player?.id == chosen.id) {
      await analysis.select(next, download: true);
    }
  }

  Future<void> importPgn() async {
    final player = analysis.player;
    if (player == null) return;
    final path = await env.viewerPicker.pickPgn();
    if (path == null || _disposed) return;
    final linked = await _owed(
      _link(player, path, (now, file) => now.withStrings('pgn_files', [file])),
    );
    if (linked != null && !_disposed && analysis.player?.id == player.id) {
      await analysis.select(linked);
    }
  }

  /// The app waits for [work] before it closes: it is several writes, each
  /// begun after the one before, and stopping between them would leave a
  /// file that nothing names.
  Future<T> _owed<T>(Future<T> work) {
    env.pendingWrites.watch(this, work);
    return work;
  }

  /// Brings the PGN at [path] into Documents and links it to [player] as
  /// [edit] says; the player with the link, or null after saying why not.
  Future<Player?> _link(
    Player player,
    String path,
    Player? Function(Player now, String file) edit,
  ) async {
    final imported = await env.fileImport.insideDocuments(path);
    if (_disposed) return null;
    switch (imported) {
      case ImportFailed(:final detail):
        requests.status.say(detail);
        return null;
      case FileToOpen(path: final inside):
        final current = directory.players
            .where((p) => p.id == player.id)
            .firstOrNull;
        if (current == null) return null;
        final next = edit(current, inside);
        if (next == null) return null;
        return await directory.save(next, expected: current) ? next : null;
    }
  }

  /// Adds the master games of [chosen], who are [player], to the player's
  /// file of them, links it and analyses the games with the rest. What
  /// went wrong, or null when they are added.
  Future<String?> addMasterGames(
    Player player,
    List<MasterPerson> chosen,
  ) async {
    Player? now() =>
        directory.players.where((p) => p.id == player.id).firstOrNull;
    final current = now();
    if (current == null) return '${player.name} is no longer saved.';
    final kept = await master.keep(
      current,
      chosen,
      linkedElsewhere: (path) => directory.players.any(
        (other) =>
            other.id != player.id &&
            [...other.files, ?other.masterFile].any(
              // Names differing only by case share a file on some systems.
              (file) => p.equals(file.toLowerCase(), path.toLowerCase()),
            ),
      ),
      // The record may have been saved meanwhile; the edit is refused
      // rather than written over it.
      save: (next, {required expected}) async =>
          await directory.save(next, expected: expected)
          ? null
          : directory.error ?? 'The games are not linked. Add them again.',
    );
    if (_disposed) return null;
    switch (kept) {
      case MasterGamesNotKept(:final sentence):
        return sentence;
      case MasterGamesKept(player: final next):
        if (analysis.player?.id == player.id) {
          unawaited(analysis.select(now() ?? next));
        }
        return null;
    }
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

  Future<void> linkStudy(Player player) async {
    final path = await env.viewerPicker.pickPgn(startIn: env.folders.studies);
    if (_disposed || path == null) return;
    await _owed(
      _link(
        player,
        path,
        (now, file) => now.studies.any((link) => link.path == file)
            ? null
            : now.withStudy(file),
      ),
    );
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

  /// The group's study, created once from its members' non-empty prep
  /// chapters and linked from the group, with the members whose prep study
  /// could not be read and was left out; null after saying why not.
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
        throw StateError(
          'A study with this name already exists. Rename the group or link its existing study.',
        );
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
    } on Object catch (e) {
      if (!_disposed) requests.status.say('$e');
      return null;
    }
  }

  /// Deletes [person]'s downloaded games and reports as [confirmed] said,
  /// then shows the rest of their games when they are the player being
  /// analysed. True when they were deleted.
  ///
  /// A download or an engine run on those games is finished or stopped
  /// first, and none starts until the delete is over: either would write
  /// into the folder being put away.
  Future<bool> deleteGames(Player person, GamesSummary confirmed) async {
    if (analysis.player?.id == person.id && (analysis.busy || hunt.running)) {
      requests.status.say(
        hunt.running
            ? 'Stop the engine run on ${person.name}’s games before '
                  'deleting them.'
            : 'Wait for ${person.name}’s games to finish loading before '
                  'deleting them.',
      );
      return false;
    }
    if (!analysis.deleting.add(person.id)) return false;
    analysis.changed();
    final GamesDiscard result;
    try {
      result = await saved.delete(person, confirmed: confirmed);
    } finally {
      analysis.deleting.remove(person.id);
      analysis.changed();
    }
    if (_disposed) return result is GamesDiscarded;
    switch (result) {
      case GamesDiscarded():
        requests.status.say(
          '${person.name}’s downloaded games are in the recovery folder.',
          problem: false,
        );
        final current = directory.players
            .where((p) => p.id == person.id)
            .firstOrNull;
        if (current != null && analysis.player?.id == person.id) {
          hunt.stop();
          await analysis.select(current);
        }
      case GamesNotDiscarded(:final detail):
        requests.status.say('Could not delete ${person.name}’s games: $detail');
    }
    return result is GamesDiscarded;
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
    } on Object catch (e) {
      if (!_disposed) {
        requests.status.say('Could not export the prep sheet: $e');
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

  void stop() {
    directory.stopLookup();
    analysis.cancel();
    hunt.stop();
  }

  void dispose() {
    _disposed = true;
    requests.removeListener(_followOpened);
    analysis.removeListener(_readNext);
    directory
      ..removeListener(_followDirectory)
      ..removeListener(_followOpened)
      ..removeListener(nameTabs);
    env.settings.removeListener(_followSettings);
    book.dispose();
    saved.dispose();
    hunt.dispose();
    analysis.dispose();
    directory.dispose();
  }
}
