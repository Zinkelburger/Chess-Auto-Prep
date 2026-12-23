import '../features/tournaments/tournament_run.dart';
import '../workspace/analysis/engine_jobs.dart';
import '../workspace/workspace_tabs.dart';
import 'mode.dart';
import 'mode_view.dart';
import 'workspace_requests.dart';

/// The way back to the engine job the top bar names: the mode it was
/// started in, with the tab that shows it up, or the tournament that runs.
final class JobDoor {
  JobDoor({
    required this.jobs,
    required this.requests,
    required this.views,
    required this.checkedPlayer,
    this.tournaments,
  });

  final EngineJobs? jobs;
  final WorkspaceRequests requests;
  final Map<Mode, ModeView> views;
  final TournamentRun? tournaments;

  /// The id of the player whose games a player check runs over.
  final String? Function() checkedPlayer;

  Mode? _jobMode;

  /// What [_jobMode] had open from its page when the job started.
  String? _jobOpened;
  EngineJobKind? _jobKind;

  /// Notes the mode on screen when a job starts: the one to go back to.
  void changed() {
    final kind = jobs?.activeKind;
    if (kind != _jobKind) {
      _jobKind = kind;
      _jobMode = kind == null ? null : requests.mode;
      _jobOpened = requests.opened(requests.mode);
    }
  }

  void show() {
    final kind = jobs?.activeKind;
    if (kind == null) return;
    if (kind == EngineJobKind.tournament) {
      requests.switchTo(Mode.engineTournament);
      final run = tournaments;
      final active = run?.history
          .where((t) => t.id == run.activeId)
          .firstOrNull;
      if (active != null) run!.select(active);
      return;
    }
    if (kind == EngineJobKind.playerCheck) {
      return _go(Mode.players, checkedPlayer());
    }
    if (kind == EngineJobKind.gamesReview) {
      return requests.switchTo(
        _jobMode == Mode.myGames ? Mode.myGames : Mode.tactics,
      );
    }
    final tab = switch (kind) {
      EngineJobKind.search || EngineJobKind.makingLines => WorkspaceTab.search,
      EngineJobKind.audit => WorkspaceTab.audit,
      EngineJobKind.solitaire => WorkspaceTab.solitaire,
      _ => WorkspaceTab.review,
    };
    var mode = _jobMode ?? Mode.repertoires;
    if (!views[mode]!.layout.pane(0).tabs.any((t) => t.id == tab)) {
      mode = Mode.repertoires;
    }
    _go(mode, mode == _jobMode ? _jobOpened : null);
    // The tools that run jobs are on the card of Read and Edit.
    requests.train(false);
    views[mode]!.layout.reveal(tab);
  }

  /// [mode] with [id] open from its page, or as it was left without one.
  void _go(Mode mode, String? id) =>
      id == null ? requests.switchTo(mode) : requests.openFromPage(mode, id);
}
