import 'dart:convert';
import 'dart:math' show max, min;

import 'package:flutter/foundation.dart' show listEquals, mapEquals, setEquals;

import '../chess/bughouse/hivemind_options.dart';
import '../chess/explorer_choice.dart';
import '../chess/generation/expectimax_options.dart';
import '../chess/opponent_model.dart';
import '../chess/tactics/game_ids.dart' show GameSpeed;
import '../chess/tactics/puzzle_queue.dart';
import '../chess/training/training_options.dart';
import 'saved_place.dart';
import 'update_choices.dart';

/// What the user has chosen about the app as a whole: the few things two
/// reasonable people want different values for and the app cannot tell.
///
/// Everything else is a decision made in code, a thing a mode remembers
/// for itself, or configuration that travels with a job. A row is added
/// here only when something reads it.
final class Settings {
  const Settings({
    this.boardCoordinates = true,
    this.figurines = false,
    this.tournamentFinalPositions = true,
    this.engineCores = autoCores,
    this.engineMemoryMb = defaultMemoryMb,
    this.analysisEngine = builtInEngine,
    this.engineLines = 3,
    this.engineThreat = false,
    this.copyFilesIntoDocuments = true,
    this.opponentModel = OpponentModel.maia,
    this.opponentElo = 2200,
    this.coverOnceIn = 50,
    this.expectimax = ExpectimaxOptions.defaults,
    this.explorer = ExplorerChoice.defaults,
    this.puzzles = PuzzleFilter.defaults,
    this.autoAdvance = true,
    this.acceptAlternativeAnswers = false,
    this.training = TrainingOptions.defaults,
    this.myGameSpeeds = allSpeeds,
    this.updates = UpdateChoices.defaults,
    this.workspaceLayouts = const {},
    this.lastPlace,
    this.openTabs = const [],
    this.engineOn = false,
    this.hivemind = HivemindOptions.defaults,
    this._extra = const {},
  });

  /// Rank and file letters on the board.
  final bool boardCoordinates;

  /// Moves written with piece figurines (`♘f3`) instead of letters
  /// (`Nf3`) wherever the app shows them. Files keep the letters.
  final bool figurines;
  final bool tournamentFinalPositions;

  /// Threads the workspace engine may use; [autoCores] until the user picks
  /// a number, which [coresOn] turns into half of the machine.
  final int engineCores;

  /// The engine's hash table, in megabytes.
  final int engineMemoryMb;

  /// The registered engine the analysis runs, by its Engine tournament id;
  /// [builtInEngine] for the bundled Stockfish.
  final String analysisEngine;

  /// How many lines the engine pane shows.
  final int engineLines;

  /// Whether the engine also shows what the side not to move threatens, as
  /// a red arrow on the board. Turned on and off in the engine pane.
  final bool engineThreat;

  /// Whether a file opened from outside Documents is copied into
  /// `pgn_collections` first, so it can be edited and kept.
  final bool copyFilesIntoDocuments;

  /// The network that predicts the opponent's replies, everywhere one is
  /// asked: the Replies table, the gaps, the search and Players.
  final OpponentModel opponentModel;

  /// The rating the opponent's replies are predicted for, everywhere a
  /// repertoire is measured: the Replies table, the gaps, the coverage.
  final int opponentElo;

  /// A reply counts as one to prepare for when the opponent plays it at
  /// least once in this many games at [opponentElo]. Fifty is Chessbook's
  /// default and about four opponent moves deep in a main line.
  final int coverOnceIn;

  /// How the next search from the board is set. The Expectimax tab and
  /// Settings both change it here.
  final ExpectimaxOptions expectimax;

  /// Which database the Explorer tab asks and how it is narrowed. Not a
  /// row of the settings page: the tab's own gear is where it is chosen,
  /// and this is only where the choice is kept between launches.
  final ExplorerChoice explorer;

  /// Which puzzles My games plays and in what order. Chosen on its
  /// Puzzles list, beside the count it changes; kept here between launches.
  final PuzzleFilter puzzles;

  /// Whether a solved puzzle gives way to the next one by itself.
  final bool autoAdvance;

  /// Ask Stockfish before rejecting a legal, non-stored puzzle move.
  final bool acceptAlternativeAnswers;

  final TrainingOptions training;

  /// The time controls of the user's games that My games mines
  /// for puzzles and checks against the book. Never empty.
  final Set<GameSpeed> myGameSpeeds;

