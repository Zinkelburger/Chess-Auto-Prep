import 'package:path/path.dart' as p;

import '../../storage/chapter_files.dart';
import '../../storage/chapter_tree.dart';
import '../../storage/document_ref.dart';
import '../../storage/training_records.dart' show RepointResult;
import 'file_changes.dart';
import 'library_state.dart';

/// Where the chapters of the repertoires stand: in which order, and in which
/// other chapter.
///
/// A chapter's file and the folder of the chapters in it ([chapterFolder]) go
/// together: what renames or moves the one does it to the other.
final class ChapterPlaces {
  ChapterPlaces({
    required this._files,
    required this._changes,
    required this._repertoires,
  });

  final ChapterFiles _files;
  final FileChanges _changes;
  final List<RepertoireFolder> Function() _repertoires;

  /// Whether the chapters of [folder] can be put in an order: a repertoire
  /// that is one file has them in the order the file does.
  static bool ordered(RepertoireFolder folder) =>
      folder.chapters.length > 1 &&
      !folder.chapters.any((chapter) => chapter.path == folder.path);

  /// Gives [added], about to be written into the repertoire [into], its place
  /// below the chapters it will stand with. [folder] is where that repertoire
  /// is kept by now. An order that cannot be kept, which is logged, only lists
  /// it by its name.
  Future<void> listBelow(
    RepertoireFolder into,
    String folder,
    List<ChapterRef> added,
  ) async {
    final chapters = [
      for (final listed in _repertoires())
        if (listed.path == into.path) ...listed.chapters,
    ];
    await _files.arrange(folder, [
      for (final ref in chapters.isEmpty ? into.chapters : chapters)
        // A repertoire that was one file has just moved into its folder.
        if (ref.path == into.path)
          ref.inFile(p.join(folder, p.basename(ref.path)))
        else
          ref,
      // One whose name is taken keeps its place.
      for (final ref in added)
        if (!chapters.contains(ref)) ref,
    ]);
  }

  /// Gives [to], which [from] is about to be called, the place [from] has,
  /// and the chapters in it theirs.
  Future<void> listInPlace(ChapterRef from, ChapterRef to) async {
    for (final folder in _repertoires()) {
      if (!ordered(folder) || !folder.chapters.contains(from)) continue;
      if (folder.chapters.contains(to)) return;
      await _files.arrange(folder.path, [
        for (final ref in folder.chapters) ...[
          ref,
          if (ref == from)
            to
          // A course file renamed takes all its chapters along.
          else if (from.section == null && ref.path == from.path)
            ref.inFile(to.path)
          else if (p.isWithin(chapterFolder(from), ref.path))
            _under(ref, from, to),
        ],
      ]);
    }
  }

  /// [ref], a chapter in [from], once [from] is [to].
  static ChapterRef _under(ChapterRef ref, ChapterRef from, ChapterRef to) =>
      ref.inFile(
        p.join(
          chapterFolder(to),
          p.relative(ref.path, from: chapterFolder(from)),
        ),
      );

  /// The chapters in [ref], at every depth, as the lists show them: what is in
  /// another chapter of its file, or in a repertoire beside it that has its
  /// name, is not in it.
  List<ChapterRef> inside(ChapterRef ref) {
    for (final folder in _repertoires()) {
      if (ChapterTree.of(folder.path, folder.chapters)[ref] case final node?) {
        return [for (final each in node.all.skip(1)) each.ref];
      }
    }
    return const [];
  }

  /// The chapters of [ref]'s repertoire kept under [chapterFolder]: with a
  /// course file, those of all its chapters.
  List<ChapterRef> _keptUnder(ChapterRef ref) => [
    for (final folder in _repertoires())
      if (folder.chapters.contains(ref))
        for (final chapter in folder.chapters)
          if (p.isWithin(chapterFolder(ref), chapter.path)) chapter,
  ];

  /// [ref] and the chapters in it as they would be called with its file at
  /// [path].
  List<ChapterRef> moved(ChapterRef ref, String path) => [
    ref.inFile(path),
    for (final chapter in inside(ref)) _under(chapter, ref, ref.inFile(path)),
  ];

