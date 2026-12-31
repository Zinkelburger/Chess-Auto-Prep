/// Where the window was when the app was last used: the mode by its name,
/// the file or analysis board up, if one was, and the person open in Players. Kept in
/// the settings so the next launch opens there rather than on an empty board.
final class SavedPlace {
  const SavedPlace({
    required this.mode,
    this.path,
    this.board,
    this.section,
    this.game,
    this.player,
    this.passing = false,
  });

  /// The mode by its name, or by its board's where it has a page too.
  final String mode;

  /// The file on the board, absolute; null for a mode with no board, and for
  /// an analysis board unless it was put up to look at a line for that file.
  final String? path;

  /// The analysis board that was up, as `AnalysisBoards` keeps it; null for
  /// an empty one.
  final String? board;

  /// The `[ChapterName]` of a course file's chapter.
  final String? section;

  /// The game of a file read game by game.
  final int? game;

  /// The id of the person open in Players, whatever the mode, so that mode
  /// opens on them again; null when it was left on its page.
  final String? player;

  /// Whether the analysis board was only looked at, so that the next one
  /// looked at may take its place.
  final bool passing;

  /// The same place in a file now at [path].
  SavedPlace at(String path) => SavedPlace(
    mode: mode,
    path: path,
    board: board,
    section: section,
    game: game,
    player: player,
    passing: passing,
  );

  Map<String, Object?> toJson() => {
    'mode': mode,
    'path': ?path,
    'board': ?board,
    'section': ?section,
    'game': ?game,
    'player': ?player,
    if (passing) 'passing': true,
  };

  /// A place read back, or null when [json] is not one.
  static SavedPlace? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final mode = json['mode'];
    final path = json['path'];
    final board = json['board'];
    final section = json['section'];
    final game = json['game'];
    final player = json['player'];
    if (mode is! String) return null;
    return SavedPlace(
      mode: mode,
      path: path is String ? path : null,
      board: board is String ? board : null,
      section: section is String ? section : null,
      game: game is int && game >= 0 ? game : null,
      player: player is String && player.isNotEmpty ? player : null,
      passing: json['passing'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SavedPlace &&
      other.mode == mode &&
      other.path == path &&
      other.board == board &&
      other.section == section &&
      other.game == game &&
      other.player == player &&
      other.passing == passing;

  @override
  int get hashCode =>
      Object.hash(mode, path, board, section, game, player, passing);
}
