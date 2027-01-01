import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/pgn/line_edits.dart';
import '../../ui/theme.dart';
import '../../workspace/document/document_session.dart';
import 'chapter_outline.dart';
import 'chapter_start.dart';
import 'library.dart';
import 'library_actions.dart';

/// Where the chapter being written starts, under its name over the moves, as
/// the button that changes it. Nothing for a chapter of a course file, which
/// starts where that does, or one of no repertoire.
class StartButton extends StatelessWidget {
  const StartButton({
    super.key,
    required this.library,
    required this.outline,
    required this.session,
  });

  final Library library;
  final ChapterOutline outline;
  final DocumentSession session;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([library, outline, session]),
    builder: (context, _) {
      final folder = outline.repertoire;
      final open = session.source;
      final chapter = session.chapter;
      if (folder == null ||
          open == null ||
          chapter == null ||
          library.sharesFile(open)) {
        return const SizedBox.shrink();
      }
      final moves = startMoves(chapter);
      if (moves == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: Space.m),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Tooltip(
            message: moves.isEmpty
                ? 'Change the starting position'
                : '${movesPast(const [], moves)}\n'
                      'Change the starting position',
            child: OutlinedButton(
              onPressed: library.busy
                  ? null
                  : () => unawaited(
                      startChapterElsewhere(context, library, folder, open),
                    ),
              child: Text(
                moves.isEmpty
                    ? 'Starts at the initial position'
                    : 'Starts after ${lastMove(moves)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      );
    },
  );
}
