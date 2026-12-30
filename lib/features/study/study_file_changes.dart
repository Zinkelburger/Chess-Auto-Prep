import 'package:path/path.dart' as p;

import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/deleted_chapters.dart';
import '../../storage/document_ref.dart';
import '../../storage/operation_id.dart';
import '../../storage/pending_writes.dart';
import '../../storage/pgn_document_store.dart' as store;
import '../../storage/player_files.dart';
import '../../ui/file_names.dart';
import '../../workspace/document/document_saver.dart';
import '../../workspace/document/document_session.dart';
import 'studies_state.dart';

/// How a study file is renamed, restored from recovery or deleted on disk,
/// and how the workspace follows it.
///
/// Each change reads the revision it acts on when it runs, holding the file
/// against opening while it does ([changing]). A rename or restore the store
/// could not confirm keeps its operation id and the revision it read until a
/// retry settles it ([canRetryRename], [canRetryRestore]). A delete the store
/// recorded and did not finish needs no retry: recovery carries it out at a
/// later access, and the open study is let go then ([followPending]). A study
/// that Players links to is neither renamed nor deleted.
final class StudyFileChanges {
  StudyFileChanges({
    required this._store,
    required this._session,
    required this._saver,
    required this._root,
    required this._resource,
    this.pendingWrites,
    this.linkedPlayers,
  });

  final store.PgnDocumentStore _store;
  final DocumentSession _session;
  final DocumentSaver _saver;

  /// The `studies` folder, absolute.
  final String _root;

  /// What the moves are accepted as owed by: the owner whose one change at a
  /// time they are, which its own saves share.
  final Object _resource;
  final PendingWrites? pendingWrites;
  final PlayerStore? linkedPlayers;

  /// A rename changes the file's name, preserving all PGN bytes and tags.
  /// The original revision and operation id survive an uncertain result.
  _StudyMove? _rename;
  bool get canRetryRename => _rename != null;

  /// Whether the rename waiting for a retry is of [from] to [to].
  bool renames(ChapterRef from, ChapterRef to) =>
      _rename?.from == from && _rename?.to == to;

  /// [study] renamed to [to], unless Players links to it.
  Future<StudyResult> rename(ChapterRef study, ChapterRef to) async {
    final linkProblem = await _linked(study, doing: 'renaming');
    if (linkProblem != null) return StudyProblem(linkProblem);
    await followPending();
    return _changingBoth(
      study.path,
      to.path,
      () => _withRevision(study, (revision) async {
        final token = Object();
        if (_session.source == study &&
            !_saver.beginExternal(token, revision)) {
          return studyChangedOnDisk;
        }
        _rename = _accepted(
          'Rename study',
          study,
          to,
          token: token,
          expected: revision,
        );
        return _finishRename();
      }),
    );
  }

  /// The move of [from] to [to] under one operation id, accepted as owed
  /// until it is known what became of it.
  _StudyMove _accepted(
    String label,
    ChapterRef from,
    ChapterRef to, {
    required Object token,
    required Revision expected,
  }) {
    final id = newOperationId();
    final pending = pendingWrites ?? PendingWrites();
    Future<store.MoveResult> work() =>
        _store.move(from, to, expected: expected, operationId: id);
    final obligation = pending.accept<store.MoveResult>(
      resource: _resource,
      label: label,
      work: work,
      // One the store recorded is finished by recovery, so exit does not ask
      // about it.
      problem: (result) =>
          result is store.IoFailure && result is! store.Unfinished
          ? result.detail
          : null,
    );
    return _StudyMove(
      from,
      to,
      token,
      obligation,
      () => pending.track(_resource, work(), label: label),
    );
  }

  /// Why [study] cannot be moved from its path — players or groups in
  /// Players name it there — or null when nothing does. [doing] is
  /// the change being asked for, for the sentence.
  Future<String?> _linked(ChapterRef study, {required String doing}) async {
    final source = linkedPlayers;
    if (source == null) return null;
    try {
      final data = await source.read();
      if (data.warnings.isNotEmpty) {
        return 'The player directory needs attention before $doing a linked study.';
      }
      final names = [
        for (final player in data.players)
          if (p.equals(player.text('prep_file'), study.path) ||
              player.studies.any((link) => p.equals(link.path, study.path)))
            player.name,
        for (final group in data.groups)
          if (group.study == study.path) group.name,
      ];
      return names.isEmpty
          ? null
          : 'This study is linked to ${names.join(', ')} in Players. Update its links before $doing it.';
    } on Object catch (error) {
      log.w('check study links', error);
      return 'Could not check study links. Retry when the player directory is readable.';
    }
  }