  static const allSpeeds = {
    GameSpeed.bullet,
    GameSpeed.blitz,
    GameSpeed.rapid,
    GameSpeed.classical,
  };

  /// The update switches, the last check and the skipped version.
  final UpdateChoices updates;

  /// Saved reading-tool arrangements, keyed by mode and document path.
  final Map<String, String> workspaceLayouts;

  /// Where the window was last, which the next launch opens on; null
  /// before the first.
  final SavedPlace? lastPlace;

  /// The files open in tabs, left to right, for the next launch.
  final List<SavedPlace> openTabs;

  /// Whether the engine switch under the board was left on.
  final bool engineOn;

  /// How the Bughouse mode runs Hivemind: Settings ▸ Bughouse.
  final HivemindOptions hivemind;

  /// The file's keys this build does not read, written back as they were
  /// so a newer build's choices survive an older build saving. Not part of
  /// equality: nothing on screen can change them.
  final Map<String, Object?> _extra;

  static const defaults = Settings();

  /// [engineCores] while the user has not chosen: half of the machine.
  static const autoCores = 0;

  /// A table that suits a desktop with several engines open at once.
  static const defaultMemoryMb = 256;

  /// [analysisEngine] for the bundled Stockfish.
  static const builtInEngine = '';

  /// The threads [engineCores] means on a machine with [available] cores:
  /// half of them while it is [autoCores], else the choice, kept inside the
  /// machine.
  int coresOn(int available) {
    final most = max(1, available);
    return engineCores == autoCores
        ? max(1, most ~/ 2)
        : engineCores.clamp(1, most);
  }

  /// The threads the board's engine keeps while a long job has an engine of
  /// its own on a machine with [available] cores: an eighth of them, at
  /// least one and never more than [coresOn]. None on a single core, which
  /// the job needs.
  int boardCoresBesideJob(int available) =>
      available < 2 ? 0 : min(coresOn(available), max(1, available ~/ 8));

  /// The threads such a job gets: [coresOn], less what would leave the board
  /// none. The same with the board's engine off, so a job never finds
  /// something else because it was on.
  int jobCoresOn(int available) => min(
    coresOn(available),
    max(1, available - boardCoresBesideJob(available)),
  );

  /// The most the engine rows accept: a table bigger than this or more
  /// lines than this is a tuning job, not a setting.
  static const maxMemoryMb = 4096;
  static const maxLines = 8;

  /// The ratings Maia was trained on. DSC takes the same range, though it
  /// was trained on masters' games and measured at 2400 and above.
  static const minElo = 1100;
  static const maxElo = 2900;

  /// Fewer games than this and everything is a gap; more and nothing is.
  static const minCoverOnceIn = 5;
  static const maxCoverOnceIn = 1000;

  Settings copyWith({
    bool? boardCoordinates,
    bool? figurines,
    bool? tournamentFinalPositions,
    int? engineCores,
    int? engineMemoryMb,
    String? analysisEngine,
    int? engineLines,
    bool? engineThreat,
    bool? copyFilesIntoDocuments,
    OpponentModel? opponentModel,
    int? opponentElo,
    int? coverOnceIn,
    ExpectimaxOptions? expectimax,
    ExplorerChoice? explorer,
    PuzzleFilter? puzzles,
    bool? autoAdvance,
    bool? acceptAlternativeAnswers,
    TrainingOptions? training,
    Set<GameSpeed>? myGameSpeeds,
    UpdateChoices? updates,
    Map<String, String>? workspaceLayouts,
    SavedPlace? lastPlace,
    List<SavedPlace>? openTabs,
    bool? engineOn,
    HivemindOptions? hivemind,
  }) => Settings(
    boardCoordinates: boardCoordinates ?? this.boardCoordinates,
    figurines: figurines ?? this.figurines,
    tournamentFinalPositions:
        tournamentFinalPositions ?? this.tournamentFinalPositions,
    engineCores: engineCores ?? this.engineCores,
    engineMemoryMb: engineMemoryMb ?? this.engineMemoryMb,
    analysisEngine: analysisEngine ?? this.analysisEngine,
    engineLines: engineLines ?? this.engineLines,
    engineThreat: engineThreat ?? this.engineThreat,
    copyFilesIntoDocuments:
        copyFilesIntoDocuments ?? this.copyFilesIntoDocuments,
    opponentModel: opponentModel ?? this.opponentModel,
    opponentElo: opponentElo ?? this.opponentElo,
    coverOnceIn: coverOnceIn ?? this.coverOnceIn,
    expectimax: expectimax ?? this.expectimax,
    explorer: explorer ?? this.explorer,
    puzzles: puzzles ?? this.puzzles,
    autoAdvance: autoAdvance ?? this.autoAdvance,
    acceptAlternativeAnswers:
        acceptAlternativeAnswers ?? this.acceptAlternativeAnswers,
    training: training ?? this.training,
    myGameSpeeds: myGameSpeeds ?? this.myGameSpeeds,
    updates: updates ?? this.updates,
    workspaceLayouts: workspaceLayouts ?? this.workspaceLayouts,
    lastPlace: lastPlace ?? this.lastPlace,
    openTabs: openTabs ?? this.openTabs,
    engineOn: engineOn ?? this.engineOn,
    hivemind: hivemind ?? this.hivemind,
    extra: _extra,
  );

