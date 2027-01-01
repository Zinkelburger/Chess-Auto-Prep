import 'package:path/path.dart' as p;

import 'chapter_files.dart';

/// A chapter and the chapters inside it.
///
/// A chapter's own chapters are the files of the folder beside it that has its
/// name: `Cozio.pgn` holds `Cozio/4. d4.pgn`, and that one
/// `Cozio/4. d4/5. c3.pgn`. So the tree is what is on the disk, to any depth,
/// and nothing else has to be kept for it. A chapter in a folder no chapter
/// has the name of is listed in the nearest one that is there, or in the
/// repertoire itself.
final class ChapterNode {
  ChapterNode._(this.ref, this.parent);

  final ChapterRef ref;

  /// The chapter it is in; null at the top of the repertoire.
  final ChapterNode? parent;

  /// The chapters in it, in the order of the list.
  final List<ChapterNode> children = [];

  /// How many chapters it is in.
  int get depth => parent == null ? 0 : parent!.depth + 1;

  /// It and every chapter below it, as the list shows them.
  Iterable<ChapterNode> get all sync* {
    yield this;
    for (final child in children) {
      yield* child.all;
    }
  }

  bool isIn(ChapterNode other) =>
      parent != null && (identical(parent, other) || parent!.isIn(other));
}

/// The chapters of one repertoire as they stand in each other.
final class ChapterTree {
  ChapterTree._(this.roots, this._nodes);

  /// The tree of [listed], the chapters of the repertoire at [folder], each
  /// level in the order they are listed.
  factory ChapterTree.of(String folder, Iterable<ChapterRef> listed) {
    final refs = {for (final ref in listed) chapterFolder(ref): ref};
    final nodes = <ChapterRef, ChapterNode>{};
    ChapterNode nodeOf(ChapterRef ref) => nodes[ref] ??= ChapterNode._(ref, () {
      var at = p.dirname(ref.path);
      while (at != folder && p.isWithin(folder, at)) {
        final holder = refs[at];
        if (holder != null && holder != ref) return nodeOf(holder);
        at = p.dirname(at);
      }
      return null;
    }());
    final roots = <ChapterNode>[];
    for (final ref in listed) {
      final node = nodeOf(ref);
      (node.parent?.children ?? roots).add(node);
    }
    return ChapterTree._(roots, nodes);
  }

  /// The chapters that are in no other.
  final List<ChapterNode> roots;
  final Map<ChapterRef, ChapterNode> _nodes;

  ChapterNode? operator [](ChapterRef ref) => _nodes[ref];

  /// Every chapter, each followed by the ones in it.
  Iterable<ChapterNode> get all sync* {
    for (final root in roots) {
      yield* root.all;
    }
  }

  /// Whether any chapter is in another.
  bool get nests => roots.length != _nodes.length;

  /// The chapters on the level of [ref], it included.
  List<ChapterNode> beside(ChapterRef ref) =>
      _nodes[ref]?.parent?.children ?? roots;
}

/// The folder the chapters in [ref] are kept in, there or not: the one beside
/// its file with the file's name and, for a chapter of a course file, the one
/// in that with the chapter's.
String chapterFolder(ChapterRef ref) {
  final beside = p.withoutExtension(ref.path);
  final section = ref.section;
  return section == null ? beside : p.join(beside, _folderName(section));
}

/// A `[ChapterName]` as a folder can be called: what no file name may hold
/// becomes `_`.
String _folderName(String section) {
  final safe = section
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
      .replaceFirst(RegExp(r'^[. ]+'), '')
      .replaceFirst(RegExp(r'[. ]+$'), '');
  final short = String.fromCharCodes(safe.runes.take(60)).trimRight();
  return short.isEmpty ? '_' : short;
}
