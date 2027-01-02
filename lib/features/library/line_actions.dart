import 'dart:async';

import 'package:flutter/material.dart';

import '../../storage/chapter_files.dart';
import '../../ui/choice_dialog.dart';
import '../../ui/file_names.dart';
import '../../ui/name_dialog.dart';
import '../../ui/status_bar.dart';
import '../../workspace/document/chapter_commands.dart';
import '../../workspace/document/document_session.dart';
import 'chapter_outline.dart';
import 'library.dart';
import 'library_messages.dart';
import 'outline_rows.dart' show LineDrag;

/// What is done to the lines of the open chapter, the same from a line's row
/// in the outline and, for the line the board is in, from the Repertoire menu.
final class LineActions {
  const LineActions({
    required this.library,
    required this.outline,
    required this.session,
    this.onTaken,
  });

  final Library library;
  final ChapterOutline outline;
  final DocumentSession session;

  /// Told as lines are on their way to another chapter, whose picks are done.
  final VoidCallback? onTaken;

  Future<void> rename(BuildContext context, OutlineLine line) async {
    final name = await showNameDialog(
      context,
      title: 'Rename line',
      label: 'Line name',
      confirm: 'Rename',
      initial: line.name,
    );
    if (name == null || name == line.name || !context.mounted) return;
    this.name(context, line, name);
  }

  /// Calls [line] [name].
  void name(BuildContext context, OutlineLine line, String name) {
    // The chapter can have been edited while the name was typed, and a game
    // index names a place in the file rather than a line: renaming by the
    // index alone could put the name on somebody else's line.
    if (outline.nameOf(line.game) != line.name) {
      StatusScope.of(context)(
        'That line changed while you were typing; nothing was renamed.',
      );
      return;
    }
    renameLine(session, line.game, name);
  }

  /// Deletes the line, with no question first and nothing said after: the
  /// line is gone from the list, and Ctrl+Z puts it back.
  void delete(OutlineLine line) => deleteLine(session, line.game);

  /// [line] alone, as something to be moved.
  LineDrag dragOf(OutlineLine line) =>
      LineDrag({line.game}, session: session, label: line.moves);

  /// Asks where the lines go: another chapter of the repertoire, or a new
  /// one named here, which is made and takes them in one change.
  Future<void> moveTo(BuildContext context, LineDrag drag) async {
    final open = session.source;
    final into = outline.repertoire;
    final to = await showChoiceDialog<_Destination>(
      context,
      title: 'Move to chapter',
      options: [
        if (into != null) const _NewChapter(),
        for (final ref in into?.chapters ?? const <ChapterRef>[])
          if (ref != open) _Existing(ref),
      ],
      label: (to) => switch (to) {
        _NewChapter(name: null) => 'New chapter',
        _NewChapter(:final name?) => 'New chapter “$name”',
        _Existing(:final ref) => ref.fullName,
      },
      hint: 'Type a chapter',
      empty: 'This repertoire has no other chapter.',
      // A name no chapter has is a new chapter by that name; the open
      // chapter's own name is refused when the chapter is made.
      typed: into == null ? null : _NewChapter.new,
    );
    if (to == null || !context.mounted) return;
    switch (to) {
      case _Existing(:final ref):
        await move(context, drag, ref);
      case _NewChapter(:final name):
        if (_stillPicked(context, drag)) {
          await _moveToNew(context, drag, into!, named: name);
        }
    }
  }

  /// The lines into the chapter [to], or folded into its line [asSidelineOf].
  Future<void> move(
    BuildContext context,
    LineDrag drag,
    ChapterRef to, {
    int? asSidelineOf,
  }) async {
    if (!context.mounted || !_stillPicked(context, drag)) return;
    onTaken?.call();
    final result = await library.moveLines(
      games: drag.games,
      to: to,
      asSidelineOf: asSidelineOf,
    );
    if (!context.mounted) return;
    await announce(
      context,
      Future.value(result),
      thing: 'line',
      name: drag.label,
      failed: linesNotMoved(result),
    );
  }

  /// Whether the chapter still holds the lines [drag] picked; says why
  /// nothing moves when it does not.
  bool _stillPicked(BuildContext context, LineDrag drag) {
    if (drag.stillIn(session)) return true;
    StatusScope.of(context)('The chapter changed before its lines could move.');
    return false;
  }

  /// Moves the lines into a new chapter called [named], asked for when
  /// the name was not typed into the list.
  Future<void> _moveToNew(
    BuildContext context,
    LineDrag drag,
    RepertoireFolder into, {
    String? named,
  }) async {
    // The list takes any words; the dialog says itself what is wrong.
    if (named == null ? null : nameProblem(named) case final problem?) {
      StatusScope.of(context)(problem);
      return;
    }
    final name =
        named ??
        await showNameDialog(
          context,
          title: 'New chapter',
          label: 'Chapter name',
          confirm: 'Move',
        );
    if (name == null || !context.mounted || !_stillPicked(context, drag)) {
      return;
    }
    onTaken?.call();
    await announce(
      context,
      library.moveLinesToNewChapter(games: drag.games, into: into, name: name),
      thing: 'chapter',
      name: name,
      failed: 'Could not move the lines to a new chapter.',
    );
  }
}

/// Where Move to chapter sends lines: a chapter already there, or a new one.
sealed class _Destination {
  const _Destination();
}

final class _NewChapter extends _Destination {
  const _NewChapter([this.name]);

  /// What it is to be called, when typed into the list; else asked for.
  final String? name;
}

final class _Existing extends _Destination {
  const _Existing(this.ref);

  final ChapterRef ref;
}
