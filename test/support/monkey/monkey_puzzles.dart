import 'package:chess_auto_prep/app/app_parts.dart';
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle_run.dart';
import 'package:chess_auto_prep/features/my_games/my_games_part.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' show Opened;
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the monkey does to the puzzles of My games besides clicking.
enum SitAct {
  play,
  right,
  wrong,
  solution,
  next,
  previous,
  rate,
  ofGame,
  source,
  back,
  end,
}

/// What it does to the games they come from, a sitting under way or not.
enum GamesAct { get, pause, otherAccount, noAccount, account, speeds, review }

/// Puzzles whose answer no other text of the app could name by accident, by
/// their position: what must not be read anywhere before it is found.
const tellingAnswers = {
  'rnbqkbnr/pppp1ppp/8/4p2Q/4P3/8/PPPP1PPP/RNB1KBNR b KQkq -': 'Nc6',
  'rnbqkb1r/ppppnp1p/6p1/4Q3/2B1P3/8/PPPP1PPP/RNB1K1NR b KQkq -': 'Rg8',
};

/// Does [act] as the buttons do it, where they are there to be pressed.
Future<void> sit(AppParts parts, SitAct act, int n) async {
  final requests = parts.requests;
  final puzzles = parts.training.puzzles;
  final set = parts.training.tactics;
  final up = puzzles.up;
  switch (act) {
    case SitAct.play when set.puzzles.isNotEmpty:
      requests
        ..switchTo(Mode.myGames)
        ..myGames.turnTo(MyGamesPart.puzzles);
      if (puzzles.run == null) await puzzles.start();
    case SitAct.right when up != null && !up.finished:
      final next = parts.session.tree?.nodeAt(up.frontier.mainChild)?.uci;
      if (next != null) puzzles.play(next);
    case SitAct.wrong when up != null && !up.finished:
      puzzles.play(const ['a7a6', 'h7h6', 'a2a3'][n % 3]);
    case SitAct.solution:
      puzzles.showSolution();
    case SitAct.next when up != null:
      await puzzles.next();
    case SitAct.previous when up != null:
      await puzzles.previous();
    case SitAct.rate when up != null && up.finished:
      puzzles.rate(n % 6);
    case SitAct.ofGame when requests.mode == Mode.myGames:
      await _tap(RegExp(r'^\d+\?'), n);
    case SitAct.source:
      await _tap(RegExp(r'^Open the game$'), n);
    case SitAct.back:
      await (n.isEven ? requests.back() : requests.forward());
    case SitAct.end:
      puzzles.end();
    case _:
  }
}

/// Presses the [n]th thing on screen that says [words].
Future<void> _tap(RegExp words, int n) async {
  final found = find.textContaining(words).hitTestable().evaluate().toList();
  if (found.isEmpty) return;
  final at = found[n % found.length];
  final ink = at.findAncestorWidgetOfExactType<InkWell>();
  final button = at.findAncestorWidgetOfExactType<OutlinedButton>();
  (button?.onPressed ?? ink?.onTap)?.call();
}

/// Does [act] to the user's games, as the accounts block and Settings do.
Future<void> withGames(AppParts parts, GamesAct act) async {
  final games = parts.training.myGames;
  final settings = parts.settings;
  switch (act) {
    case GamesAct.get when !games.running:
      await games.start();
    case GamesAct.pause:
      games.pause();
    case GamesAct.otherAccount when !games.running:
      await games.saveUsernames(lichess: 'Somebody', chesscom: '');
    case GamesAct.noAccount when !games.running:
      await games.saveUsernames(lichess: '', chesscom: '');
    case GamesAct.account when !games.running:
      await games.saveUsernames(lichess: 'Me', chesscom: '');
    case GamesAct.speeds:
      final chosen = settings.value.myGameSpeeds;
      await settings.update(
        settings.value.copyWith(
          myGameSpeeds: chosen.length > 1 ? {chosen.first} : Settings.allSpeeds,
        ),
      );
    case GamesAct.review:
      await parts.workspace.review?.start();
    case _:
  }
}

/// The laws of the puzzles, checked after everything done to the window:
///
/// - a puzzle is up only on the puzzles of My games, and its answer shows no
///   further than it was found; with none up the set shows none of it;
/// - nothing on screen names the next move of an answer still to be found;
/// - what came of a puzzle in a sitting stays, and counts once: its game in
///   the file has one more review for each sitting that decided it;
/// - nothing else of the file changes.
final class PuzzleLaws {
  PuzzleLaws(this._read, {required String? text})
    : _games = text == null ? null : _gamesOf(text),
      _reviews = text == null ? const {} : _reviewsIn(text);

  /// The set's text on the disk now, or null when it cannot be read.
  final String? Function() _read;

  /// The set's games as they were, without what a review writes in them.
  final Set<String>? _games;

  /// How often each puzzle had been tried.
  final Map<Fen, int> _reviews;

  /// What each sitting seen came to, by its own queue.
  final _outcomes = Map<List<Fen>, Map<Fen, Outcome>>.identity();

