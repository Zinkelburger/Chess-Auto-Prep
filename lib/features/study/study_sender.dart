import 'package:flutter/foundation.dart';

import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/chapter_edit.dart';
import '../../chess/pgn/chapter_line.dart';
import '../../chess/pgn/game_text.dart';
import '../../chess/pgn/study.dart';
import '../../chess/pgn/study_cleanup.dart';
import '../../chess/pgn/study_lichess.dart';
import '../../diagnostics/log.dart';
import '../../net/lichess_studies.dart';
import '../../net/lichess_study_writes.dart';
import '../../storage/chapter_files.dart' show ChapterRef;
import '../../storage/pending_writes.dart';
import '../../workspace/document/document_session.dart';
import 'study_chapter_commands.dart' show studyNameOf;

/// Sending the open study to the user's Lichess account, one send at a time.
///
/// Each chapter goes as its own request, so it keeps its name and the side
/// it is seen from. A chapter that came from the study being sent to, or
/// was sent there before, names its Lichess chapter in `ChapterURL`: its
/// moves and tags are put in place of Lichess's and it keeps its place
/// there, once: a later chapter naming the same one is added. Every other
/// chapter is added. The chapters Lichess made are then
/// written into the study as `ChapterURL`, as one undoable edit, so sending
/// again updates them instead of adding them twice.
final class StudySender extends ChangeNotifier {
  StudySender(
    this._writer,
    this._session, {
    required this.openPage,
    this.pendingWrites,
    this.writeAway,
  });

  /// Writes an edit into a study that is no longer the one open, and
  /// answers whether it landed: where the links go when the user left the
  /// study before Lichess answered.
  final Future<bool> Function(ChapterRef, ChapterEdit Function(Chapter))?
  writeAway;

  /// What the app waits for at exit: a send, up to its links being written
  /// into the study, so a send cut short does not add the chapters twice.
  final PendingWrites? pendingWrites;

  final LichessStudyWriter _writer;
  final DocumentSession _session;

  /// Shows a page in the desktop's browser; whether it went.
  final Future<bool> Function(Uri) openPage;

  StudySend _state = const SendIdle();
  bool _disposed = false;

  /// What this window last sent to each Lichess chapter, moves and tags.
  /// Sending the same again changes nothing there but the computer analysis
  /// Lichess keeps for the chapter, which every replacement clears.
  final _onLichess = <String, String>{};

  StudySend get state => _state;

  /// Lichess keeps at most this many chapters in one study.
  static const maxChapters = 64;

  /// The Lichess study the open study's chapters name, when they name one
  /// and only one: where sending goes back to by default.
  String? linkedStudy(Chapter chapter) {
    final studies = {
      for (final line in chapter.lines)
        if (tagValue(line.tags, chapterUrlTag) case final url?)
          if (parseStudyLink(url) case final link?) link.studyId,
    };
    return studies.length == 1 ? studies.single : null;
  }

  /// Sends the open study: into the Lichess study [into], or into a new
  /// private one when it is null.
  Future<void> send({String? into}) {
    final sending = _send(into);
    pendingWrites?.watch(this, sending);
    return sending;
  }

