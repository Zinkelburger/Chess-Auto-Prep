import 'package:flutter/material.dart';

import '../../chess/pgn/comment_edits.dart' show isGlyph, isPositionGlyph;
import '../../chess/pgn/comment_text.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/study.dart';
import '../../storage/disk_problems.dart';
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/app_menu.dart';
import '../../ui/listening_state.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import '../document/document_actions.dart';
import '../document/document_saver.dart';
import '../document/document_session.dart';
import '../document/save_copy.dart';
import '../document/session_results.dart';
import 'comment_field.dart';
import 'strip_buttons.dart';

/// Everything about changing the document, under the moves, in two lines:
/// Undo, Redo and the marks; then the note on the move the board is on, one
/// line until it is typed in. That a change is saved is not said: every change
/// is. What there is to answer — edits held off the file, a save that failed —
/// has a line of its own over them.
/// Where the card has `Read | Edit` at its foot, that is what closes it,
/// and the strip has no Done of its own.
///
/// It exists while [editing] is on and the whole game is on view, while
/// the file has edits that are not saved (made while reading), and otherwise
/// only when there is trouble to report — a save that failed, a
/// file that changed on disk, a file this app may not write, an edit that
/// was refused — because reading a file is not editing it and needs none of
/// this on screen. Trouble shows what happened and the ways out; the marks and
/// the field wait for editing. A file this app may not write is no trouble
/// where edits are held: they stay unsaved either way, and Save offers the
/// places they can go.
class EditStrip extends StatefulWidget {
  const EditStrip({
    super.key,
    required this.session,
    required this.saver,
    required this.editing,
    this.onSave,
    this.note = true,
    this.marks = true,
    this.quizMarkers = false,
    this.done = true,
  });

  final DocumentSession session;

  /// Whether the note is written here; not while the Notes tab has it.
  final bool note;

  /// Whether the strip has its marks and note at all; not under a tool that
  /// is not about the move on the board. What needs an answer still shows.
  final bool marks;
  final bool quizMarkers;

  /// Whether the strip has its own Done to close it.
  final bool done;
  final DocumentSaver saver;
  final ValueNotifier<bool> editing;

  /// What Save does with held edits, when not simply writing them to their
  /// file.
  final VoidCallback? onSave;

  @override
  State<EditStrip> createState() => _EditStripState();
}

class _EditStripState extends State<EditStrip> with ListeningState<EditStrip> {
  /// The answer to the last thing the user asked for here, until the
  /// document changes under it.
  String? _notice;
  Object? _about;
  Object? _aboutChapter;

  @override
  Listenable listenableOf(EditStrip widget) => widget.session;

  @override
  void initState() {
    super.initState();
    _about = widget.session.source;
    _aboutChapter = widget.session.chapter;
  }

  /// Another document, or an edit to this one, drops the answer about it.
  @override
  void changed() {
    final session = widget.session;
    if (session.source == _about && identical(session.chapter, _aboutChapter)) {
      return;
    }
    setState(() {
      _about = session.source;
      _aboutChapter = session.chapter;
      _notice = null;
    });
  }

  Future<void> _discard() => confirmDiscardHeld(context, () => widget.session);

  void _undo() => _step(widget.session.undo(), 'Nothing to undo right now');
  void _redo() => _step(widget.session.redo(), 'Nothing to redo right now');

  Future<void> _step(Future<UndoResult> going, String nothing) async {
    final result = await going;
    if (!mounted) return;
    setState(
      () => _notice = switch (result) {
        Restored() => null,
        UndoRefused(:final reason) => reason ?? nothing,
      },
    );
  }

  Future<void> _reload() async {
    final session = widget.session;
    final result = await session.reloadFromDisk();
    if (!mounted) return;
    final noteWaits = session.refusedNoteAt(session.cursor.value) != null;
    setState(
      () => _notice = switch (result) {
        OpenOvertaken() when noteWaits => reloadWaits,
        DocumentOpened() || OpenOvertaken() => null,
        OpenFailed(:final reason) => reason,
      },
    );
  }

