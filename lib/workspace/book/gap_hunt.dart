import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/opponent_model.dart';
import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/chapter_sections.dart';
import '../../chess/pgn/game_tree.dart';
import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/pgn_document_store.dart';
import '../../storage/settings_store.dart';
import '../document/document_session.dart';
import '../latest.dart';
import 'gap_walk.dart';
import 'replies.dart';

/// What a reply row says when the position after it is answered by another
/// line of the same chapter rather than by another chapter.
const hereLabel = 'this chapter';

/// Where in the open chapter the opponent's likely replies go unanswered:
/// the walk over the whole chapter, and the gap `Next gap` took the user
/// to.
///
/// Walks again when the chapter is another value or the rating or the
/// floor changed. Reads the [DocumentSession], the [SettingsStore] and,
/// through [RepertoireAnswers], the other chapters of the repertoire, so a
/// reply another chapter answers is not called a gap here; never holds a
/// copy of the tree or the cursor. Notifies when a walk starts or ends and
/// when the marked gap changes, not for every cursor move.
final class GapHunt extends ChangeNotifier {
  GapHunt({
    required this._session,
    required this._model,
    required this._settings,
    required this._answers,
  }) {
    _session.anyChange.addListener(_follow);
    _settings.addListener(_follow);
    _follow();
  }

  final DocumentSession _session;
  final ReplyModel _model;
  final SettingsStore _settings;
  final RepertoireAnswers _answers;

  ChapterRef? _source;
  GapWalk? _walk;
  bool _walking = false;
  Gap? _highlighted;
  int _gapIndex = -1;
  String? _problem;

  /// The chapter value and the settings the current walk is for.
  ({Object chapter, OpponentModel model, int elo, int onceIn})? _walkedFor;

  /// One ticket per walk: a walk of a chapter left behind is dropped.
  final _walks = Latest();

  /// The last finished walk over the open chapter, or null before the
  /// first one over it finishes. While [walking] after an edit it is the
  /// walk before the edit, and says so; another chapter never shows this
  /// one's.
  GapWalk? get walk => _walk;

  bool get walking => _walking;

  /// Why the other chapters could not be read at all, when they could not.
  String? get problem => _problem;

  /// The walk over the chapter as it is now; null while one is on its way.
  GapWalk? get currentWalk => !_walking && _problem == null ? _walk : null;
  bool get canNextGap => currentWalk?.gaps.isNotEmpty ?? false;

  /// The gap Next took the user to, until the cursor leaves it.
  Gap? get highlighted => _highlighted;

  /// Committed sibling changes can add or remove answers without changing the
  /// open chapter. Cancel the old walk and discard its navigation targets.
  void refreshAnswers() {
    _answers.forget();
    _clear();
    _follow();
  }

  /// Takes the board to the next gap, most reached first, round and round.
  /// A missing reply lands on the position before it, with the reply's row
  /// marked in the table; a dead end lands where the chapter stops.
  void nextGap() {
    final gaps = currentWalk?.gaps ?? const [];
    if (gaps.isEmpty) return;
    _gapIndex = (_gapIndex + 1) % gaps.length;
    final gap = gaps[_gapIndex];
    _highlighted = gap;
    _session.cursor.goTo(gap.at);
    notifyListeners();
  }

  void _failed(Object error) {
    log.w('walk gaps', error);
    _problem = '$error';
    _walking = false;
    _highlighted = null;
    _gapIndex = -1;
    notifyListeners();
  }