  Future<StudyResult> retryRename() async {
    final move = _rename;
    if (move == null) return const StudyDone();
    return _changingBoth(
      move.from.path,
      move.to.path,
      () async => _session.source == move.from
          ? await _saver.holdStill(
                  (_) => _finishRename(),
                  continuing: move.token,
                ) ??
                studyChangedOnDisk
          : _finishRename(),
    );
  }

  Future<StudyResult> _finishRename() async {
    final move = _rename!;
    final result = await move.run();
    if (result is! store.IoFailure) _rename = null;
    switch (result) {
      case store.Moved():
        if (_session.source == move.from) _session.relocated(move.to);
        _saver.resolveExternalMove(move.token);
        return const StudyDone();
      case store.Collision():
        _saver.resolveExternalMove(move.token);
        return const StudyProblem('A study with that name already exists.');
      case store.Conflict():
        _saver.resolveExternalMove(
          move.token,
          failure: studyChangedOnDisk.sentence,
        );
        return studyChangedOnDisk;
      case store.IoFailure(:final detail):
        // Edits wait until the study follows its rename: recovery may move
        // the file at any access, recorded or not.
        _saver.resolveExternalMove(
          move.token,
          failure: detail,
          uncertain: true,
        );
        return StudyProblem(unconfirmed('Rename was not confirmed', detail));
    }
  }

  _StudyMove? _restore;
  bool get canRetryRestore => _restore != null;
  Future<StudyResult> restore(DeletedChapter deleted, {String? name}) async {
    final wanted = name ?? deleted.name;
    if (nameProblem(wanted) case final wrong?) return StudyProblem(wrong);
    if (!p.equals(deleted.folder, _root) ||
        !p.equals(p.dirname(deleted.path), p.join(_root, recoveryFolder))) {
      return const StudyProblem(
        'That deleted study is outside the studies folder.',
      );
    }
    final from = ChapterRef.at(deleted.path);
    final to = ChapterRef.at(p.join(_root, '$wanted.pgn'));
    if (_restore case final existing?) {
      if (existing.from != from || existing.to != to) {
        return const StudyProblem('Retry the pending study save first.');
      }
      return retryRestore();
    }
    return _changingBoth(from.path, to.path, () async {
      final read = await _store.open(from);
      if (read is! store.Opened) {
        return const StudyProblem(
          'That deleted study could not be read. Refresh and try again.',
        );
      }
      if (read.readOnly case final reason?) return StudyProblem(reason);
      _restore = _accepted(
        'Restore study',
        from,
        to,
        token: Object(),
        expected: read.revision,
      );
      return _finishRestore();
    });
  }

  Future<StudyResult> retryRestore() async {
    final move = _restore;
    if (move == null) return const StudyDone();
    return _changingBoth(move.from.path, move.to.path, _finishRestore);
  }

  Future<StudyResult> _finishRestore() async {
    final move = _restore!;
    final result = await move.run();
    if (result is! store.IoFailure) _restore = null;
    return switch (result) {
      store.Moved() => const StudyDone(),
      store.Collision() => const StudyProblem(
        'A study with that name already exists. Use Restore as to choose another name.',
      ),
      store.Conflict() => const StudyProblem(
        'The deleted study changed. Refresh and try again.',
      ),
      store.IoFailure(:final detail) => StudyProblem(
        unconfirmed('Restore was not confirmed', detail),
      ),
    };
  }

  /// Recoverable: the file goes to the recovery folder through the store,
  /// which is where a deleted chapter goes too. A study Players
  /// links to stays, as it does for a rename.
  Future<StudyResult> delete(ChapterRef study) async {
    final linkProblem = await _linked(study, doing: 'deleting');
    if (linkProblem != null) return StudyProblem(linkProblem);
    await followPending();
    return changing(
      study.path,
      () => _withRevision(study, (revision) async {
        final id = newOperationId();
        final deleted = await _store.delete(
          study,
          expected: revision,
          operationId: id,
        );
        switch (deleted) {
          case store.Deleted():
            if (_session.source == study) _session.closed();
            return const StudyDone();
          case store.Conflict():
            return const StudyProblem(
              'That study changed on disk while it was open. Reload it, '
              'then try again.',
            );
          case store.IoFailure(:final detail):
            if (deleted is store.Unfinished && _session.source == study) {
              _owe((study: study, id: id, expected: revision));
            }
            return StudyProblem('Could not delete the study: $detail');
        }
      }),
    );
  }

  /// The delete of the open study still to be carried out, and the follow of
  /// it that is running; see [followPending].
  _OwedDelete? _owed;
  Future<bool>? _following;

