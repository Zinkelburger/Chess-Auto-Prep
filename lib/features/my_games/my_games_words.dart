import '../../chess/tactics/game_ids.dart';
import '../../net/recent_games.dart';
import 'my_games.dart';

/// The review of the user's games in the words the My games column shows: one
/// line for where it stands.

String myGamesLine(MyGamesStatus status) => switch (status) {
  MyGamesIdle() => '',
  MyGamesDownloading(pausing: true) ||
  MyGamesReviewing(pausing: true) => 'Pausing…',
  MyGamesDownloading(progress: '') => 'Getting your games…',
  MyGamesDownloading(:final progress) => progress,
  MyGamesReviewing(:final done, :final total, :final missed) =>
    'Looking for your mistakes… ${done < total ? done + 1 : total} of $total'
        '${_missed(missed)}',
  MyGamesPaused(:final left, :final missed) =>
    'Paused — ${_count(left, 'game')} left${_missed(missed)}',
  MyGamesDone(reviewed: 0, added: 0, :final missed) =>
    'No new games${_missed(missed)}',
  final MyGamesDone done =>
    '${_count(done.reviewed, 'game')} reviewed · '
        '${_count(done.added, 'new puzzle')}'
        '${_hidden(done.hidden, done.added)}'
        '${done.older == 0 ? '' : ' · ${_count(done.older, 'older game')} left'}'
        '${_missed(done.missed)}',
  MyGamesNotDownloaded(:final problems) => [
    for (final MapEntry(key: site, value: failed) in problems.entries)
      _notFetched(site, failed),
  ].join(' '),
  MyGamesFailed(problem: MyGamesProblem.noAccounts) => 'Set a username first.',
  MyGamesFailed(problem: MyGamesProblem.setUnreadable) =>
    'Analysis failed: the puzzles could not be read.',
  MyGamesFailed(problem: MyGamesProblem.busy, :final detail) => detail,
  MyGamesFailed(:final detail) => 'Analysis failed: $detail.',
};

/// The review under way in fewer words, for a column too narrow for them all.
String? myGamesShortLine(MyGamesStatus status) => switch (status) {
  MyGamesReviewing(pausing: false, :final done, :final total) =>
    'Reviewing ${done < total ? done + 1 : total} of $total',
  _ => null,
};

String _count(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

String _hidden(int hidden, int added) => hidden == 0
    ? ''
    : hidden >= added
    ? ', hidden by your filters'
    : ', $hidden hidden by filters';

/// Names the sites whose saved games stood in for a download, and what of
/// the others could not be read.
String _missed(GamesMissed missed) => [
  if (missed.notReached.isNotEmpty)
    ' · ${missed.notReached.map((s) => s.label).join(' and ')} not reached, '
        'using saved games',
  for (final MapEntry(key: site, value: unread) in missed.unread.entries)
    ' · ${site.label}: could not read ${unread.join(', ')}',
].join();

String _notFetched(GameSite site, GamesNotFetched failed) =>
    switch (failed.problem) {
      GamesProblem.unreachable =>
        'Could not reach ${site.label}, and no games are saved.',
      GamesProblem.rateLimited =>
        '${site.label} is limiting requests; try again in a few minutes.',
      GamesProblem.noSuchPlayer =>
        '${site.label} has no player by that username.',
      GamesProblem.http =>
        '${site.label} could not answer (HTTP ${failed.status}).',
    };
