import 'dart:async';

import 'package:path/path.dart' as p;

import '../chess/opponent_model.dart';
import '../chess/players/download_range.dart';
import '../chess/players/player.dart';
import '../diagnostics/log.dart';
import '../engines/move_policy.dart';
import '../features/players/master_player_games.dart';
import '../features/players/player_analysis.dart';
import '../features/players/player_book.dart';
import '../features/players/player_hunt.dart';
import '../features/players/players.dart';
import '../features/players/saved_games.dart';
import '../features/study/studies.dart';
import '../features/trainer/trainer.dart';
import '../storage/master_players.dart' show MasterPerson;
import '../storage/my_games_files.dart';
import '../storage/pgn_file_import.dart';
import '../workspace/workspace.dart';
import 'environment.dart';
import 'mode.dart';
import 'prep_studies.dart';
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

  /// The studies prepared against the people and groups.
  late final prep = PrepStudies(
    env: env,
    workspace: workspace,
    requests: requests,
    studies: studies,
    trainer: trainer,
    directory: directory,
    analysis: analysis,
  );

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

  void stop() {
    directory.stopLookup();
    analysis.cancel();
    hunt.stop();
  }

  void dispose() {
    _disposed = true;
    prep.dispose();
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
