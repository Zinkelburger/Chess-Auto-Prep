import 'package:flutter/material.dart';

import '../../ui/app_icons.dart';
import '../../ui/move_notation.dart';
import '../../ui/theme.dart';
import 'book_moves.dart';

/// The mark on a move the player's own book plays, in any table of moves: a
/// quiet tick, the same everywhere. Resting on it says which chapters play
/// the move and what they say about it.
class BookMark extends StatelessWidget {
  const BookMark(this.move, {super.key});

  final BookMove move;

  /// Chapters named before the rest are only counted, and the length a note
  /// is cut at: the chapter has the whole of it.
  static const _named = 3;
  static const _noteLength = 120;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: displaySan(context, tip),
    constraints: const BoxConstraints(maxWidth: tooltipMaxWidth),
    child: SizedBox(
      width: IconSize.menu,
      height: replyRowHeight,
      child: Icon(
        AppIcons.tick,
        size: IconSize.menu,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  /// `In Najdorf: Black's most solid answer.`, a line for each chapter.
  String get tip {
    final more = move.chapters.length - _named;
    return [
      for (final (:name, :note) in move.chapters.take(_named))
        note.isEmpty ? 'In $name' : 'In $name: ${_cut(note)}',
      if (more == 1) 'In 1 more chapter',
      if (more > 1) 'In $more more chapters',
    ].join('\n');
  }

  static String _cut(String note) {
    if (note.length <= _noteLength) return note;
    final end = note.lastIndexOf(' ', _noteLength);
    return '${note.substring(0, end < 0 ? _noteLength : end)}…';
  }
}
