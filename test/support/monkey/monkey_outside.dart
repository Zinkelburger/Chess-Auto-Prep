import 'dart:async';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/legal_moves.dart';
import 'package:chess_auto_prep/chess/pgn/reading_place.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show positionOf;
import 'package:chess_auto_prep/chess/repetition.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/chess/tactics/time_class.dart';
import 'package:chess_auto_prep/engines/engine.dart';
import 'package:chess_auto_prep/engines/engine_line.dart';
import 'package:chess_auto_prep/engines/move_policy.dart';
import 'package:chess_auto_prep/net/lichess_explorer.dart';
import 'package:chess_auto_prep/net/lichess_login.dart';
import 'package:chess_auto_prep/net/lichess_studies.dart';
import 'package:chess_auto_prep/net/recent_games.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';
import 'package:chess_auto_prep/storage/pgn_file_picker.dart';
import 'package:chess_auto_prep/storage/viewer_drafts.dart';
import 'package:chess_auto_prep/storage/viewer_places.dart';

import '../my_games_fixture.dart' show scholarsMate;
import '../scripted_corpus.dart';
import '../scripted_explorer.dart';
import '../study_fixture.dart' show twoChapterStudy;

// What the monkey's window meets outside the app: every engine, site and
// dialog answers by itself after a moment, always the same way.

/// Waits a moment on the test's clock without the wait counting as the
/// app's own timer.
typedef Later = Future<void> Function(int milliseconds);

/// An engine that goes deeper by itself: legal lines, two depths a second,
/// until [_deepest], the depth asked for or a stop.
final class MonkeyEngine implements Engine {
  MonkeyEngine(this._later);

  static const _deepest = 12;
  final Later _later;
  final _exited = Completer<EngineExit>();
  Completer<void>? _searching;

  @override
  String get name => 'Monkey 1';

  @override
  Search analyse(
    Fen fen, {
    required int multiPv,
    int? depth,
    PlayedFrom? played,
    int? threads,
  }) {
    final before = _searching;
    if (before != null && !before.isCompleted) before.complete();
    final stopped = _searching = Completer<void>();
    final lines = StreamController<EngineLine>();
    unawaited(_search(fen, multiPv, depth, stopped, lines));
    return Search(
      lines: lines.stream,
      stop: () async {
        if (!stopped.isCompleted) stopped.complete();
        await _later(3);
      },
    );
  }

  Future<void> _search(
    Fen fen,
    int multiPv,
    int? depth,
    Completer<void> stopped,
    StreamController<EngineLine> lines,
  ) async {
    final position = positionOf(fen);
    final moves = position == null
        ? const <NamedMove>[]
        : legalMovesOf(position);
    for (var at = 1; at <= (depth ?? _deepest); at++) {
      // A finished search is quick; an open one takes its time.
      await _later(depth == null ? 300 : 1);
      if (stopped.isCompleted) break;
      for (var i = 0; i < multiPv && i < moves.length; i++) {
        lines.add(
          EngineLine(
            multiPv: i + 1,
            depth: at,
            score: Centipawns(40 - 25 * i),
            pv: [moves[i].uci],
            nodes: at * 1000,
            nps: 2000,
          ),
        );
      }
    }
    // An open search says nothing more until it is stopped.
    if (depth == null) await stopped.future;
    await lines.close();
  }

  @override
  Future<EngineExit> get exited => _exited.future;

  @override
  Future<void> quit() => die();

  /// The process goes, asked to or not.
  Future<void> die() async {
    final searching = _searching;
    if (searching != null && !searching.isCompleted) searching.complete();
    if (!_exited.isCompleted) _exited.complete(EngineExit.ended);
  }
}

/// An opponent who plays every legal move, the first by name most often.
final class MonkeyPolicy implements MovePolicy {
  const MonkeyPolicy(this._later);

  final Later _later;

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) async {
    await _later(20);
    final position = positionOf(fen);
    if (position == null) return const ModelFailed('not a position');
    final moves = legalMovesOf(position);
    return ModelShares(
      sharesOfScores(
        [for (final move in moves) move.uci],
        [for (var i = 0; i < moves.length; i++) -0.3 * i],
      ),
    );
  }
}

/// Lichess's explorer, slow, and gone while [down].
final class MonkeyExplorer implements LichessExplorer {
  MonkeyExplorer(this._later);

  final Later _later;
  final _api = ScriptedExplorerApi();
  bool down = false;

  @override
  Future<ExplorerFetch> fetch(ExplorerQuery query) async {
    await _later(180);
    if (down) return const ExplorerNotFetched(ExplorerProblem.unreachable);
    return _api.fetch(query);
  }

  @override
  Future<String?> gamePgn(String id, {required bool masters}) async {
    await _later(180);
    return down ? null : _api.gamePgn(id, masters: masters);
  }
}

/// The user's games: one Lichess game, whoever asks.
final class MonkeySite implements RecentGames {
  const MonkeySite(this.site, this._later);

  final Later _later;