  void _owe(_OwedDelete owed) {
    _owed = owed;
    _saver.owesMove(followPending);
  }

  void _settle(_OwedDelete owed) {
    if (_owed != owed) return;
    _owed = null;
    _saver.owesMove(null);
  }

  /// Lets the open study go once recovery has carried out its unfinished
  /// delete. Whether its file is gone by that delete, so that a save which
  /// finds it gone has met no conflict; false when none is owed or the file is
  /// still there, and saves go on going to it. Asked by such a save
  /// ([DocumentSaver.owesMove]), after the folder is listed and before the
  /// next rename or delete.
  ///
  /// The store is asked again under the delete's own id only once the file is
  /// gone, which it answers from its receipt: nothing here retries the disk. A
  /// study with words typed after the delete stays up with them, for Save a
  /// copy.
  Future<bool> followPending() {
    final owed = _owed;
    if (owed == null) return Future.value(false);
    return _following ??= _follow(owed)
        .onError<Object>((error, _) {
          log.w('follow the unfinished delete of ${owed.study.path}', error);
          return false;
        })
        .whenComplete(() => _following = null);
  }

  Future<bool> _follow(_OwedDelete owed) async {
    final study = owed.study;
    // The user may come back to the study before recovery is done.
    if (_session.source != study) return false;
    if (await _store.open(study) is! store.Absent) return false;
    final deleted = await _store.delete(
      study,
      expected: owed.expected,
      operationId: owed.id,
    );
    switch (deleted) {
      case store.Deleted():
        _settle(owed);
        if (_session.source != study || !_saver.settled) return false;
        _session.closed();
        return true;
      case store.Conflict():
        // Not this delete's doing: somebody else took the file.
        _settle(owed);
        return false;
      case store.IoFailure():
        // Gone from its name and still recorded: on its way.
        return _session.source == study;
    }
  }

  Future<StudyResult> _changingBoth(
    String from,
    String to,
    Future<StudyResult> Function() work,
  ) => changing(from, () => changing(to, work));

  /// Runs [work] with opening [path] held off until it is over. Another
  /// command already changing that file is a refusal, not a wait.
  Future<StudyResult> changing(
    String path,
    Future<StudyResult> Function() work,
  ) async {
    try {
      return await _session.access.changing(path, work);
    } on StateError catch (error) {
      log.w('change $path', error);
      return const StudyProblem('Another change is still running.');
    }
  }

  /// Runs [write] against the revision [study] has now.
  ///
  /// The study open in the workspace is held still by its saver until
  /// [write] is over, so an autosave cannot land between the revision and
  /// the write that expects it. Any other is read from disk, which is also
  /// the check that it is still there.
  Future<StudyResult> _withRevision(
    ChapterRef study,
    Future<StudyResult> Function(Revision revision) write,
  ) async {
    if (_session.source == study) return _held(write);
    switch (await _store.open(study)) {
      case store.Opened(:final revision):
        // The user may have opened the study while it was being read, and
        // from here on its writes belong behind the saver's hold.
        if (_session.source == study) return _held(write);
        return write(revision);
      case store.Absent():
        return studyChangedOnDisk;
      case store.Unreadable(:final detail):
        log.w('read ${study.path} before changing it', detail);
        return studyChangedOnDisk;
    }
  }

  /// Runs [write] with the open study held still by its saver. When the
  /// saver cannot hold it — nothing is open by the time its draft is
  /// written, or another change holds it — the answer is the one for a
  /// study gone from disk: the list is read again and the user tries again.
  Future<StudyResult> _held(
    Future<StudyResult> Function(Revision revision) write,
  ) async => await _saver.holdStill(write) ?? studyChangedOnDisk;
}

/// A delete the store recorded: known to it by [id], and the file by the
/// version it had.
typedef _OwedDelete = ({ChapterRef study, String id, Revision expected});

/// A rename or a restore, kept until it is known what became of it.
final class _StudyMove {
  const _StudyMove(this.from, this.to, this.token, this._pending, this._again);
  final Object token;
  final ChapterRef from, to;
  final PendingObligation<store.MoveResult> _pending;

  /// The same move under the same operation id, waited for at exit but not
  /// asked about.
  final Future<store.MoveResult> Function() _again;

  /// Asks for the move, or asks again. One the store recorded left the
  /// obligations when it answered Unfinished; asking again under its id
  /// follows it to where recovery carried it, and a refusal while it is still
  /// owed stays unasked at exit.
  Future<store.MoveResult> run() =>
      _pending.committed ? _again() : _pending.run();
}
