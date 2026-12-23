import 'dart:async';
import 'dart:isolate';

import '../../chess/fen.dart' show positionKey;
import '../../chess/game_filter.dart';
import '../../chess/game_shape.dart';
import '../../chess/pgn/game_text.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/main_line.dart';

/// A filter over one immutable header snapshot. Regex evaluation must never
/// run on the UI isolate: even a short header can cause exponential work.
/// Cancellation and the deadline kill the isolate, including one still being
/// spawned.
///
/// The move trees do not cross the boundary. Sending them copies every move
/// of every game, here, before the isolate starts: most of a second for ten
/// thousand games, with the window held, and the file's moves in memory
/// twice. What a filter reads of a game's moves is small — whether its main
/// line reaches a position, the moves of that line as text, and how its
/// material changed — so that is taken from the trees on this isolate, a
/// turn at a time ([turn]), and only that is sent. Of its headers only the
/// values the rules read go too, in one list. A game of a file too
/// large to hold every tree of comes as its main line instead
/// ([MainLine]), which holds the same.
final class FilterRun {
  FilterRun.start(
    List<List<PgnHeader>> headers,
    GameFilter filter, {
    Duration timeout = const Duration(seconds: 2),
    List<GameTree?>? trees,
    List<MainLine?>? mainLines,
  }) {
    _timer = Timer(timeout, () {
      _fail(TimeoutException('Filtering exceeded its time limit.'));
    });
    unawaited(_run(headers, filter, trees, mainLines));
  }

  /// How long the trees are read before the event loop gets its own: a
  /// quarter of a frame.
  static const turn = Duration(milliseconds: 4);

  final _done = Completer<List<bool>?>();
  ReceivePort? _port;
  Isolate? _isolate;
  Timer? _timer;

  /// Null means cancelled; failures, including timeout, complete with error.
  Future<List<bool>?> get result => _done.future;

  void cancel() {
    if (_done.isCompleted) return;
    _close();
    _done.complete(null);
  }

  Future<void> _run(
    List<List<PgnHeader>> headers,
    GameFilter filter,
    List<GameTree?>? trees,
    List<MainLine?>? mainLines,
  ) async {
    final _MovesRead moves;
    try {
      moves = await _movesRead(headers.length, filter, trees, mainLines);
    } on Object catch (error, stack) {
      return _fail(error, stack);
    }
    if (_done.isCompleted) return;
    await _spawn(headers, filter, moves);
  }

  /// What [filter] reads of each game's moves, for as many games as there
  /// are headers: from its place in [mainLines] when that is given, else
  /// from [trees]. A filter given neither finds no position and no moves.
  Future<_MovesRead> _movesRead(
    int games,
    GameFilter filter,
    List<GameTree?>? trees,
    List<MainLine?>? mainLines,
  ) async {
    final position = filter.position;
    final key = position == null ? null : positionKey(position);
    final reaches = position == null ? null : List.filled(games, false);
    final sans = filter.readsMoves
        ? List<List<String>>.filled(games, const [])
        : null;
    final shapes = filter.readsShape
        ? List<GameShape?>.filled(games, null)
        : null;
    if (trees == null || (reaches == null && sans == null && shapes == null)) {
      return (reaches: reaches, sans: sans, shapes: shapes);
    }
    final clock = Stopwatch()..start();
    for (final (index, tree) in trees.indexed) {
      if (clock.elapsed >= turn) {
        await Future<void>.delayed(Duration.zero);
        if (_done.isCompleted) break;
        clock.reset();
      }
      if (mainLines?[index] case final line?) {
        reaches?[index] = line.positions.contains(key);
        sans?[index] = line.sans;
        shapes?[index] = line.shape;
        continue;
      }
      if (position != null) {
        reaches?[index] = tree?.mainLineTo(position) != null;
      }
      sans?[index] = mainLineSans(tree);
      shapes?[index] = mainLineShape(tree);
    }
    return (reaches: reaches, sans: sans, shapes: shapes);
  }

  Future<void> _spawn(
    List<List<PgnHeader>> headers,
    GameFilter filter,
    _MovesRead moves,
  ) async {
    final port = _port = ReceivePort();
    port.listen((message) {
      switch (message) {
        case List<bool> passes:
          _close();
          if (!_done.isCompleted) _done.complete(passes);
        case [Object error, Object? stack]:
          _fail(StateError('$error\n$stack'));
        default:
          _fail(StateError('The filter worker exited without an answer.'));
      }
    });
    try {
      final isolate = await Isolate.spawn(
        _filterHeaders,
        (port.sendPort, _HeadersRead.of(headers, filter), filter, moves),
        onError: port.sendPort,
        onExit: port.sendPort,
        debugName: 'PGN filter',
      );
      _isolate = isolate;
      if (_done.isCompleted) isolate.kill(priority: Isolate.immediate);
    } on Object catch (error, stack) {
      _fail(error, stack);
    }
  }

  void _fail(Object error, [StackTrace? stack]) {
    if (_done.isCompleted) return;
    _close();
    _done.completeError(error, stack);
  }

  void _close() {
    _timer?.cancel();
    _port?.close();
    _isolate?.kill(priority: Isolate.immediate);
  }
}

/// What a filter reads of the games' moves: whether each game's main line
/// reaches the filter's position, each main line as the filter compares
/// moves, and each game's shape. Each is null when the filter does not ask.
typedef _MovesRead = ({
  List<bool>? reaches,
  List<List<String>>? sans,
  List<GameShape?>? shapes,
});

/// The values the rules read of every game's headers, [names] of the first
/// game and then of the next: one list to copy to the isolate, where thirty
/// thousand games' headers are half a million objects.
final class _HeadersRead {
  const _HeadersRead(this.games, this.names, this.values);

  factory _HeadersRead.of(List<List<PgnHeader>> headers, GameFilter filter) {
    final names = filter.headersRead.toList();
    return _HeadersRead(headers.length, names, [
      for (final tags in headers)
        for (final name in names) tagValue(tags, name),
    ]);
  }

  final int games;
  final List<String> names;
  final List<String?> values;

  String? value(int game, String name) {
    final at = names.indexOf(name);
    return at < 0 ? null : values[game * names.length + at];
  }
}

void _filterHeaders((SendPort, _HeadersRead, GameFilter, _MovesRead) job) {
  final (port, headers, filter, moves) = job;
  Isolate.exit(port, [
    for (var index = 0; index < headers.games; index++)
      filter.keeps(
            (name) => headers.value(index, name),
            moves: moves.sans?[index],
            shape: moves.shapes?[index],
          ) &&
          (moves.reaches?[index] ?? true),
  ]);
}