  /// The file's text. One flat object with plain names, so a person can
  /// read it.
  String toJson() => const JsonEncoder.withIndent('  ').convert({
    ..._extra,
    'boardCoordinates': boardCoordinates,
    'figurines': figurines,
    'tournamentFinalPositions': tournamentFinalPositions,
    'engineCores': engineCores,
    'engineMemoryMb': engineMemoryMb,
    'analysisEngine': analysisEngine,
    'engineLines': engineLines,
    'engineThreat': engineThreat,
    'copyFilesIntoDocuments': copyFilesIntoDocuments,
    'opponentModel': opponentModel.name,
    'opponentElo': opponentElo,
    'coverOnceIn': coverOnceIn,
    'expectimax': expectimax.toJson(),
    'explorer': explorer.toJson(),
    'puzzles': puzzles.toJson(),
    'autoAdvance': autoAdvance,
    'acceptAlternativeAnswers': acceptAlternativeAnswers,
    'training': training.toJson(),
    'myGameSpeeds': [
      for (final speed in GameSpeed.values)
        if (myGameSpeeds.contains(speed)) speed.name,
    ],
    'updates': updates.toJson(),
    'workspaceLayouts': workspaceLayouts,
    'lastPlace': ?lastPlace?.toJson(),
    'openTabs': [for (final tab in openTabs) tab.toJson()],
    'engineOn': engineOn,
    'hivemind': hivemind.toJson(),
  });

  /// Reads [text]; a field that is missing, of the wrong type or too small
  /// keeps its default, and one too big is the most there is. Throws
  /// [FormatException] when the text is not a JSON object at all.
  factory Settings.fromJson(String text) {
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('settings are not a JSON object');
    }
    T pick<T>(String key, T fallback) {
      final value = decoded[key];
      return value is T ? value : fallback;
    }

    int number(String key, int fallback, int least, int most) {
      final value = pick<int?>(key, null);
      return value == null || value < least ? fallback : min(value, most);
    }