  Future<void> _saveCopy() async {
    final session = widget.session;
    final source = CopySource(session);
    final name = await askCopyName(context);
    if (name == null || !mounted) return;
    final result = source.matches(session)
        ? await session.saveCopy(name)
        : copyOvertaken;
    if (!mounted) return;
    setState(() => _notice = copySaid(result));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.session,
        widget.session.cursor,
        widget.saver,
        widget.editing,
      ]),
      builder: (context, _) {
        // While part of the game is hidden — a puzzle's answer — the note
        // on the start and the moves' glyphs would give it away. While
        // something else has the board they would too, but it lets go again,
        // so the strip keeps its room with nothing about the move in it.
        final waits = widget.session.handEditsWait;
        final editing =
            widget.marks &&
            widget.editing.value &&
            widget.session.chapter != null &&
            widget.session.shownTo == null &&
            (widget.session.takesHandEdits || waits);
        // Held edits on a file this app may not write are the plan, not a
        // refusal: Save offers a copy or a study instead.
        final holding =
            widget.session.holdsEdits && widget.session.readOnly != null;
        // No file holds an analysis board, so no save of one can fail.
        final state = widget.session.isScratch || holding
            ? const Saved()
            : widget.saver.state;
        final refusal = switch (widget.session.refusedEdit) {
          NotEditable() when holding => null,
          final refused => refused,
        };
        final held = widget.session.hasHeldEdits;
        final trouble = _trouble(state) || refusal != null || _notice != null;
        if (!editing && !trouble && !held) return const SizedBox.shrink();
        return Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: Theme.of(context).dividerColor),
            ),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: Space.m,
            vertical: Space.s,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ..._saveTrouble(state),
              if (refusal != null) _Notice(_refusalNotice(refusal)),
              if (_notice case final notice? when notice != _problem(state))
                _Notice(notice),
              if (held) _heldRow(),
              if (editing) ...[
                if (trouble || held) const SizedBox(height: Space.s),
                _toolRow(waits: waits),
                _UnlessWaiting(
                  waits: waits,
                  child: _MoveNote(
                    session: widget.session,
                    quizMarkers: widget.quizMarkers,
                    note: widget.note,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  /// What went wrong with the save, and the ways out of it.
  List<Widget> _saveTrouble(SaveState state) => [
    if (_problem(state) case final problem?)
      _Answer(
        words: _Problem(problem, lost: !_nothingTyped(state)),
        buttons: [
          if (state is SaveFailed)
            OutlinedButton(
              onPressed: widget.session.retrySave,
              child: const Text('Retry save'),
            ),
        ],
      ),
    if (_waysOut(state) case final reload?)
      _WaysOut(
        reload: reload,
        onReload: _reload,
        // The chapter on screen may predate its file; a copy of it
        // could hold lines the file no longer has.
        onSaveCopy: _nothingTyped(state) ? null : _saveCopy,
      ),
  ];

  /// The edits that are not in the file, and the two things to do with them.
  Widget _heldRow() {
    final readOnly = widget.session.readOnly != null;
    return _Answer(
      words: _Notice(
        readOnly
            ? 'Unsaved changes · this file is read-only'
            : 'Unsaved changes',
      ),
      buttons: [
        TextButton(onPressed: _discard, child: const Text('Discard')),
        Tooltip(
          message: AppKey.save.tip(
            readOnly ? 'Save as a copy or to a study' : 'Save to the file',
          ),
          child: FilledButton(
            onPressed: widget.onSave ?? widget.session.keepHeld,
            style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }

  /// Undo and Redo, then the marks; in a pane too narrow for them all, under
  /// each other.
  Widget _toolRow({required bool waits}) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: Space.s,
    runSpacing: Space.s,
    children: [
      if (widget.done) _doneButton(),
      StripGroup(
        children: [
          StripButton(
            icon: AppIcons.undo,
            tooltip: AppKey.undo.tip('Undo'),
            onPressed: widget.session.canUndo ? _undo : null,
          ),
          StripButton(
            icon: AppIcons.redo,
            tooltip: AppKey.redo.tip('Redo'),
            onPressed: widget.session.canRedo ? _redo : null,
          ),
        ],
      ),
      _UnlessWaiting(
        waits: waits,
        child: _Marks(session: widget.session),
      ),
    ],
  );

  /// Save, while there is something to save, is the filled one.
  Widget _doneButton() {
    void close() => widget.editing.value = false;
    const compact = VisualDensity.compact;
    return widget.session.hasHeldEdits
        ? OutlinedButton(
            onPressed: close,
            style: OutlinedButton.styleFrom(visualDensity: compact),
            child: const Text('Done'),
          )
        : FilledButton(
            onPressed: close,
            style: FilledButton.styleFrom(visualDensity: compact),
            child: const Text('Done'),
          );
  }
}

/// What there is to answer, then what can be done about it: on one line,
/// or under each other in a pane too narrow for the words to be read beside
/// the buttons.
class _Answer extends StatelessWidget {
  const _Answer({required this.words, required this.buttons});

  final Widget words;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (buttons.isEmpty) return words;
      if (box.maxWidth >=
          MediaQuery.textScalerOf(context).scale(editStripBreak)) {
        return Row(
          children: [
            Expanded(child: words),
            for (final button in buttons) ...[
              const SizedBox(width: Space.s),
              button,
            ],
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          words,
          Wrap(spacing: Space.s, children: buttons),
        ],
      );
    },
  );
}

/// Whether no typed words are at stake in [state]: the chapter may only be
/// behind its file, and reading it again is the way on.
bool _nothingTyped(SaveState state) =>
    state is DocumentFollowing || state is RetryRefused;

bool _trouble(SaveState state) =>
    state is SaveFailed ||
    state is SaveConflict ||
    state is SaveStopped ||
    state is DocumentReadOnly ||
    state is DocumentFollowing;

/// [child], or its room kept empty while something else has the board: what
/// it would say is about a move that is not the one on the board.
class _UnlessWaiting extends StatelessWidget {
  const _UnlessWaiting({required this.waits, required this.child});

  final bool waits;
  final Widget child;

  @override
  Widget build(BuildContext context) => Visibility(
    visible: !waits,
    maintainState: true,
    maintainAnimation: true,
    maintainSize: true,
    child: child,
  );
}

/// The quiz markers and the note of the move the board is on.
class _MoveNote extends StatelessWidget {
  const _MoveNote({
    required this.session,
    required this.quizMarkers,
    required this.note,
  });

  final DocumentSession session;
  final bool quizMarkers;
  final bool note;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (quizMarkers && !session.cursor.value.isRoot)
        Padding(
          padding: const EdgeInsets.only(top: Space.s),
          child: _QuizControls(session: session),
        ),
      if (note)
        Padding(
          // Room for the field's name on its border while it is typed in.
          padding: const EdgeInsets.only(top: Space.s),
          child: CommentField(session: session),
        ),
    ],
  );
}

/// Why Reload did nothing: the words in the note's box have nowhere to go
/// until the chapter is read again, and only their move keeps them.
const reloadWaits =
    'Not reloaded: the note you typed is not saved. Go to another move, then '
    'press Reload. The note is kept.';

/// What the screen tells the user about an edit that did not happen.
String _refusalNotice(EditRefused refusal) => switch (refusal) {
  NotEditable(:final detail) =>
    'This file opened to read: $detail. Save a copy to edit it here.',
  LineNotWhole() =>
    'That line could not be read in full, so it is left as it is. The file '
        'is unchanged.',
  WordsRefused(:final reason) =>
    'The note was not saved: $reason. Take it out and try again.',
  EditNotWritten(:final reason) =>
    'That change was not made: $reason. The chapter is as it was.',
  MoveLost() => 'That move could not be written, so nothing was saved.',
  FileOnlyFollowed() =>
    'Training does not change the file. Switch to Edit to change it.',
  BoardOffTheFile() =>
    'The board is off the file, so nothing in it was changed. Go back to the '
        'file to edit it.',
};

/// What went wrong with the save, in words; null while nothing did, which is
/// not said. A file that opened to read has its reason in the refusal.
String? _problem(SaveState state) => switch (state) {
  Saved() || Saving() || Unsaved() || DocumentReadOnly() => null,
  RetryRefused(:final reason) => reason,
  SaveFailed(:final detail) => failedWithDetail('Could not save.', detail),
  SaveConflict() => 'The file changed on disk',
  SaveStopped() =>
    'The app tried to change a line you did not edit, so the save was '
        'stopped. Nothing was written and nothing more will be: your '
        'words are still on screen.',
  DocumentFollowing() =>
    'This chapter changed after it was shown. Reload to see what its '
        'file holds.',
};

/// A problem with the save, which a screen reader says as it appears.
class _Problem extends StatelessWidget {
  const _Problem(this.text, {required this.lost});

  final String text;

  /// Whether words are at stake: a chapter behind its file lost nothing, it
  /// only needs reading.
  final bool lost;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: lost ? theme.colorScheme.error : null,
        ),
      ),
    );
  }
}

