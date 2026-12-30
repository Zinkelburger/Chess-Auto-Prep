import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../diagnostics/log.dart';
import '../../net/http_client.dart';
import '../../storage/master_games_import.dart';
import '../../storage/pending_writes.dart';

/// A resumable series of weekly imports into the master games database at
/// [path]. Issues already in it are skipped, so a later run brings it up to
/// date; a stop finishes the current issue. Its HTTP client belongs to this
/// run only.
class TwicDownload extends ChangeNotifier {
  TwicDownload(this.path, {http.Client Function()? client, this.pendingWrites})
    : _client = client ?? appHttpClient;

  final String path;
  final http.Client Function() _client;
  final PendingWrites? pendingWrites;
  bool running = false;
  bool _stopping = false;
  bool _disposed = false;
  String status = '';
  String? problem;
  int done = 0;
  int total = 0;
  int skipped = 0;

  /// The last run went through every issue asked for: nothing is left to
  /// download until the next issue.
  bool finished = false;

  /// The issues this run went past: TWIC does not have them, or what it
  /// sent cannot be read. The next run asks for them again.
  final _leftOut = <int>[];

  /// So many issues in a row TWIC does not give mean the site, not them.
  static const _missingInARow = 3;

  /// The unreadable database this run set aside, if it had to.
  String? setAside;

  Future<void> start(int weeks) {
    if (running || _disposed) return Future.value();
    final work = _run(weeks.clamp(1, 520));
    pendingWrites?.watch(this, work);
    return work;
  }

  void stop() {
    if (!running) return;
    _stopping = true;
    status = 'Stopping after the current issue…';
    _notify();
  }

  Future<void> _run(int weeks) async {
    running = true;
    _stopping = false;
    finished = false;
    problem = null;
    done = 0;
    total = weeks;
    skipped = 0;
    _leftOut.clear();
    setAside = null;
    status = 'Finding the latest TWIC issue…';
    _notify();
    final client = _client();
    try {
      final latest = await _latestIssue(client);
      final path = this.path;
      final database = await _issuesElsewhere(path);
      var kept = database.issues;
      setAside = database.setAside;
      String? firstCopy;
      for (
        var issue = latest;
        issue > latest - weeks && issue >= 920;
        issue--
      ) {
        if (_stopping) break;
        final newFile = kept.contains(issue)
            ? false
            : await _issueOrLeftOut(client, issue, weeks);
        if (newFile == null) break;
        if (newFile && firstCopy != null) return _unreadableAgain(firstCopy);
        if (newFile) {
          firstCopy = setAside;
          // The new file holds only this issue: go through the whole
          // window again, the issues already done this run included.
          kept = {issue};
          issue = latest + 1;
          done = 0;
          _leftOut.clear();
          continue;
        }
        done++;
        _notify();
      }
      finished = !_stopping;
      status = _ended();
    } on Object catch (error) {
      log.w('download TWIC', error);
      problem = [
        'Could not finish the TWIC download.',
        ?_failure(error),
      ].join(' ');
      status = 'Completed issues are saved. Try again to resume.';
    } finally {
      client.close();
      running = false;
      _notify();
    }
  }

  /// What a run that was not cut short says at its end.
  String _ended() => [
    _stopping ? 'Stopped. Download again to resume.' : 'TWIC database ready.',
    if (skipped > 0) 'Skipped $skipped unsupported or unfinished games.',
    if (_leftOut.isNotEmpty)
      'Left out TWIC ${_listed(_leftOut)}, which could not be read.',
    if (setAside case final copy?)
      'The database could not be read, so it was set aside as '
          '${p.basename(copy)} and a new one started.',
  ].join(' ');

  /// `1603`, `1603 and 1602`, `1603, 1602 and 1590`.
  static String _listed(List<int> issues) => [
    if (issues.length > 1) issues.take(issues.length - 1).join(', '),
    '${issues.last}',
  ].join(' and ');

  /// Why the run stopped, in words: no connection, TWIC's own answer, or
  /// what the import says (a full disk among them); null when the error
  /// says nothing the user can use.
  static String? _failure(Object error) => switch (error) {
    http.ClientException() || TimeoutException() =>
      'Could not reach theweekinchess.com; it needs a connection.',
    StateError(:final message) => message,
    FormatException(:final message) => message,
    _ => describeImportFailure(error),
  };