    return Settings(
      boardCoordinates: pick('boardCoordinates', defaults.boardCoordinates),
      figurines: pick('figurines', defaults.figurines),
      tournamentFinalPositions: pick(
        'tournamentFinalPositions',
        defaults.tournamentFinalPositions,
      ),
      engineCores: number('engineCores', defaults.engineCores, 1, _mostCores),
      engineMemoryMb: number(
        'engineMemoryMb',
        defaults.engineMemoryMb,
        1,
        _mostMemoryMb,
      ),
      analysisEngine: pick('analysisEngine', defaults.analysisEngine),
      engineLines: number('engineLines', defaults.engineLines, 1, maxLines),
      engineThreat: pick('engineThreat', defaults.engineThreat),
      copyFilesIntoDocuments: pick(
        'copyFilesIntoDocuments',
        defaults.copyFilesIntoDocuments,
      ),
      opponentModel:
          OpponentModel.values.asNameMap()[decoded['opponentModel']] ??
          defaults.opponentModel,
      opponentElo: number('opponentElo', defaults.opponentElo, minElo, maxElo),
      coverOnceIn: number(
        'coverOnceIn',
        defaults.coverOnceIn,
        minCoverOnceIn,
        maxCoverOnceIn,
      ),
      expectimax: ExpectimaxOptions.fromJson(decoded['expectimax']),
      explorer: ExplorerChoice.fromJson(decoded['explorer']),
      puzzles: PuzzleFilter.fromJson(decoded['puzzles']),
      autoAdvance: pick('autoAdvance', defaults.autoAdvance),
      acceptAlternativeAnswers: pick(
        'acceptAlternativeAnswers',
        defaults.acceptAlternativeAnswers,
      ),
      training: TrainingOptions.fromJson(decoded['training']),
      myGameSpeeds: _speeds(decoded['myGameSpeeds']),
      updates: UpdateChoices.fromJson(decoded['updates']),
      workspaceLayouts: {
        if (decoded['workspaceLayouts'] case final Map entries)
          for (final entry in entries.entries)
            if (entry.key is String && entry.value is String)
              entry.key as String: entry.value as String,
      },
      lastPlace: SavedPlace.fromJson(decoded['lastPlace']),
      openTabs: [
        if (decoded['openTabs'] case final List<Object?> tabs)
          for (final tab in tabs) ?SavedPlace.fromJson(tab),
      ],
      engineOn: pick('engineOn', defaults.engineOn),
      hivemind: HivemindOptions.fromJson(decoded['hivemind']),
      extra: {
        for (final MapEntry(:key, :value) in decoded.entries)
          if (!_keys.contains(key)) key: value,
      },
    );
  }

  /// A hand edit may ask for more memory than the rows offer, as far as
  /// Stockfish takes a number.
  static const _mostMemoryMb = 33554432;
  static const _mostCores = 1024;

  /// Every top-level key [toJson] writes.
  static const _keys = {
    'boardCoordinates',
    'figurines',
    'tournamentFinalPositions',
    'engineCores',
    'engineMemoryMb',
    'analysisEngine',
    'engineLines',
    'engineThreat',
    'copyFilesIntoDocuments',
    'opponentModel',
    'opponentElo',
    'coverOnceIn',
    'expectimax',
    'explorer',
    'puzzles',
    'autoAdvance',
    'acceptAlternativeAnswers',
    'training',
    'myGameSpeeds',
    'updates',
    'workspaceLayouts',
    'lastPlace',
    'openTabs',
    'engineOn',
    'hivemind',
  };

  /// The speeds [value] names; every speed when it names none, since no
  /// games at all is not a choice anyone makes.
  static Set<GameSpeed> _speeds(Object? value) {
    final names = value is List
        ? value.whereType<String>().toSet()
        : <String>{};
    final speeds = {
      for (final speed in GameSpeed.values)
        if (names.contains(speed.name)) speed,
    };
    return speeds.isEmpty ? allSpeeds : speeds;
  }

  @override
  bool operator ==(Object other) =>
      other is Settings &&
      other.boardCoordinates == boardCoordinates &&
      other.figurines == figurines &&
      other.tournamentFinalPositions == tournamentFinalPositions &&
      other.engineCores == engineCores &&
      other.engineMemoryMb == engineMemoryMb &&
      other.analysisEngine == analysisEngine &&
      other.engineLines == engineLines &&
      other.engineThreat == engineThreat &&
      other.copyFilesIntoDocuments == copyFilesIntoDocuments &&
      other.opponentModel == opponentModel &&
      other.opponentElo == opponentElo &&
      other.coverOnceIn == coverOnceIn &&
      other.expectimax == expectimax &&
      other.explorer == explorer &&
      other.puzzles == puzzles &&
      other.autoAdvance == autoAdvance &&
      other.acceptAlternativeAnswers == acceptAlternativeAnswers &&
      other.training == training &&
      setEquals(other.myGameSpeeds, myGameSpeeds) &&
      other.updates == updates &&
      mapEquals(other.workspaceLayouts, workspaceLayouts) &&
      other.lastPlace == lastPlace &&
      listEquals(other.openTabs, openTabs) &&
      other.engineOn == engineOn &&
      other.hivemind == hivemind;

  @override
  int get hashCode => Object.hash(
    boardCoordinates,
    figurines,
    tournamentFinalPositions,
    engineCores,
    engineMemoryMb,
    analysisEngine,
    engineLines,
    engineThreat,
    copyFilesIntoDocuments,
    opponentElo,
    coverOnceIn,
    expectimax,
    explorer,
    puzzles,
    autoAdvance,
    acceptAlternativeAnswers,
    training,
    Object.hashAllUnordered(myGameSpeeds),
    updates,
    Object.hash(
      Object.hashAllUnordered(
        workspaceLayouts.entries.map((e) => Object.hash(e.key, e.value)),
      ),
      lastPlace,
      Object.hashAll(openTabs),
      engineOn,
      hivemind,
      opponentModel,
    ),
  );
}