  /// The chapter file at [ref] renamed or moved to [to], with the chapters in
  /// it. A folder that cannot follow puts the file back, so that the two are
  /// never left apart.
  Future<LibraryResult> relocate(ChapterRef ref, DocumentRef to) async {
    final held = _keptUnder(ref);
    final moved = await _changes.move(ref, to);
    if (moved is! LibraryDone || held.isEmpty) return moved;
    final followed = await _follow(
      held,
      chapterFolder(ref.wholeFile),
      chapterFolder(ChapterRef.at(to.path)),
    );
    switch (followed) {
      case LibraryDone(:final training):
        return LibraryDone(training: foldedRepoint([moved.training, training]));
      case LibraryUnfinished():
        return followed;
      default:
        final back = await _changes.move(
          ChapterRef.at(to.path),
          DocumentRef(ref.path),
        );
        if (back is! LibraryDone) reportLibraryResult('put back $ref', back);
        return followed;
    }
  }

  /// The chapters [held] in the folder [from] to the folder [to]: the folder
  /// whole, or one by one into one that is there with no chapter in it, as the
  /// recovery copies of deleted chapters leave it. One that cannot go puts the
  /// others back.
  Future<LibraryResult> _follow(
    List<ChapterRef> held,
    String from,
    String to,
  ) async {
    final whole = await _changes.renameFolder(from, to);
    if (whole is! LibraryNameTaken ||
        _repertoires().any(
          (folder) => folder.chapters.any((ref) => p.isWithin(to, ref.path)),
        )) {
      return whole;
    }
    final gone = <({String from, String to})>[];
    final training = <RepointResult>[];
    for (final path in {for (final ref in held) ref.path}) {
      final target = p.join(to, p.relative(path, from: from));
      final moved = await _changes.move(
        ChapterRef.at(path),
        DocumentRef(target),
      );
      if (moved is LibraryDone) {
        gone.add((from: path, to: target));
        training.add(moved.training);
        continue;
      }
      if (moved is LibraryUnfinished) return moved;
      for (final (:from, :to) in gone.reversed) {
        final back = await _changes.move(ChapterRef.at(to), DocumentRef(from));
        if (back is! LibraryDone) reportLibraryResult('put back $from', back);
      }
      return moved;
    }
    return LibraryDone(training: foldedRepoint(training));
  }

  /// The folder of the chapters in [from], a chapter of a course file, after
  /// it was renamed to [to].
  Future<LibraryResult> followSection(
    LibraryResult renamed,
    ChapterRef from,
    ChapterRef to,
  ) async {
    final held = _keptUnder(from);
    if (renamed is! LibraryDone || held.isEmpty) return renamed;
    final (old, now) = (chapterFolder(from), chapterFolder(to));
    return old == now ? renamed : await _follow(held, old, now);
  }

  /// Puts [chapter] of [folder] into [inside], or at the top of the
  /// repertoire, just before or [after] the chapter [beside] there, or last.
  /// The chapters in it go with it.
  Future<LibraryResult> place(
    RepertoireFolder folder,
    ChapterRef chapter, {
    required ChapterRef? inside,
    required bool shared,
    ChapterRef? beside,
    bool after = true,
  }) async {
    final tree = ChapterTree.of(folder.path, folder.chapters);
    final node = tree[chapter];
    final holder = inside == null ? null : tree[inside];
    if (node == null || (inside != null && holder == null)) {
      return const LibraryStale();
    }
    if (holder != null && (identical(holder, node) || holder.isIn(node))) {
      return const LibraryRefused('a chapter cannot go into itself');
    }
    final stays = identical(node.parent, holder);
    if (!stays && shared) {
      return const LibraryRefused(
        'a chapter of a course file stays in its file',
      );
    }
    final to = stays
        ? chapter.path
        : p.join(
            inside == null ? folder.path : chapterFolder(inside),
            p.basename(chapter.path),
          );
    final going = {for (final each in node.all) each.ref};
    final arrived = moved(chapter, to);
    final rest = [
      for (final ref in folder.chapters)
        if (!going.contains(ref)) ref,
    ];
    final at = beside == null ? -1 : rest.indexOf(beside);
    rest.insertAll(
      at < 0
          ? rest.length
          : after
          ? at + 1
          : at,
      arrived,
    );
    if (!await _files.arrange(folder.path, rest)) {
      if (stays) return const LibraryFailure('the order could not be written');
    }
    if (stays) return const LibraryDone();
    final result = await relocate(chapter, DocumentRef(to));
    // Refused, it is where it was, and so is its place in the list.
    if (result is! LibraryDone && result is! LibraryUnfinished) {
      await _files.arrange(folder.path, folder.chapters);
    }
    return result;
  }
}
