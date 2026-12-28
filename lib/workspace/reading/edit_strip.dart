import 'package:flutter/material.dart';

import '../../chess/pgn/analysis_board.dart';
import '../../chess/pgn/comment_edits.dart' show isGlyph, isPositionGlyph;
import '../../chess/pgn/comment_text.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/study.dart';
import '../../storage/disk_problems.dart';
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/app_menu.dart';
import '../../ui/listening_state.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import '../../ui/tool_button.dart';
import '../document/document_actions.dart';
import '../document/document_saver.dart';
import '../document/document_session.dart';
import '../document/save_copy.dart';
import '../document/session_results.dart';
import 'comment_field.dart';

/// Everything about changing the document, under the moves, in two lines:
/// Undo, the marks and what became of the words; then the note on the move
/// the board is on, one line until it is typed in. What there is to answer —
/// edits to save, a save that failed — has a line of its own over them.
/// Where the card has `Read | Edit` at its foot, that is what closes it,
/// and the strip has no Done of its own.
///
/// It exists while [editing] is on and the whole game is on view, while
/// the file has edits that are not saved (made while reading), and otherwise
/// only when there is trouble to report — a save that failed, a
/// file that changed on disk, a file this app may not write, an edit that
/// was refused — because reading a file is not editing it and needs none of
/// this on screen. Trouble shows the state line, the ways out and the
/// reason; the glyphs and the field wait for editing. A file this app may
/// not write is no trouble while edits are held: they stay unsaved either
/// way, and Save offers the places they can go.
class EditStrip extends StatefulWidget {
  const EditStrip({
    super.key,
    required this.session,
    required this.saver,
    required this.editing,
    this.onSave,
    this.note = true,
    this.marks = true,
    this.studyTools = false,
    this.done = true,
  });

  final DocumentSession session;

  /// Whether the note is written here; not while the Notes tab has it.
  final bool note;

  /// Whether the strip has its marks and note at all; not under a tool that
  /// is not about the move on the board. What needs an answer still shows.
  final bool marks;
  final bool studyTools;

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
    final result = await widget.session.reloadFromDisk();
    if (!mounted) return;
    setState(
      () => _notice = switch (result) {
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
        final state = widget.saver.state;
        final refusal = switch (widget.session.refusedEdit) {
          NotEditable() when holding => null,
          final refused => refused,
        };
        final trouble =
            (_trouble(state) && !holding) || refusal != null || _notice != null;
        final held = widget.session.hasHeldEdits;
        if (!editing && !trouble && !held) return const SizedBox.shrink();
        return Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: Theme.of(context).dividerColor),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(
            Space.m,
            Space.s,
            Space.m,
            Space.s,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!editing || _asks(state)) _stateRow(state),
              if (_waysOut(state) case final reload? when !holding)
                _WaysOut(
                  reload: reload,
                  onReload: _reload,
                  // The chapter on screen predates its file; a copy of it
                  // could hold lines the file no longer has.
                  onSaveCopy: state is DocumentFollowing ? null : _saveCopy,
                ),
              if (refusal != null) _Notice(_refusalNotice(refusal)),
              if (_notice case final notice?) _Notice(notice),
              if (editing) ...[
                _toolRow(state, waits: waits),
                _UnlessWaiting(
                  waits: waits,
                  child: _MoveNote(
                    session: widget.session,
                    studyTools: widget.studyTools,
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

  /// Whether the strip offers Save: edits are held off the file.
  bool get _held => widget.session.hasHeldEdits || widget.session.holdsEdits;

  /// Whether what became of the words needs an answer or a sentence, which
  /// the end of the row of marks has no room for.
  bool _asks(SaveState state) => _held || _trouble(state);

  /// What became of the words, then what can be done about them: on one line,
  /// or under each other in a pane too narrow for the words to be read beside
  /// the buttons.
  Widget _stateRow(SaveState state) => LayoutBuilder(
    builder: (context, box) {
      final after = _wayButtons(state);
      if (after.isEmpty) return _stateWords(state);
      if (box.maxWidth >=
          MediaQuery.textScalerOf(context).scale(editStripBreak)) {
        return Row(
          children: [
            Expanded(child: _stateWords(state)),
            for (final button in after) ...[
              const SizedBox(width: Space.s),
              button,
            ],
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _stateWords(state),
          Wrap(spacing: Space.s, children: after),
        ],
      );
    },
  );

  /// Undo and Redo, the marks, and at the end whether the words are saved;
  /// in a pane too narrow for them all, under each other.
  Widget _toolRow(SaveState state, {required bool waits}) {
    final marks = _UnlessWaiting(
      waits: waits,
      child: _Marks(session: widget.session),
    );
    final said = _asks(state) ? null : _stateWords(state);
    return LayoutBuilder(
      builder: (context, box) =>
          box.maxWidth >= MediaQuery.textScalerOf(context).scale(editToolsBreak)
          ? Row(
              children: [
                if (widget.done) ...[
                  _doneButton(),
                  const SizedBox(width: Space.s),
                ],
                ..._stepButtons(),
                const SizedBox(width: Space.s),
                Expanded(child: marks),
                ?said,
              ],
            )
          : Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Space.s,
              children: [
                if (widget.done) _doneButton(),
                Row(mainAxisSize: MainAxisSize.min, children: _stepButtons()),
                ?said,
                marks,
              ],
            ),
    );
  }

  /// Save, while there is something to save, is the filled one.
  Widget _doneButton() {
    void close() => widget.editing.value = false;
    const compact = VisualDensity.compact;
    return _held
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

  List<Widget> _stepButtons() => [
    ToolButton(
      icon: AppIcons.undo,
      tooltip: AppKey.undo.tip('Undo'),
      onPressed: widget.session.canUndo ? _undo : null,
    ),
    ToolButton(
      icon: AppIcons.redo,
      tooltip: AppKey.redo.tip('Redo'),
      onPressed: widget.session.canRedo ? _redo : null,
    ),
  ];

  Widget _stateWords(SaveState state) => switch (widget.session) {
    // Nothing on it yet is nothing to save.
    DocumentSession(isScratch: true, :final chapter?)
        when isBlankBoard(chapter) =>
      const SizedBox.shrink(),
    DocumentSession(isScratch: true) => const _Notice('Not in a file'),
    DocumentSession(hasHeldEdits: true, readOnly: _?) => const _Notice(
      'Unsaved changes · this file is read-only',
    ),
    DocumentSession(hasHeldEdits: true) => const _Notice('Unsaved changes'),
    // Held edits are off the file, so there is nothing for the save
    // line to report until one is made.
    DocumentSession(holdsEdits: true) => const _Notice(
      'Edits stay unsaved until you save them',
    ),
    _ => Semantics(liveRegion: true, child: _SaveLine(state: state)),
  };

  List<Widget> _wayButtons(SaveState state) => [
    if (state is SaveFailed)
      OutlinedButton(
        onPressed: widget.session.retrySave,
        child: const Text('Retry save'),
      ),
    if (_held) ...[
      TextButton(
        onPressed: widget.session.hasHeldEdits ? _discard : null,
        child: const Text('Discard'),
      ),
      Tooltip(
        message: AppKey.save.tip(
          widget.session.readOnly == null
              ? 'Save to the file'
              : 'Save as a copy or to a study',
        ),
        child: FilledButton(
          onPressed: widget.onSave ?? widget.session.keepHeld,
          style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
          child: const Text('Save'),
        ),
      ),
    ],
  ];
}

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
    required this.studyTools,
    required this.note,
  });

  final DocumentSession session;
  final bool studyTools;
  final bool note;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (studyTools && !session.cursor.value.isRoot)
        _QuizControls(session: session),
      if (note)
        Padding(
          // Room for the field's name on its border while it is typed in.
          padding: const EdgeInsets.only(top: Space.s),
          child: CommentField(session: session),
        ),
    ],
  );
}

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