  Future<void> _send(String? into) async {
    if (_state is Sending) return;
    final chapter = _session.snapshot();
    final source = _session.source;
    final problem = chapter == null || source == null
        ? const SendFailed('Open a study first.')
        : into == null && chapter.lines.length > maxChapters
        ? const SendFailed(
            'Lichess keeps at most $maxChapters chapters in a study. Split '
            'this one first.',
          )
        : null;
    if (problem != null) {
      _set(problem);
      return;
    }
    // Before anything is waited for: a second press meanwhile would make a
    // second study.
    _set(Sending(0, chapter!.lines.length));
    final String? study;
    try {
      if (!await _writer.signedIn) {
        _set(SendFailed.of(LichessWriteProblem.signedOut));
        return;
      }
      if (_disposed) return;
      study = into ?? await _created(chapter);
    } on Object catch (error) {
      // Only the kind of failure: the error may carry the credential.
      log.w('send the study to Lichess', error.runtimeType);
      _set(const SendFailed('The study could not be sent.'));
      return;
    }
    if (study == null) return;
    final run = _Run(study, fresh: into == null);
    try {
      for (final (index, line) in chapter.lines.indexed) {
        if (_disposed) return;
        _set(Sending(index, chapter.lines.length));
        if (await _sent(run, index, line, studyNameIn(chapter.lines)) ==
            false) {
          break;
        }
      }
    } on Object catch (error) {
      // The chapters Lichess already made keep their links below.
      log.w('write a Lichess study chapter', error.runtimeType);
      run.failure = const LichessNotWritten(LichessWriteProblem.unreachable);
    }
    if (_disposed) return;
    if (!await _record(source!, chapter, run.urls)) {
      _set(
        SendFailed(
          'The chapters went to Lichess, but the study could not keep their '
          'links, so sending again adds them again.',
          study: study,
        ),
      );
      return;
    }
    _set(switch (run.failure) {
      final failed? => SendFailed(
        run.added + run.updated == 0
            ? failed.sentence
            : '${failed.sentence} ${_counted(run.added, run.updated)} before '
                  'it stopped; sending again picks up from there.',
        login: failed.problem.needsLogin,
        study: study,
      ),
      null => SendDone(
        study,
        added: run.added,
        updated: run.updated,
        skipped: run.skipped,
      ),
    });
  }

  /// A new private study named after [chapter]'s, or null when Lichess
  /// would not make one, with the reason on screen.
  Future<String?> _created(Chapter chapter) async {
    final created = await _writer.create(_lichessName(studyNameOf(chapter)));
    switch (created) {
      case LichessNotWritten(:final problem, :final sentence):
        _set(SendFailed(sentence, login: problem.needsLogin));
        return null;
      case LichessWritten(:final id?):
        return id;
      case LichessWritten():
        _set(SendFailed.of(LichessWriteProblem.http));
        return null;
    }
  }

  /// Sends chapter [index]: in place of the Lichess chapter it names in
  /// [run]'s study, else as a new one. False when Lichess refused it and
  /// the send stops; null when it could not be read whole and stays here.
  Future<bool?> _sent(
    _Run run,
    int index,
    ChapterLine line,
    String? study,
  ) async {
    final pgn = lichessChapterPgn(line);
    if (pgn == null) {
      run.skipped++;
      return null;
    }
    final link = switch (tagValue(line.tags, chapterUrlTag)) {
      final url? => parseStudyLink(url),
      null => null,
    };
    final tags = lichessTagsOf(line);
    final form = '$tags\n$pgn';
    LichessWrite? result;
    // Two chapters naming one Lichess chapter (a copy, a chapter imported
    // again) would overwrite each other there: the first takes its place and
    // the next goes as a new chapter.
    if (!run.fresh &&
        link?.studyId == run.study &&
        link?.chapterId != null &&
        run.replacing.add(link!.chapterId!)) {
      final at = '${run.study}/${link.chapterId}';
      // Sent as it is before: left alone while Lichess still has it.
      final there = _onLichess[at] == form
          ? await _writer.hasChapter(run.study, link.chapterId!)
          : null;
      if (there ?? false) return true;
      if (there == null) {
        result = await _writer.replaceChapter(
          run.study,
          link.chapterId!,
          pgn: pgn,
          tags: tags,
        );
      }
      if (result is LichessWritten) {
        run.updated++;
        _onLichess[at] = form;
      }
      // A chapter deleted on Lichess since is sent again as a new one.
      if (result case LichessNotWritten(
        problem: LichessWriteProblem.notFound,
      )) {
        result = null;
      }
    }
    result ??= await _writer.addChapter(
      run.study,
      pgn: pgn,
      name: _lichessName(studyChapterName(line, index: index, study: study)),
      orientation: studyOrientation(line),
      // A new study comes with an empty chapter; the first one sent takes
      // its place.
      initial: run.fresh && run.added == 0,
    );
    switch (result) {
      case LichessNotWritten failed:
        run.failure = failed;
        return false;
      case LichessWritten(:final id?):
        run.added++;
        run.urls[index] = chapterUrl(run.study, id);
        _onLichess['${run.study}/$id'] = form;
      case LichessWritten():
    }
    return true;
  }

