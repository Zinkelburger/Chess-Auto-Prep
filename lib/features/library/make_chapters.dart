import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../chess/pgn/chapter_heading.dart';
import '../../storage/chapter_files.dart';
import '../../storage/chapter_tree.dart' show chapterFolder;
import '../../ui/check_row.dart';
import '../../ui/file_names.dart' show nameProblem;
import '../../ui/form_dialog.dart';
import '../../ui/move_notation.dart';
import '../../ui/status_bar.dart';
import '../../ui/theme.dart';
import '../../workspace/book/replies.dart' show percentOf;
import 'chapter_start.dart' show movesPast, spacedNumbers;
import 'library.dart';
import 'library_messages.dart';
import 'library_state.dart';
import 'new_chapter_dialog.dart' show NewChapter;

/// A move that could have a chapter of its own.
final class ChapterMove {
  const ChapterMove({
    required this.san,
    required this.share,
    required this.likely,
  });

  final String san;

  /// How often it is played at the position.
  final double share;

  /// Whether it is common enough to be ticked from the start.
  final bool likely;
}

/// Makes a chapter inside [chapter] of each of [options] the user leaves
/// ticked, starting after [moves], the moves to the board's position, and that
/// one. The chapter on the board stays there.
Future<void> makeChapters(
  BuildContext context,
  Library library,
  RepertoireFolder into,
  ChapterRef chapter, {
  required List<String> moves,
  required List<ChapterMove> options,
}) async {
  final names = _Names.beside(library, into, chapter);
  final offered = [
    for (final option in options)
      (move: option, chapter: names.after(moves, option.san)),
  ];
  final wanted = await showDialog<List<NewChapter>>(
    context: context,
    builder: (context) => _MakeDialog(chapter: chapter.name, options: offered),
  );
  if (wanted == null || !context.mounted) return;
  final say = StatusScope.of(context);
  final result = await library.createChapters(into, wanted, inside: chapter);
  if (result is LibraryAdded) return;
  const failed = 'Could not create every chapter.';
  // Of several, the answer does not say which name was taken.
  final message = result is LibraryNameTaken && wanted.length > 1
      ? failed
      : libraryMessage(
          result,
          thing: 'chapter',
          name: wanted.first.name,
          failed: failed,
        );
  say(message ?? failed);
}

/// What the new chapters are called: each after its move, `4. d4`, or after as
/// many moves before it as no other chapter there is called, `3... Nf6 4. d4`.
final class _Names {
  _Names._(this._taken);

  /// Beside the chapters in [chapter] now.
  factory _Names.beside(
    Library library,
    RepertoireFolder into,
    ChapterRef chapter,
  ) {
    final folder = chapterFolder(chapter);
    return _Names._({
      for (final listed in library.repertoires)
        if (listed.path == into.path)
          for (final ref in listed.chapters)
            if (p.dirname(ref.path) == folder)
              _key(p.basenameWithoutExtension(ref.path)): ref.heading,
    });
  }

  /// Where each chapter starts, by its name as a disk that does not tell
  /// `Bxc3` from `bxc3` has it.
  final Map<String, ChapterHeading> _taken;

  static String _key(String name) => name.toLowerCase();

  NewChapter after(List<String> moves, String san) {
    final root = [...moves, san];
    final heading = ChapterHeading(rootMoves: root);
    String named(int from) =>
        spacedNumbers(movesPast(root.sublist(0, from), root));
    final shortest = named(moves.length);
    var name = shortest;
    for (var from = moves.length; from >= 0; from--) {
      name = named(from);
      final there = _taken[_key(name)];
      // The very chapter, made meanwhile: not to be made again.
      if (there == null || there == heading) break;
    }
    if (nameProblem(name) != null) name = shortest;
    _taken[_key(name)] = heading;
    return (name: name, rootMoves: root);
  }
}

class _MakeDialog extends StatefulWidget {
  const _MakeDialog({required this.chapter, required this.options});

  final String chapter;
  final List<({ChapterMove move, NewChapter chapter})> options;

  @override
  State<_MakeDialog> createState() => _MakeDialogState();
}

class _MakeDialogState extends State<_MakeDialog> {
  late final _ticked = {
    for (final (at, row) in widget.options.indexed)
      if (row.move.likely) at,
  };

  void _tick(int at, {required bool on}) =>
      setState(() => on ? _ticked.add(at) : _ticked.remove(at));

  @override
  Widget build(BuildContext context) => FormDialog(
    title: 'Make chapters',
    confirm: switch (_ticked.length) {
      1 => 'Create 1 chapter',
      final chapters => 'Create $chapters chapters',
    },
    onConfirm: _ticked.isEmpty
        ? null
        : () => Navigator.of(context).pop([
            for (final (at, row) in widget.options.indexed)
              if (_ticked.contains(at)) row.chapter,
          ]),
    body: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Each move ticked becomes a chapter in ${widget.chapter}. '
            'Beside it is how often it is played.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: Space.s),
          for (final (at, row) in widget.options.indexed)
            CheckRow(
              label: displaySan(context, row.chapter.name),
              value: _ticked.contains(at),
              detail: percentOf(row.move.share),
              onChanged: (on) => _tick(at, on: on),
            ),
        ],
      ),
    ),
  );
}
