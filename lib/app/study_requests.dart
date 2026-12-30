part of 'workspace_requests.dart';

/// The requests that add chapters to a study without leaving the mode they
/// are asked from.
///
/// A complete part of [WorkspaceRequests], whose status bar they say what
/// came of it in.
final class StudyRequests {
  StudyRequests._(this._requests);

  final WorkspaceRequests _requests;

  /// [drafts] into a study the user picks — one of theirs, or a new one —
  /// from whatever mode they are in, which stays up: the bar says where
  /// they went, with `Open study` to go there.
  Future<RequestResult> add(List<ChapterDraft> drafts) async {
    final studies = _requests._studies;
    if (drafts.isEmpty || _requests._disposed) return const RequestDropped();
    await studies.refresh();
    if (_requests._disposed) return const RequestDropped();
    final pick = await _requests._input.studyFor(
      studies: studies.studies,
      chapter: drafts.length == 1 ? drafts.single.name : null,
      count: drafts.length,
    );
    if (_requests._disposed || pick == null) return const RequestDropped();
    final named = drafts.length == 1
        ? [drafts.single.named(pick.name)]
        : drafts;
    return _added(await studies.addChapters(pick.into, named), named.length);
  }

  RequestResult _added(StudyResult result, int count) {
    if (_requests._disposed) return const RequestDropped();
    switch (result) {
      case StudyDone(opened: final study?, :final chapter):
        _requests.status.say(
          count == 1
              ? 'Added a chapter to ${study.name}.'
              : 'Added $count chapters to ${study.name}.',
          action: (
            label: 'Open study',
            onPressed: () =>
                unawaited(_requests.openStudy(study, chapter: chapter ?? 0)),
          ),
          problem: false,
        );
        return const RequestDone();
      case StudyDone():
        return const RequestDropped();
      case final StudyProblem problem:
        _requests.status.say(
          problem.sentence,
          action: retryAction(problem, (result) => _added(result, count)),
        );
        return RequestRefused(problem.sentence);
    }
  }
}
