import 'dart:async';
import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:math';

import '../../chess/pgn/chapter.dart' show manyUnread;
import '../../chess/pgn/chapter_line.dart';
import '../../chess/pgn/main_line.dart';

/// Reads the main lines ([MainLine]) of the games of a large file whose
/// moves nobody has read, for a search or an index over all of them.
///
/// Such a file is opened from its headers (`readChapterShowing`). Reading
/// every game's tree for one search would take some forty times the file's
/// size in memory, so the games are read on isolates of their own and only
/// their main lines come back. Those stay with the games ([knownFor]): the
/// next search, and one after an edit, reads only what is new.
///
/// Two asking for the same games at once — the list's filter and the
/// explorer's tree — share one reading, which stops when both have gone.
final class MainLinesRead {
  MainLinesRead._(this._job, this._onProgress);

  /// The main line read for [line], or null when none has been.
  static MainLine? knownFor(ChapterLine line) => _known[line];

  static final _known = Expando<MainLine>('main line');
  static final _jobs = Expando<_Reading>('main lines being read');

  /// Whether so much of [lines] is unread that reading it here, a game at a
  /// time, would hold the window.
  static bool neededFor(List<ChapterLine> lines) =>
      manyUnread(lines, but: (line) => _known[line] != null);

  /// Starts reading the main lines missing from [lines], or joins whoever
  /// is reading them. [onProgress] hears how many of [lines] are done.
  factory MainLinesRead.start(
    List<ChapterLine> lines, {
    void Function(int done)? onProgress,
  }) {
    final running = _jobs[lines];
    final job = running != null && !running.done.isCompleted
        ? running
        : _jobs[lines] = (_Reading(lines)..start());
    final reader = MainLinesRead._(job, onProgress);
    job.readers.add(reader);
    return reader;
  }

  final _Reading _job;
  final void Function(int done)? _onProgress;

  /// True when every main line is in hand, false when the reading was
  /// stopped. Fails with what went wrong when a reader did.
  Future<bool> get result => _job.done.future;

  /// Leaves the reading, which stops when nobody else waits for it.
  void cancel() {
    if (_job.readers.remove(this) && _job.readers.isEmpty) _job.stop();
  }
}

/// One reading, split over a few isolates by the size of the games.
final class _Reading {
  _Reading(this.lines)
    : missing = [
        for (final line in lines)
          if (!line.isRead && MainLinesRead._known[line] == null) line,
      ];

  final List<ChapterLine> lines;
  final List<ChapterLine> missing;
  final readers = <MainLinesRead>{};
  final done = Completer<bool>();
  final _ports = <ReceivePort>[];
  final _isolates = <Isolate>[];
  late final List<int> _progress;

  /// Enough isolates to shorten the wait, few enough to leave the machine
  /// to its other work; one for no more text than one reads in a moment.
  static int _workersFor(int size) => min(
    (Platform.numberOfProcessors ~/ 4).clamp(1, 4),
    size ~/ (2 * 1024 * 1024) + 1,
  );

  void start() {
    final size = missing.fold(0, (n, line) => n + line.text.length);
    final workers = _workersFor(size);
    final parts = <List<ChapterLine>>[[]];
    var filled = 0;
    for (final line in missing) {
      if (filled >= size * parts.length / workers) parts.add([]);
      parts.last.add(line);
      filled += line.text.length;
    }
    _progress = List.filled(parts.length, 0);
    var left = parts.length;
    for (final (at, part) in parts.indexed) {
      unawaited(
        _read(at, part, () {
          if (--left == 0) _end(() => done.complete(true));
        }),
      );
    }
  }

  void stop() => _end(() => done.complete(false));

  Future<void> _read(int at, List<ChapterLine> part, void Function() ok) async {
    final port = ReceivePort();
    _ports.add(port);
    port.listen((message) {
      switch (message) {
        case int count:
          _heard(at, count);
        case List<MainLine> read:
          for (final (i, line) in part.indexed) {
            MainLinesRead._known[line] = read[i];
          }
          _heard(at, part.length);
          port.close();
          ok();
        case [Object error, Object? stack]:
          _fail(error, StackTrace.fromString('$stack'));
        default:
          _fail(StateError('The reading worker exited without an answer.'));
      }
    });
    try {
      final isolate = await Isolate.spawn(
        _readMainLines,
        (port.sendPort, [for (final line in part) line.text]),
        onError: port.sendPort,
        onExit: port.sendPort,
        debugName: 'main lines',
      );
      _isolates.add(isolate);
      if (done.isCompleted) isolate.kill(priority: Isolate.immediate);
    } on Object catch (error, stack) {
      _fail(error, stack);
    }
  }

  void _heard(int at, int count) {
    if (done.isCompleted) return;
    _progress[at] = count;
    final all = _progress.fold(lines.length - missing.length, (n, c) => n + c);
    for (final reader in readers.toList()) {
      reader._onProgress?.call(all);
    }
  }

  void _fail(Object error, [StackTrace? stack]) =>
      _end(() => done.completeError(error, stack));

  void _end(void Function() complete) {
    if (done.isCompleted) return;
    complete();
    for (final port in _ports) {
      port.close();
    }
    for (final isolate in _isolates) {
      isolate.kill(priority: Isolate.immediate);
    }
  }
}

/// How often a reader says how many games it has done.
const _every = 200;

/// The isolate's work: the main lines, sent back without a copy as it exits.
void _readMainLines((SendPort, List<String>) job) {
  final (port, texts) = job;
  final read = <MainLine>[];
  for (final text in texts) {
    read.add(MainLine.read(text));
    if (read.length % _every == 0) port.send(read.length);
  }
  Isolate.exit(port, read);
}