  /// Ends a run whose new file turned unreadable too: the disk is suspect,
  /// so both copies are kept and the run stops rather than start over again.
  void _unreadableAgain(String firstCopy) {
    final copies = '${p.basename(firstCopy)} and ${p.basename(setAside!)}';
    log.w('download TWIC', StateError('Unreadable again; set aside $copies.'));
    problem =
        'The master games database became unreadable again while '
        'downloading; it was set aside as $copies. '
        'Check the disk and try again.';
    status = 'Completed issues are saved. Try again to resume.';
  }

  /// The newest issue TWIC lists.
  Future<int> _latestIssue(http.Client client) async {
    final index = await client
        .get(Uri.https('theweekinchess.com', '/twic'))
        .timeout(const Duration(seconds: 30));
    if (index.statusCode != 200) {
      throw StateError('TWIC answered HTTP ${index.statusCode}.');
    }
    final issues =
        RegExp(
            r'twic(\d{1,6})g\.zip',
          ).allMatches(index.body).map((match) => int.parse(match[1]!)).toList()
          ..sort();
    if (issues.isEmpty) {
      throw const FormatException('Could not find TWIC downloads.');
    }
    return issues.last;
  }

  /// [_issue], going past one that cannot be had: it is left out as any
  /// other issue is done. Throws what is wrong at the third in a row.
  Future<bool?> _issueOrLeftOut(
    http.Client client,
    int issue,
    int weeks,
  ) async {
    try {
      return await _issue(client, issue, weeks);
    } on _BadIssue catch (bad) {
      log.w('download TWIC $issue', bad.reason);
      _leftOut.add(issue);
      const row = _missingInARow;
      if (_leftOut.length >= row &&
          _leftOut[_leftOut.length - row] == issue + row - 1) {
        throw StateError(bad.reason);
      }
      return false;
    }
  }

  /// Downloads and imports one issue: null when a stop arrived before the
  /// import began, otherwise whether the import found the database
  /// unreadable, set it aside and started a new one.
  Future<bool?> _issue(http.Client client, int issue, int weeks) async {
    status = 'Downloading TWIC $issue · ${done + 1} of $weeks';
    _notify();
    final response = await client
        .get(Uri.https('theweekinchess.com', '/zips/twic${issue}g.zip'))
        .timeout(const Duration(seconds: 60));
    if (response.statusCode case final code when code != 200) {
      final answer = 'TWIC $issue answered HTTP $code.';
      if (code == 404 || code == 410) throw _BadIssue(answer);
      throw StateError(answer);
    }
    if (_stopping) return null;
    status = 'Importing TWIC $issue · ${done + 1} of $weeks';
    _notify();
    final ((int, int), String?) imported;
    try {
      imported = await _importElsewhere(path, issue, response.bodyBytes);
    } on FormatException catch (error) {
      throw _BadIssue(error.message);
    }
    final (counts, copy) = imported;
    setAside = copy ?? setAside;
    skipped += counts.$2;
    return copy != null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopping = true;
    super.dispose();
  }
}

/// One issue that cannot be had, which costs only itself.
final class _BadIssue implements Exception {
  const _BadIssue(this.reason);
  final String reason;
}

// The two below are top level, so the closure each sends carries only its
// arguments: one made inside a [TwicDownload] method shares its context with
// the closures there that hold `this`, and so would try to send the whole
// download with it.

/// [masterGamesIssues] on another isolate.
Future<({Set<int> issues, String? setAside})> _issuesElsewhere(String path) =>
    Isolate.run(() => masterGamesIssues(path));

/// TWIC [issue] imported from [bytes] into the database at [path] on
/// another isolate: the games added and skipped, and the copy the database
/// was set aside as, if it could not be read.
Future<((int, int), String?)> _importElsewhere(
  String path,
  int issue,
  Uint8List bytes,
) => Isolate.run(() {
  String? copy;
  final counts = withMasterGames(
    path,
    (db) => importTwicIssueInto(db, issue, bytes),
    setAside: (value) => copy = value,
  );
  return (counts, copy);
});