  @override
  final GameSite site;

  @override
  Future<GamesFetch> recent(
    String username, {
    int? max,
    DateTime? since,
    Set<GameSpeed>? speeds,
    void Function(String)? progress,
  }) async {
    await _later(400);
    return site == GameSite.lichess
        ? const GamesFetched([scholarsMate])
        : const GamesNotFetched(GamesProblem.noSuchPlayer);
  }
}

/// Every Lichess study is the same two chapters.
final class MonkeyStudies implements LichessStudies {
  const MonkeyStudies(this._later);

  final Later _later;

  @override
  Future<StudyFetch> fetch(LichessStudyLink link) async {
    await _later(300);
    return const StudyFetched(twoChapterStudy);
  }
}

/// Whoever starts a login gives up on it in the browser two seconds later.
final class MonkeyLogin implements LichessLogin {
  MonkeyLogin(this._later);

  final Later _later;
  Completer<LoginOutcome>? _waiting;

  @override
  Future<LoginOutcome> logIn({
    required void Function(Uri page, {required bool opened}) waiting,
  }) {
    final answer = _waiting = Completer<LoginOutcome>();
    waiting(Uri.parse('https://lichess.org/oauth?x=1'), opened: true);
    unawaited(_later(2000).then((_) => _end(answer)));
    return answer.future;
  }

  void _end(Completer<LoginOutcome>? answer) {
    if (answer != null && !answer.isCompleted) {
      answer.complete(const LoginCancelled());
    }
  }

  @override
  Future<void> cancel() async => _end(_waiting);

  @override
  Future<LoginOutcome> withToken(String token) async {
    await _later(200);
    return const LoginFailed(LoginProblem.tokenRejected);
  }

  @override
  Future<void> revoke(String token) => _later(100);
}

/// File dialogs that pick each of [answers] in turn, over and over; null is
/// a dialog closed without a choice.
final class MonkeyPicker implements PgnFilePicker {
  MonkeyPicker(this._later, this.answers);

  final Later _later;
  final List<String?> answers;
  int _asked = 0;

  @override
  Future<String?> pickPgn({
    String? startIn,
    List<String> extensions = pgnExtensions,
  }) async {
    await _later(50);
    return answers[_asked++ % answers.length];
  }
}

/// A master games database of three games.
final class MonkeyCorpus extends ScriptedCorpus {
  MonkeyCorpus(this._later) {
    counted = _games.length;
  }

  final Later _later;

  static final List<CorpusGame> _games = [
    for (final (i, names) in const [
      ('Carlsen, Magnus', 'Nakamura, Hikaru'),
      ('Praggnanandhaa, Rameshbabu', 'Nepomniachtchi, Ian Alexandrovich'),
      ('?', '?'),
    ].indexed)
      (
        id: i,
        white: names.$1,
        black: names.$2,
        event: 'World Championship Candidates Tournament, Double Round Robin',
        date: '2024.0${i + 1}.??',
        eco: 'C65',
        result: '1/2-1/2',
        whiteElo: i == 2 ? 0 : 2830,
        blackElo: i == 2 ? 0 : 2780,
        moves: i == 2 ? '' : '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6',
      ),
  ];

  @override
  Future<CorpusResult<CorpusSize>> size(String path) async {
    await _later(60);
    return const CorpusRead((
      games: 3,
      unindexed: 0,
      unplaced: 0,
      bytes: 4096,
      firstDate: '2024.01.01',
      lastDate: '2024.03.01',
      firstIssue: 1500,
      lastIssue: 1501,
      imports: 0,
    ));
  }

  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async {
    await _later(120);
    return CorpusRead((games: _games, more: false));
  }

  @override
  Future<CorpusResult<String>> game(String path, int id) async {
    await _later(60);
    return const CorpusRead('[Event "TWIC"]\n\n1. e4 e5 2. Nf3 Nc6 1/2-1/2\n');
  }

  @override
  Future<CorpusResult<(int, int)>> importPgn(String source, String path) async {
    await _later(500);
    return const CorpusRead((1, 0));
  }
}

/// The viewer's remembered places, kept across windows.
final class MemoryPlaces implements ViewerPlaces {
  final _kept = <String, ReadingPlace>{};

  @override
  Future<ReadingPlace?> load(String path) async => _kept[path];

  @override
  Future<void> save(String path, ReadingPlace place) async =>
      _kept[path] = place;
}

/// Held viewer edits, kept across windows as the draft files are.
final class MemoryDrafts implements ViewerDrafts {
  final kept = <String, ViewerDraft>{};

  @override
  Future<void> keep(ViewerDraft draft, {ViewerDraft? previous}) async =>
      kept[draft.path] = draft;

  @override
  Future<ViewerDraft?> find(String path) async => kept[path];

  @override
  Future<void> drop(ViewerDraft draft) async {
    if (draft.matches(kept[draft.path])) kept.remove(draft.path);
  }

  @override
  Future<void> setAside(String path) async => kept.remove(path);
}
