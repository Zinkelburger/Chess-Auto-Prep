import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/app_keys.dart';
import '../ui/screen_keys.dart';
import 'board/move_field.dart';
import 'document/document_session.dart';
import 'reading/comment_field.dart';

/// The keys of the workspace, wherever the focus is under [child]: the line
/// (← → Home End PgUp PgDn), the games of the file (↑ ↓), the board (F),
/// the last edit (Ctrl+Z, Ctrl+Shift+Z) and the variations (Enter into the one
/// at the cursor, Esc back out), plus whatever the shell adds in [extra] and
/// [leave] for the window itself. A letter that starts a move is typed into
/// [moves], which plays it on the board; Tab goes to its box.
///
/// It encloses every column that works on the document, not the board
/// alone: a click on a button of another column leaves the focus there, and
/// a binding that lived inside the board's column would then never see
/// Ctrl+Z — the one way back from an edit made in another column.
class WorkspaceKeys extends StatefulWidget {
  const WorkspaceKeys({
    super.key,
    required this.session,
    required this.editing,
    required this.moves,
    this.extra = const {},
    this.leave = _nothingToLeave,
    this.save,
    this.escapeEndsEditing = true,
    required this.child,
  });

  final DocumentSession session;
  final ValueNotifier<bool> editing;

  /// The move typed on the board.
  final MoveEntry moves;

  /// The window's own keys, which the shell binds: the settings, opening a
  /// file, the clipboard.
  final Map<ShortcutActivator, VoidCallback> extra;

  /// What Esc leaves once the workspace has nothing left to leave: the
  /// mode's sitting, full screen. Whether it left anything.
  final bool Function() leave;

  /// What Ctrl+S does with held edits, when not simply writing them to
  /// their file: a file this app may not write asks where they go.
  final VoidCallback? save;

  /// Whether Esc closes the edit strip. Not where `Read | Edit` shows the
  /// side the card is on: Esc leaving a variation must not also stop the
  /// edits being saved.
  final bool escapeEndsEditing;

  final Widget child;

  static bool _nothingToLeave() => false;

  @override
  State<WorkspaceKeys> createState() => _WorkspaceKeysState();
}

class _WorkspaceKeysState extends State<WorkspaceKeys> {
  /// A scope of the keys' own. A field under it that lets go of the focus
  /// — Enter in the game box, a click outside the note — hands it to its
  /// scope; were that the route's, which is above the keys, no key would
  /// reach them until something under them took the focus again. Tab still
  /// walks on out of the columns.
  final _scope = FocusScopeNode(
    debugLabel: 'workspace keys',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );

  DocumentSession get _session => widget.session;

  @override
  void dispose() {
    _flipping?.cancel();
    _scope.dispose();
    super.dispose();
  }

  /// When F was last pressed, until the next key: it flips the board, and is
  /// the first letter of the f pawn's moves too.
  Duration? _fAt;

  /// The flip of an F that may still turn out to be a letter.
  Timer? _flipping;

  /// How long the flip waits for the next letter, where a move may start with
  /// f: longer than from one letter to the next as people type, so the board
  /// is not turned and turned back under a move.
  static const _nextLetter = Duration(milliseconds: 350);

  /// How long after F the rest of a move still makes it one of its letters,
  /// typed slowly after the board has flipped.
  static const _oneMove = Duration(seconds: 2);

  void _pressF(KeyEvent event) {
    _fAt = event.timeStamp;
    if (!widget.moves.mayStartWithF) return _session.flip();
    // Another document clicked on meanwhile is not the one to turn.
    final document = _session.generation;
    _flipping = Timer(_nextLetter, () {
      if (_session.generation == document) _session.flip();
    });
  }

  /// The F was a letter: the board stays, or goes back, the way it was.
  void _turnBack() {
    if (_flipping?.isActive ?? false) return _flipping!.cancel();
    _session.flip();
  }

  /// The F was the board's, and what was pressed after it comes after it.
  void _flipFirst() {
    _fAt = null;
    if (!(_flipping?.isActive ?? false)) return;
    _flipping!.cancel();
    _session.flip();
  }

  static final _modifiers = {
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.capsLock,
  };

