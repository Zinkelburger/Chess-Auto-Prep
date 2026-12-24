/// What the studies panel shows and what the studies' commands answer.
///
/// These are values, so they live apart from the owner that produces them and
/// a widget can be written against them alone.
library;

import '../../storage/chapter_files.dart';

/// What the studies panel is showing.
sealed class StudiesState {
  const StudiesState();
}

/// The folder is being read for the first time.
final class StudiesLoading extends StudiesState {
  const StudiesLoading();
}

final class StudiesLoaded extends StudiesState {
  const StudiesLoaded(this.studies);

  /// In name order. Empty means the folder holds no studies, which is
  /// different from not having been able to read it.
  final List<ChapterRef> studies;
}

/// The folder is there but could not be read. The panel says so and offers
/// to try again; it never shows an empty list instead.
final class StudiesLoadFailed extends StudiesState {
  const StudiesLoadFailed();
}

/// What became of a change to the studies folder.
sealed class StudyResult {
  const StudyResult();
}

/// It happened. [opened] is the study the change produced, when it produced
/// one, so the panel can open it at once; [chapter] its first new chapter,
/// when chapters were added.
final class StudyDone extends StudyResult {
  const StudyDone({this.opened, this.chapter});

  final ChapterRef? opened;
  final int? chapter;
}

/// It did not happen. [sentence] is plain English for the screen; the owner
/// has already put the same thing in the log with the action it belongs to.
final class StudyProblem extends StudyResult {
  const StudyProblem(this.sentence, {this.retry});

  final String sentence;

  /// The write that did not land, tried again: offered beside [sentence]
  /// wherever that is shown. Null when there is nothing to try again.
  final Future<StudyResult> Function()? retry;
}

/// A study of that name is already there. Making a study under a free name
/// goes on to the next name when it gets this.
final class StudyNameTaken extends StudyProblem {
  const StudyNameTaken(super.sentence);
}

/// The answer when a study is not as it was read: gone, or changed since.
const studyChangedOnDisk = StudyProblem(
  'That study changed on disk. The list has been refreshed; try again.',
);

/// The sentence for a write the disk did not confirm, [what] with the
/// store's own [detail], which may or may not end in a stop.
String unconfirmed(String what, String detail) =>
    '$what: ${detail.replaceFirst(RegExp(r'\.$'), '')}. Retry save to finish.';