/// The save state in words. Only a failure and a conflict take a colour:
/// everything else is ordinary and reads as ordinary.
class _SaveLine extends StatelessWidget {
  const _SaveLine({required this.state});

  final SaveState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      switch (state) {
        Saved() => 'Saved',
        Saving() => 'Saving…',
        Unsaved() => 'Unsaved',
        SaveFailed(:final detail) => failedWithDetail(
          'Could not save.',
          detail,
        ),
        SaveConflict() => 'The file changed on disk',
        SaveStopped() =>
          'The app tried to change a line you did not edit, so the save was '
              'stopped. Nothing was written and nothing more will be: your '
              'words are still on screen.',
        // The sentence is on the notice below, where the store's own reason
        // for it can be. Saying it twice reads as two problems.
        DocumentReadOnly() => 'Read only',
        DocumentFollowing() =>
          'This chapter changed after it was shown. Reload to see what its '
              'file holds.',
      },
      style: theme.textTheme.bodySmall?.copyWith(
        // A chapter behind its file lost nothing; it only needs reading.
        color: _trouble(state) && state is! DocumentFollowing
            ? theme.colorScheme.error
            : null,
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
  DocumentReadOnly() || DocumentFollowing() => 'Reload',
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
          TextButton(onPressed: copy, child: const Text('Save a copy…')),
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
        children: [
          for (final nag in _onMove)
            _GlyphButton(
              glyph: nagGlyph(nag)!,
              meaning: nagMeaning(nag)!,
              selected: nagGlyph(nag) == onMove,
              onPressed: nags == null
                  ? null
                  : () => _set(at, nag, taken: nagGlyph(nag) == onMove),
            ),
          AppMenu(
            builder: (context, menu, _) => _GlyphButton(
              glyph: onPosition ?? '±',
              meaning: 'Judge the position',
              opens: true,
              selected: onPosition != null,
              onPressed: nags == null
                  ? null
                  : () => menu.isOpen ? menu.close() : menu.open(),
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

/// One mark, flat until it is the move's: then filled as every chosen thing.
class _GlyphButton extends StatelessWidget {
  const _GlyphButton({
    required this.glyph,
    required this.meaning,
    required this.selected,
    required this.onPressed,
    this.opens = false,
  });

  final String glyph;

  /// Whether it opens a menu of more.
  final bool opens;
  final String meaning;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = onPressed == null
        ? Theme.of(context).disabledColor
        : scheme.onSurface;
    return Tooltip(
      message: meaning,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        selected: selected,
        child: Material(
          color: selected ? scheme.surfaceContainerHigh : Colors.transparent,
          borderRadius: BorderRadius.circular(paneTabRadius),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(paneTabRadius),
            hoverColor: hoverTint,
            focusColor: hoverTint,
            child: Container(
              constraints: BoxConstraints(
                minWidth:
                    glyphButtonWidth +
                    smallLineHeight * (textScaleOf(context) - 1),
                minHeight:
                    glyphButtonHeight +
                    smallLineHeight * (textScaleOf(context) - 1),
              ),
              padding: const EdgeInsets.symmetric(horizontal: Space.xs),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(glyph, style: monoText.copyWith(color: ink)),
                  if (opens)
                    Icon(AppIcons.expanded, size: IconSize.menu, color: ink),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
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
