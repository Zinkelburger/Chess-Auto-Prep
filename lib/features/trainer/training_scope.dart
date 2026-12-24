import '../../chess/training/training_line.dart';
import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/document_ref.dart';
import '../../storage/pgn_document_store.dart';

/// One chapter's lines, under the chapter they come from, with the version
/// of its file they were worked out from: the saved one for the chapter on
/// the board, whose lines may include edits not written yet.
typedef ChapterLines = ({
  ChapterRef ref,
  List<TrainingLine> lines,
  Revision? revision,
});

/// Reads the chapters of a repertoire, or of a book, for training them
/// together.
///
/// A proposed chapter is left out, being nobody's repertoire yet, and so is
/// one that cannot be read, which is logged: one bad file does not stop the
/// rest being trained.
final class ScopeReader {
  const ScopeReader({required this._files, required this._documents});

  final ChapterFiles _files;
  final PgnDocumentStore _documents;

  /// The lines of [refs], which are chapters of the one file at [path], and
  /// the version they were read from. While the file is still at [known]
  /// nothing is worked out again and [chapters] is null; null when it cannot
  /// be read.
  Future<({Revision revision, List<ChapterLines>? chapters})?> linesAt(
    String path,
    List<ChapterRef> refs, {
    Revision? known,
  }) async {
    final read = await _documents.open(DocumentRef(path));
    if (read is! Opened) return null;
    if (read.revision == known) {
      return (revision: read.revision, chapters: null);
    }
    return (
      revision: read.revision,
      chapters: await _read([
        for (final ref in refs)
          if (!ref.heading.draft) ref,
      ]),
    );
  }

  /// Every line of the study at [ref], whichever of its chapters they are in,
  /// and the version they were read from; null when it cannot be read.
  Future<ChapterLines?> study(ChapterRef ref) async {
    final read = await _documents.open(DocumentRef(ref.path));
    if (read is! Opened) return null;
    final lines = await readTrainingLines(
      name: ref.fileName,
      text: read.text,
      sections: null,
      source: ref.path,
    );
    return (ref: ref, revision: read.revision, lines: lines.single);
  }

  /// Every chapter of every repertoire that [wanted] takes, in the folders'
  /// order, with [open] taken as it is on the board; or why the repertoire
  /// list could not be read, which is not the same as an empty book. A file
  /// still at the version [known] has is not worked out again.
  Future<({List<ChapterLines> chapters, String? problem})> chaptersWhere(
    bool Function(ChapterRef ref) wanted,
    ChapterLines? open, {
    List<ChapterLines> known = const [],
  }) async {
    final listing = await _files.list();
    if (listing is RepertoiresUnreadable) {
      log.w('list repertoires for training', listing.detail);
      return (
        chapters: const <ChapterLines>[],
        problem: 'Could not read the repertoire list: ${listing.detail}',
      );
    }
    if (listing is! Repertoires) {
      return (chapters: const <ChapterLines>[], problem: null);
    }
    final chapters = await _read(
      [
        for (final folder in listing.folders)
          for (final ref in folder.chapters)
            if (wanted(ref)) ref,
      ],
      open: open,
      known: known,
    );
    return (chapters: chapters, problem: null);
  }

  Future<List<ChapterLines>> _read(
    List<ChapterRef> refs, {
    ChapterLines? open,
    List<ChapterLines> known = const [],
  }) async {
    // A file of several chapters is read once for all of them.
    final wanted = <String, List<ChapterRef>>{};
    for (final ref in refs) {
      if (ref != open?.ref && !ref.heading.draft) {
        (wanted[ref.path] ??= []).add(ref);
      }
    }
    final files = <String, Future<Map<ChapterRef, ChapterLines>?>>{};
    return [
      for (final ref in refs)
        if (ref == open?.ref)
          open!
        else if (wanted[ref.path] case final chapters?)
          ?(await (files[ref.path] ??= _file(chapters, known)))?[ref],
    ];
  }

  /// The lines of [refs], chapters of one file; null when it cannot be read.
  Future<Map<ChapterRef, ChapterLines>?> _file(
    List<ChapterRef> refs,
    List<ChapterLines> known,
  ) async {
    final ref = refs.first;
    switch (await _documents.open(ref)) {
      case Opened(:final text, :final revision):
        final before = {
          for (final chapter in known)
            if (refs.contains(chapter.ref) &&
                chapter.revision == revision &&
                chapter.revision?.nativeIdentity == revision.nativeIdentity)
              chapter.ref: chapter,
        };
        if (before.length == refs.length) return before;
        final lines = await readTrainingLines(
          name: ref.fileName,
          text: text,
          sections: [for (final ref in refs) ref.section],
          source: ref.path,
        );
        return {
          for (final (at, ref) in refs.indexed)
            ref: (ref: ref, revision: revision, lines: lines[at]),
        };
      case Absent():
        return null;
      case Unreadable(:final detail):
        log.w('read ${ref.path} to train its repertoire', detail);
        return null;
    }
  }
}
