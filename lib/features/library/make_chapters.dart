import 'package:flutter/material.dart';

import '../../storage/chapter_files.dart';
import '../../ui/check_row.dart';
import '../../ui/form_dialog.dart';
import '../../ui/move_notation.dart';
import '../../ui/status_bar.dart';
import '../../ui/theme.dart';
import 'library.dart';
import 'library_messages.dart';
import 'library_state.dart';
import 'new_chapter_dialog.dart';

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
  final wanted = await showDialog<List<NewChapter>>(
    context: context,
    builder: (context) => _MakeDialog(
      chapter: chapter.name,
      options: [
        for (final option in options)
          (
            move: option,
            chapter: (
              name: chapterNameFrom(moves, [...moves, option.san]),
              rootMoves: [...moves, option.san],
            ),
          ),
      ],
    ),
  );
  if (wanted == null || !context.mounted) return;
  final say = StatusScope.of(context);
  final result = await library.createChapters(into, wanted, inside: chapter);
  if (result is LibraryAdded) return;
  say(
    libraryMessage(
          result,
          thing: 'chapter',
          name: wanted.first.name,
          failed: 'Could not create every chapter.',
        ) ??
        'Could not create every chapter.',
  );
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
              detail: '${(row.move.share * 100).round()}%',
              onChanged: (on) => _tick(at, on: on),
            ),
        ],
      ),
    ),
  );
}