  /// Whether [event] types a move, or ends the one just typed. When it makes
  /// an f pawn's move of the F before it (`f4`, `fxe5`) the move is typed
  /// whole and the board is not flipped.
  bool _typesMove(KeyEvent event) {
    final pressed = _fAt;
    // Not an F held down, either.
    if (event is KeyDownEvent && !_modifiers.contains(event.logicalKey)) {
      if (pressed != null &&
          event.timeStamp - pressed < _oneMove &&
          widget.moves.takesAfterF(event, turnBack: _turnBack)) {
        _fAt = null;
        return true;
      }
      _flipFirst();
    }
    return widget.moves.ends(event) || widget.moves.takes(event);
  }

  /// Tab goes to the move box from wherever the workspace has the keys, a
  /// note being written too, which keeps its words. In any other field, and
  /// while the board takes no move, it goes on to the next control as usual;
  /// Shift+Tab always goes back through them.
  bool _toMoveBox(KeyEvent event) {
    if (!AppKey.moveBox.accepts(event)) return false;
    final field = FocusManager.instance.primaryFocus?.context;
    final here =
        !typingInText() ||
        widget.moves.focus.hasFocus ||
        field?.findAncestorWidgetOfExactType<CommentField>() != null;
    return here && widget.moves.ask();
  }

  void _undo() => unawaited(_session.undo());
  void _redo() => unawaited(_session.redo());

  /// Esc leaves the innermost thing the user is in: a comment's line on
  /// the board, the variation, then the edit strip, then whatever the
  /// window adds.
  bool _escape() {
    if (_session.cursor.commentLine.value != null) {
      _session.cursor.closeCommentLine();
      return true;
    }
    if (_session.cursor.leaveVariation()) return true;
    if (widget.escapeEndsEditing && widget.editing.value) {
      widget.editing.value = false;
      return true;
    }
    return widget.leave();
  }

  Map<ShortcutActivator, VoidCallback> get _bindings => {
    ...AppKey.back.bind(_session.cursor.back),
    ...AppKey.forward.bind(_session.cursor.forward),
    ...AppKey.start.bind(_session.cursor.toStart),
    ...AppKey.end.bind(_session.cursor.toEnd),
    ...AppKey.previousGame.bind(_session.previousGame),
    ...AppKey.nextGame.bind(_session.nextGame),
    ...AppKey.undo.bind(_undo),
    ...AppKey.redo.bind(_redo),
    ...widget.extra,
  };

  /// A key the workspace answers to, unless the user is typing: in a text
  /// field the arrows move the caret and Ctrl+Z takes back a word, and those
  /// keys are the field's; Ctrl+O and the like it has no use for. Ignoring the event leaves it to the field, which
  /// is why this is not [CallbackShortcuts]: that reports every bound key as
  /// handled and the field would never see it.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    // Save belongs to the document even while an editor owns the caret.
    if (AppKey.save.accepts(event)) {
      (widget.save ?? _session.keepHeld)();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent && AppKey.moveBox.accepts(event)) _flipFirst();
    if (_toMoveBox(event)) return KeyEventResult.handled;
    if (typingInText() &&
        !widget.moves.waits &&
        !AppKey.worksWhileTyping(event)) {
      return KeyEventResult.ignored;
    }
    if (_typesMove(event)) return KeyEventResult.handled;
    if (AppKey.flip.accepts(event)) {
      // Held down, it is one press.
      if (event is KeyDownEvent) _pressF(event);
      return KeyEventResult.handled;
    }
    // Enter is the variation's only while the workspace itself has the
    // focus: a focused button, menu entry or lesson has its own use for it.
    if (AppKey.enterVariation.accepts(event)) {
      final ours = FocusManager.instance.primaryFocus == node;
      return ours && _session.cursor.enterVariation()
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    // Esc only now and then has something to leave; when it has nothing,
    // the key goes on to whoever else wants it. A held Esc leaves one
    // thing, not the whole ladder.
    if (AppKey.leave.accepts(event)) {
      return _escape() ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    for (final MapEntry(key: activator, value: run) in _bindings.entries) {
      if (activator.accepts(event, keys)) {
        run();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => FocusScope(
    node: _scope,
    autofocus: true,
    onKeyEvent: _onKey,
    child: widget.child,
  );
}