  /// The study a Lichess study or chapter link names, or null.
  static String? studyIn(String link) => parseStudyLink(link)?.studyId;

  /// The page of a Lichess study.
  static Uri studyPage(String study) =>
      Uri.https('lichess.org', '/study/$study');

  /// The `ChapterURL` Lichess's own export gives a chapter.
  static String chapterUrl(String study, String chapter) =>
      'https://lichess.org/study/$study/$chapter';

  /// Back to the start, for the next send.
  void reset() {
    if (_state is! Sending) _set(const SendIdle());
  }

  /// Where the chapters Lichess made live, written into the study they were
  /// sent from: through its editor while it is open, else on disk. A link
  /// goes only to the chapter [sent] had in its place, as it was sent, so a
  /// chapter moved or changed meanwhile takes none. False when the links
  /// could not be written.
  Future<bool> _record(
    ChapterRef source,
    Chapter sent,
    Map<int, String> urls,
  ) async {
    if (urls.isEmpty) return true;
    (String, String?) asSent(List<ChapterLine> lines, int index) => (
      studyChapterName(lines[index], index: index, study: studyNameIn(lines)),
      lichessChapterPgn(lines[index]),
    );
    var placed = true;
    ChapterEdit linked(Chapter now) {
      final still = {
        for (final MapEntry(key: index, value: url) in urls.entries)
          if (index < now.lines.length &&
              asSent(now.lines, index) == asSent(sent.lines, index))
            index: url,
      };
      placed = still.length == urls.length;
      return withStudyTag(now, chapterUrlTag, still);
    }

    if (_session.source == source) {
      final refused = _session.apply(linked, writes: true);
      if (refused != null) {
        log.w('keep the Lichess links of ${source.path}', refused);
      }
      return refused == null && placed;
    }
    final written = await writeAway?.call(source, linked) ?? false;
    return written && placed;
  }

  static String _counted(int added, int updated) => [
    if (added > 0) '$added ${added == 1 ? 'chapter' : 'chapters'} added',
    if (updated > 0) '$updated updated',
  ].join(', ').replaceFirstMapped(RegExp('^.'), (m) => m[0]!.toUpperCase());

  /// Lichess names are at most 100 characters.
  static String _lichessName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'Study';
    return trimmed.length <= 100 ? trimmed : trimmed.substring(0, 100);
  }

  void _set(StudySend state) {
    if (_disposed) return;
    _state = state;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Where a send stands.
sealed class StudySend {
  const StudySend();
}

final class SendIdle extends StudySend {
  const SendIdle();
}

/// [done] of [total] chapters gone.
final class Sending extends StudySend {
  const Sending(this.done, this.total);

  final int done, total;
}

final class SendDone extends StudySend {
  const SendDone(
    this.study, {
    required this.added,
    required this.updated,
    required this.skipped,
  });

  /// The Lichess study the chapters went to.
  final String study;
  final int added, updated;

  /// Chapters that could not be read whole, and stayed here.
  final int skipped;
}

final class SendFailed extends StudySend {
  const SendFailed(this.sentence, {this.login = false, this.study});

  SendFailed.of(LichessWriteProblem problem)
    : this(problem.sentence, login: problem.needsLogin);

  final String sentence;

  /// Logging in (again) is the way out.
  final bool login;

  /// The Lichess study made or written to before it stopped, if any.
  final String? study;
}

/// One send's progress through the chapters.
final class _Run {
  _Run(this.study, {required this.fresh});

  /// The Lichess study the chapters go to.
  final String study;

  /// Made by this send, so nothing in it is the study's yet.
  final bool fresh;

  /// The `ChapterURL` of each chapter Lichess made, by its place here.
  final urls = <int, String>{};

  /// The Lichess chapters a chapter of this send has already gone in place of.
  final replacing = <String>{};
  var added = 0, updated = 0, skipped = 0;
  LichessNotWritten? failure;
}