  /// Walks again when the chapter is another value or the model, the
  /// rating or the floor changed, and lets go of the marked gap when the
  /// cursor leaves it: a refusal, a flip or another setting changes nothing
  /// here.
  void _follow() {
    final chapter = _session.chapter;
    if (chapter == null) {
      if (_walkedFor != null || _highlighted != null) _clear();
      return;
    }
    var changed = false;
    if (_highlighted != null && _session.cursor.value != _highlighted!.at) {
      _highlighted = null;
      changed = true;
    }
    if (_session.source != _source) {
      // The chapter that was open may have been edited; what its file
      // answers is read again the next time another chapter is walked.
      if (_source case final left?) _answers.forgetFile(left.path);
      _source = _session.source;
      // Its gaps are places in its tree, not in this one's.
      _walk = null;
      _highlighted = null;
      _gapIndex = -1;
      changed = true;
    }
    final s = _settings.value;
    final seen = _walkedFor;
    if (seen == null ||
        !identical(seen.chapter, chapter) ||
        seen.model != s.opponentModel ||
        seen.elo != s.opponentElo ||
        seen.onceIn != s.coverOnceIn) {
      _walkedFor = (
        chapter: chapter,
        model: s.opponentModel,
        elo: s.opponentElo,
        onceIn: s.coverOnceIn,
      );
      _rewalk();
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void _clear() {
    _walk = null;
    _walking = false;
    _highlighted = null;
    _gapIndex = -1;
    _walkedFor = null;
    _problem = null;
    _walks.cancel();
    notifyListeners();
  }

  /// A repertoire chapter is walked; a single game of a file is not, since
  /// its gaps are not anybody's to fill.
  void _rewalk() {
    final ticket = _walks.begin();
    final chapter = _session.chapter!;
    if (_session.game != null) {
      _walk = null;
      _walking = false;
      return;
    }
    _walking = true;
    _problem = null;
    _highlighted = null;
    _gapIndex = -1;
    unawaited(
      _walked(
        ticket,
        chapter.tree,
        chapter.side,
        source: _session.source,
        floor: 1 / _settings.value.coverOnceIn,
      ),
    );
  }

  Future<void> _walked(
    Ticket ticket,
    GameTree tree,
    Side side, {
    required ChapterRef? source,
    required double floor,
  }) async {
    try {
      final elsewhere = await _answers.including(source, tree, side);
      if (ticket.overtaken) return;
      final walk = await walkGaps(
        tree: tree,
        side: side,
        floor: floor,
        shares: _model.sharesAt,
        overtaken: () => ticket.overtaken,
        elsewhere: elsewhere,
      );
      if (ticket.overtaken || walk == null) return;
      _walk = walk;
      _walking = false;
      _gapIndex = -1;
      notifyListeners();
    } on Object catch (error) {
      if (ticket.current) _failed(error);
    }
  }

  @override
  void dispose() {
    _walks.close();
    _session.anyChange.removeListener(_follow);
    _settings.removeListener(_follow);
    super.dispose();
  }
}

/// What the other chapters of a repertoire answer: for each position at
/// which one of them has a move of ours, the name of that chapter.
///
/// A gap is a position the opponent reaches often and the repertoire has
/// no answer for — the repertoire, not the page. A reply the Petroff
/// chapter answers is not a gap in the Italian one, whatever the Italian
/// file says. The other chapters are read from disk and their positions
/// kept until [forget]: the library says when its files change, and the
/// chapter that was just open may have been edited, so a change of chapter
/// forgets that chapter's file ([forgetFile]). Draft chapters do not count;
/// a proposal is not an answer, and a chapter that cannot be read answers
/// nothing rather than stopping the others being asked.
final class RepertoireAnswers {
  RepertoireAnswers({required this._files, required this._documents});

  final ChapterFiles _files;
  final PgnDocumentStore _documents;

  /// What each chapter answers, by chapter, as last read.
  final _read = <ChapterRef, _Answered>{};

  /// Overtaken by [forget] and [forgetFile], so a read that was on its way
  /// when the files changed is not kept as what they answer now.
  final _reads = Latest();

  /// The library as last listed, asked again after either forget: every
  /// change that can move a chapter between folders reaches one of them.
  Future<RepertoireListing>? _listing;

  /// Drops what was read; the next question reads the files again.
  void forget() {
    _reads.cancel();
    _read.clear();
    _listing = null;
  }

  /// Drops what was read from the file at [path], every chapter of it; the
  /// other files stay as they were read.
  void forgetFile(String path) {
    _reads.cancel();
    _read.removeWhere((chapter, _) => chapter.path == path);
    _listing = null;
  }

  /// Every position answered from [side]: [tree]'s own, named [hereLabel],
  /// and those of the other chapters of [chapter]'s repertoire, as [around]
  /// names them. The one set both the Replies tab and the chapter audit walk
  /// against, so a reply one of them leaves alone the other does too.
  Future<Map<String, String>> including(
    ChapterRef? chapter,
    GameTree tree,
    Side side,
  ) async => Map.unmodifiable({
    if (chapter != null) ...await around(chapter, side),
    for (final position in answeredPositions(tree, side)) position: hereLabel,
  });

  /// The positions the chapters of [chapter]'s repertoire other than itself
  /// answer from [side], each naming the first chapter, in folder order,
  /// that answers it.
  Future<Map<String, String>> around(ChapterRef chapter, Side side) async {
    final ticket = _reads.now;
    final listed = _listing ??= _files.list();
    // A listing that failed is asked again next time.
    void retryNextTime() {
      if (identical(_listing, listed)) _listing = null;
    }

    final RepertoireListing listing;
    try {
      listing = await listed;
    } on Object {
      retryNextTime();
      rethrow;
    }
    if (listing is! Repertoires) {
      retryNextTime();
      return const {};
    }
    final folder = listing.folders
        .where((f) => f.chapters.any((c) => c.path == chapter.path))
        .firstOrNull;
    if (folder == null) return const {};
    final answers = <String, String>{};
    // A course file holds many chapters; it is read once for all of them.
    final files = <String, Future<Chapter?>>{};
    for (final other in folder.chapters) {
      // By chapter, not by file: the other chapters of a course file are
      // other chapters.
      if (other == chapter || other.heading.draft) continue;
      // A file that could not be read is asked again next time rather than
      // remembered as answering nothing. One read while the files changed
      // answers this question, which was asked before, and is not kept.
      var answered = _read[other];
      if (answered == null) {
        final file = await (files[other.path] ??= _file(other));
        answered = file == null ? _Answered.none : _answeredIn(other, file);
        if (file != null && ticket.current) _read[other] = answered;
      }
      if (answered.side != side) continue;
      for (final position in answered.positions) {
        answers.putIfAbsent(position, () => other.name);
      }
    }
    return answers;
  }

  _Answered _answeredIn(ChapterRef ref, Chapter file) {
    final chapter = sectionView(file, ref.section).chapter;
    return _Answered(
      chapter.side,
      answeredPositions(chapter.tree, chapter.side),
    );
  }

  Future<Chapter?> _file(ChapterRef ref) async {
    switch (await _documents.open(ref)) {
      case Opened(:final text):
        return readChapter(name: ref.fileName, text: text);
      case Absent():
        return null;
      case Unreadable(:final detail):
        log.w('read what ${ref.path} answers', detail);
        return null;
    }
  }
}

final class _Answered {
  const _Answered(this.side, this.positions);

  static const none = _Answered(null, <String>{});

  /// Null for a chapter that could not be read, which answers nothing.
  final Side? side;

  final Set<String> positions;
}
