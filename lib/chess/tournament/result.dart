import 'config.dart';
import 'standings.dart';

/// Names and keys are the existing tournament.json protocol. PGNs remain
/// separate ordinary documents; records address them by schedule order.
final class TournamentGame {
  TournamentGame(Map<String, Object?> data) : json = tournamentSnapshot(data);
  final Map<String, Object?> json;
  int get index => tournamentInt(json, 'gameIndex', 0);
  int get white => tournamentInt(json, 'whiteIndex', 0);
  int get black => tournamentInt(json, 'blackIndex', 1);
  String get whiteName => tournamentText(json, 'whiteName') ?? 'White';
  String get blackName => tournamentText(json, 'blackName') ?? 'Black';
  String get termination => tournamentText(json, 'termination') ?? 'aborted';
  String get detail => tournamentText(json, 'detail') ?? '';
  String get result => switch (json['result']) {
    'whiteWins' => '1-0',
    'blackWins' => '0-1',
    'draw' => '1/2-1/2',
    _ => '*',
  };
}

final class Tournament {
  Tournament(Map<String, Object?> data, {this.live = false})
    : json = tournamentSnapshot(data),
      config = TournamentConfig(tournamentObject(data['config'])),
      games = List.unmodifiable([
        for (final game in data['games'] as List? ?? const [])
          TournamentGame(tournamentObject(game)),
      ]);
  final Map<String, Object?> json;

  /// Whether some process was playing it when it was read. The stored
  /// status cannot say: a run whose app was killed keeps `running` for good.
  final bool live;

  /// Whether the record says how it ended.
  bool get isOver => status != 'pending' && status != 'running';
  final TournamentConfig config;
  final List<TournamentGame> games;
  String get id => tournamentText(json, 'id') ?? '';
  String get status => tournamentText(json, 'status') ?? 'pending';
  String? get error => tournamentText(json, 'error');
  Tournament changed(Map<String, Object?> values) =>
      Tournament({...json, ...values}, live: live);

  late final List<TournamentStanding> standings = tournamentStandings(this);
}