/// What the Reload button says in [state], or null when the document is not
/// one the user has to choose about.
///
/// A stopped save says what reloading costs, because the words on screen are
/// in no file and nothing is going to write them: taking what is on disk
/// throws them away. A file that opened to read has nothing to lose, so its
/// only real way out is a copy, and one that changed after it was shown took
/// no words: reading it again is the way on.
String? _waysOut(SaveState state) => switch (state) {
  SaveConflict() || SaveStopped() => 'Reload and lose the words on screen',
  DocumentReadOnly() || DocumentFollowing() || RetryRefused() => 'Reload',
  _ => null,
};

class _WaysOut extends StatelessWidget {
  const _WaysOut({
    required this.reload,
    required this.onReload,
    required this.onSaveCopy,
  });

  final String reload;
  final VoidCallback onReload;

  /// Null when a copy of the words on screen is no way out.
  final VoidCallback? onSaveCopy;

  @override
  Widget build(BuildContext context) {
    // Wrapped rather than a row: one of these labels says what reloading
    // costs, which is longer than a narrow panel has room for.
    return Wrap(
      spacing: Space.s,
      children: [
        TextButton(onPressed: onReload, child: Text(reload)),
        if (onSaveCopy case final copy?)
          TextButton(onPressed: copy, child: const Text('Save a copy')),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: Theme.of(context).textTheme.bodySmall);
}

/// The marks a reader prints after a move, one at a time of each kind: the
/// six on the move, each a button, then one for the position it leads to,
/// whose menu says in words what each of its eight means. Pressing the one
/// the move has takes it off. Off at the start position, which is not a move.
class _Marks extends StatelessWidget {
  const _Marks({required this.session});

  final DocumentSession session;

  static const _onMove = [3, 1, 5, 6, 2, 4];
  static const _onPosition = [10, 13, 14, 16, 18, 15, 17, 19];

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: session.cursor,
    builder: (context, at, _) {
      final nags = session.cursor.currentMove?.nags;
      // The file may write `=` another way than this strip does.
      String? chosen(bool Function(int nag) kind) =>
          switch (nags?.where(kind).firstOrNull) {
            final nag? => nagGlyph(nag),
            null => null,
          };
      final onMove = chosen(isGlyph);
      final onPosition = chosen(isPositionGlyph);
      return Wrap(
        spacing: Space.s,
        runSpacing: Space.s,
        children: [
          StripGroup(
            children: [
              for (final nag in _onMove)
                StripButton(
                  glyph: nagGlyph(nag),
                  tooltip: nagMeaning(nag)!,
                  selected: nagGlyph(nag) == onMove,
                  onPressed: nags == null
                      ? null
                      : () => _set(at, nag, taken: nagGlyph(nag) == onMove),
                ),
            ],
          ),
          AppMenu(
            builder: (context, menu, _) => StripGroup(
              children: [
                StripButton(
                  glyph: onPosition ?? '±',
                  tooltip: 'Judge the position',
                  opens: true,
                  selected: onPosition != null,
                  onPressed: nags == null
                      ? null
                      : () => menu.isOpen ? menu.close() : menu.open(),
                ),
              ],
            ),
            children: [
              for (final nag in _onPosition)
                _PositionEntry(
                  nag: nag,
                  selected: nagGlyph(nag) == onPosition,
                  onPressed: () => _set(
                    at,
                    nag,
                    taken: nagGlyph(nag) == onPosition,
                    position: true,
                  ),
                ),
            ],
          ),
        ],
      );
    },
  );

  void _set(
    NodePath at,
    int nag, {
    required bool taken,
    bool position = false,
  }) => session.setGlyph(at, taken ? null : nag, position: position);
}

/// A judgement of the position in the menu: its mark, then what it means,
/// ticked at its end when it is the move's.
class _PositionEntry extends StatelessWidget {
  const _PositionEntry({
    required this.nag,
    required this.selected,
    required this.onPressed,
  });

  final int nag;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => MenuItemButton(
    onPressed: onPressed,
    leadingIcon: SizedBox(
      width: MediaQuery.textScalerOf(context).scale(IconSize.menu + Space.xs),
      child: Text(nagGlyph(nag)!, style: monoText),
    ),
    trailingIcon: selected
        ? const Icon(AppIcons.tick, size: IconSize.menu)
        : null,
    child: Text(nagMeaning(nag)!),
  );
}

class _QuizControls extends StatelessWidget {
  const _QuizControls({required this.session});
  final DocumentSession session;
  @override
  Widget build(BuildContext context) {
    final at = session.cursor.value;
    final comment = session.commentAt(at);
    return Wrap(
      spacing: Space.s,
      children: [
        for (final (marker, label) in [
          (quizStartMarker, 'Quiz starts here'),
          (quizEndMarker, 'Quiz ends here'),
        ])
          ToggleChip(
            label: label,
            selected: hasToken(comment, marker),
            onSelected: (on) => session.setMarker(at, marker, on: on),
          ),
      ],
    );
  }
}