  /// What is wrong now, or null. [mayDelete] once something said it would;
  /// [mayLose] once a write was refused or the file changed outside.
  String? problem(
    AppParts parts, {
    bool mayDelete = false,
    bool mayLose = false,
  }) =>
      _hidden(parts) ??
      _named(parts) ??
      _results(parts) ??
      _file(mayDelete: mayDelete, edited: mayLose) ??
      (mayLose ? null : _counted(parts));

  static String? _hidden(AppParts parts) {
    final requests = parts.requests;
    final session = parts.session;
    final up = parts.training.puzzles.up;
    final setUp = requests.myGames.isSet(session.source);
    if (up != null) {
      if (!requests.myGames.puzzling) {
        return 'a puzzle is up in ${requests.mode}, on ${requests.myGames.part}';
      }
      if (!setUp) return 'a puzzle is up over ${session.source}';
      if (!up.finished && session.shownTo != up.frontier) {
        return 'the answer shows to ${session.shownTo}, found to '
            '${up.frontier}';
      }
      return null;
    }
    if (setUp &&
        requests.documents.modeOnBoard == Mode.myGames &&
        session.shownTo == null) {
      return 'the set is on the board with its answers on view';
    }
    return null;
  }

  static String? _named(AppParts parts) {
    final up = parts.training.puzzles.up;
    if (up == null || up.finished) return null;
    final fen = up.puzzle.fen.value.split(' ').take(4).join(' ');
    final answer = tellingAnswers[fen];
    if (answer == null) return null;
    final names = RegExp('(^|[^A-Za-z])$answer(?![a-z0-9])');
    for (final element in find.byType(RichText).hitTestable().evaluate()) {
      final said = (element.widget as RichText).text.toPlainText();
      // The sample moves beside a setting are no puzzle's.
      if (said.endsWith('files keep the letters')) continue;
      if (names.hasMatch(said)) return 'the answer $answer is read in “$said”';
    }
    for (final element in find.byType(Tooltip).hitTestable().evaluate()) {
      final said = (element.widget as Tooltip).message ?? '';
      if (names.hasMatch(said)) return 'the answer $answer is told by “$said”';
    }
    return null;
  }

  String? _results(AppParts parts) {
    final run = parts.training.puzzles.run;
    if (run == null) return null;
    final before = _outcomes[run.queue] ?? const {};
    for (final MapEntry(key: fen, value: outcome) in before.entries) {
      if (run.outcomes[fen] != outcome) {
        return 'the sitting had $fen $outcome and now has ${run.outcomes[fen]}';
      }
    }
    _outcomes[run.queue] = run.outcomes;
    return null;
  }

  String? _file({required bool mayDelete, required bool edited}) {
    final games = _games;
    final text = _read();
    if (games == null || text == null) return null;
    final now = _gamesOf(text);
    for (final game in now.difference(games)) {
      if (edited && game.startsWith('[Event "Added outside"]')) continue;
      if (!game.contains('[GameId "') || !game.contains('[UserMove "')) {
        return 'the set has a game nobody mined:\n$game';
      }
    }
    final gone = games.difference(now);
    if (gone.isEmpty || mayDelete) return null;
    return 'the set lost or changed:\n${gone.first}';
  }

  String? _counted(AppParts parts) {
    final decided = <Fen, int>{};
    for (final outcomes in _outcomes.values) {
      for (final fen in outcomes.keys) {
        decided[fen] = (decided[fen] ?? 0) + 1;
      }
    }
    for (final puzzle in parts.training.tactics.puzzles) {
      final wanted = (_reviews[puzzle.fen] ?? 0) + (decided[puzzle.fen] ?? 0);
      if (puzzle.stats.reviews == wanted) continue;
      return '${puzzle.label} was decided ${decided[puzzle.fen] ?? 0} times '
          'and has ${puzzle.stats.reviews} reviews, $wanted wanted';
    }
    return null;
  }

  static final _reviewed = RegExp(
    r'^\[(ReviewCount|SuccessCount|LastReviewed|TimeToSolve|HintsUsed|'
    r'StarRating|LastResult|Answers) .*\n',
    multiLine: true,
  );
  static final _comment = RegExp(r'^;.*\n', multiLine: true);

  static Set<String> _gamesOf(String text) => {
    for (final game
        in text
            .replaceAll(_comment, '')
            .replaceAll(_reviewed, '')
            .split(RegExp(r'\n(?=\[Event )')))
      if (game.trim().isNotEmpty) game.trim(),
  };

  static Map<Fen, int> _reviewsIn(String text) => {
    for (final game in text.split(RegExp(r'\n(?=\[Event )')))
      if (RegExp(r'\[FEN "(.*)"\]').firstMatch(game)?[1] case final fen?)
        Fen(fen): int.parse(
          RegExp(r'\[ReviewCount "(\d+)"\]').firstMatch(game)?[1] ?? '0',
        ),
  };
}

/// The text of a file read from a scripted disk, when it is there.
String? openedText(Object? answer) => switch (answer) {
  Opened(:final text) => text,
  _ => null,
};
