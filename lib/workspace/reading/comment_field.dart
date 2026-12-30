import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/pgn/comment_text.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/move_label.dart';
import '../../ui/app_keys.dart';
import '../../ui/list_row.dart' show rowExtent;
import '../../ui/list_sizes.dart';
import '../../ui/listening_state.dart';
import '../../ui/move_notation.dart';
import '../../ui/theme.dart';
import '../document/document_session.dart';

/// The note on the move under the cursor, or the chapter's introduction at
/// the start position, open for editing.
///
/// It shows the words only: the engine's evaluation, its line and the clock
/// are the move's, not the reader's, and the session puts them back when it
/// writes. The field commits when it loses the focus, on Ctrl+Enter, when
/// the cursor leaves the node it is editing, when the session is about to
/// put up another document or game, and when the field goes away. What it
/// writes goes to that node, the one it was given the words for, and never
/// to wherever the cursor has reached by then, so words typed under one move
/// cannot land on another — nor in another document. Words the document will
/// not take stay with their move ([DocumentSession.refusedNoteAt]) and are in
/// the field whenever it is on that move.
class CommentField extends StatefulWidget {
  const CommentField({super.key, required this.session, this.search = false});

  final DocumentSession session;

  /// Whether the box takes all the height it is given, in the reading
  /// card's prose size: the Notes tab's page. Otherwise it is one line that
  /// says what it is for, and shows the words, up to [_typedLines] of them,
  /// while they are typed: until then they are read in the moves right over
  /// it.
  final bool search;

  @override
  State<CommentField> createState() => _CommentFieldState();
}

/// How many lines the box grows to as a note is typed; a longer one scrolls.
const _typedLines = 6;

class _CommentFieldState extends State<CommentField>
    with ListeningState<CommentField> {
  _Words _controller = _Words('');
  final _focus = FocusNode();

  /// Where the caret was when the box last lost the keys, for the window
  /// coming back or a menu closing to give it back.
  TextSelection? _caret;

  /// The node the field is editing, the document that node is in, and the
  /// text it was given for it.
  NodePath? _at;
  _Document? _in;
  String _given = '';

  /// Whether the field holds words the document refused.
  bool _refused = false;

  /// While the field hands its words to the session. The session answers by
  /// notifying — the note taken, or refused — and that answer must not start
  /// a second commit of the same words, which a refusal would answer again.
  bool _committing = false;

  /// The note follows the cursor and the words on the move it is on.
  @override
  Listenable listenableOf(CommentField widget) => widget.session.anyChange;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
    widget.session.committingEditors.addListener(_commitBeforeCommand);
    widget.session.cursor.noteAsked.addListener(_takeKeys);
    changed();
    _takeKeys();
  }

  /// Puts the caret in the box when this note was asked to be written: once
  /// the menu that asked has given the keys back.
  void _takeKeys() {
    final asked = widget.session.cursor.noteAsked.value;
    if (asked == null) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        final cursor = mounted ? widget.session.cursor : null;
        if (cursor == null || cursor.noteAsked.value != asked) return;
        cursor.noteAsked.value = null;
        if (cursor.value == asked) _focus.requestFocus();
      })
      ..ensureVisualUpdate();
  }

  /// Words typed for the document this field was showing are written to it
  /// before the field takes up another one.
  @override
  void didUpdateWidget(CommentField old) {
    if (old.session != widget.session) {
      old.session.committingEditors.removeListener(_commitBeforeCommand);
      old.session.cursor.noteAsked.removeListener(_takeKeys);
      widget.session.committingEditors.addListener(_commitBeforeCommand);
      widget.session.cursor.noteAsked.addListener(_takeKeys);
      _commitOnceBuilt(old.session);
      _at = null;
    }
    super.didUpdateWidget(old);
  }

  @override
  void dispose() {
    stopListening();
    widget.session.committingEditors.removeListener(_commitBeforeCommand);
    widget.session.cursor.noteAsked.removeListener(_takeKeys);
    _focus.removeListener(_onFocusChanged);
    _commitOnceBuilt(widget.session);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focus.hasFocus) {
      _caret = _controller.selection;
      _commit();
    } else if (!widget.search && !_refused) {
      // The words were not on screen to be clicked in: typing goes on where
      // it was, or after them.
      final end = _controller.text.length;
      final caret = _caret;
      _controller.selection = caret != null && caret.isValid && caret.end <= end
          ? caret
          : TextSelection.collapsed(offset: end);
    }
    if (mounted) setState(() {});
  }

  /// Whether the words are on screen: not while the box waits to be typed in,
  /// but for ones the document refused, which are nowhere else.
  bool get _open => widget.search || _focus.hasFocus || _refused;

  /// Save or navigation needs the draft, including text whose field still
  /// has focus. It goes to the move it was typed for before the command runs.
  void _commitBeforeCommand() => _commit();

  /// Takes the text of the node the cursor is on now, keeping what the user
  /// typed for the one it was on before.
  @override
  void changed() {
    if (_committing) return;
    final session = widget.session;
    final at = session.chapter == null ? null : session.cursor.value;
    final text = _textFor(at);
    final here = _documentOf(session);
    if (at == _at && here == _in && _shows(text)) return;
    if (at != _at) _commit();
    final refused = at == null ? null : session.refusedNoteAt(at)?.text;
    final shown = refused ?? text;
    if (at != _at || here != _in) {
      _takeUp(shown);
    } else {
      _controller.value = _Words.at(shown);
    }
    setState(() {
      _at = at;
      _in = here;
      _given = text;
      _refused = refused != null;
    });
  }

  /// Another note's words, in a controller of their own: an undo in the box
  /// goes back over what was typed in this one, and never to words of the
  /// one before it, which would then be written here.
  void _takeUp(String words) {
    final (before, now) = (_controller, _Words(words));
    _controller = now;
    _caret = null;
    // Once the box is built with them: until then it has the ones before.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      before.dispose();
      if (mounted && identical(_controller, now)) now.begin();
    });
  }

  /// Whether the field is right for [text], the words the node has now:
  /// either nothing has changed under it, or it holds those words as the
  /// user typed them. Reading a comment back runs its lines together, so a
  /// field rewritten with that would take the newlines and the caret with
  /// it every time a save came back.
  bool _shows(String text) =>
      _given == text || displayComment(_controller.text) == text;

  String _textFor(NodePath? at) =>
      at == null ? '' : displayComment(widget.session.commentAt(at) ?? '');

  void _commit() {
    final session = widget.session;
    final at = _at;
    final text = _controller.text;
    // A path means another move in another document, so words typed for
    // one never go into the next: the session asked for them before it
    // left ([DocumentSession.committingEditors]).
    if (at == null || _documentOf(session) != _in) return;
    if (text == _given) {
      final refused = _refused;
      _refused = false;
      if (refused) session.forgetRefusedNote(at);
      return;
    }
    final before = session.commentAt(at);
    _committing = true;
    try {
      // Refused words stay the field's: a token the note shows no trace of
      // would otherwise pass for words the document took.
      _refused = !session.setComment(at, text);
      if (_refused) return;
    } finally {
      _committing = false;
    }
    // Words the session refused are still the user's: until it takes them
    // the field goes on showing them, to be put right, and the strip says
    // why.
    final after = session.commentAt(at);
    final shown = displayComment(after ?? '');
    if (shown == displayComment(text)) {
      _given = text;
    } else if (after != before) {
      // Clearing a merged note can reveal another game's words.
      _given = shown;
      _controller.text = shown;
    }
  }

  /// Words typed into the field are the user's whether or not they left it
  /// first, so the field going away, or on to another document, writes them
  /// like any other commit: once the window is built, because what else shows
  /// [session] cannot be told of an edit before that, or before the next
  /// command if that is sooner.
  void _commitOnceBuilt(DocumentSession session) {
    final at = _at;
    final text = _controller.text;
    final typedIn = _in;
    if (at == null || text == _given || _documentOf(session) != typedIn) return;
    // Refused already, they wait for their move.
    if (text == session.refusedNoteAt(at)?.text) return;
    final editors = session.committingEditors;
    var written = false;
    void write() {
      if (written) return;
      written = true;
      editors.removeListener(write);
      if (_documentOf(session) == typedIn) session.setComment(at, text);
    }

    editors.addListener(write);
    scheduleMicrotask(write);
  }

  /// The note the file wrote before the move the field is on, if it had one.
  /// It is shown, not edited: it belongs to the line the move introduces and
  /// nothing here decides yet what editing it would mean.
  String get _introduction {
    final at = _at;
    if (at == null) return '';
    return displayComment(widget.session.startingCommentAt(at) ?? '');
  }

  /// Which move the words are for, so a note is never typed under the
  /// wrong one: `Note on 9... b5`, or the chapter's own at the start.
  String? _label(BuildContext context) {
    final name = _name(context);
    return name == null || _open || _controller.text.isEmpty
        ? name
        : 'Edit ${name[0].toLowerCase()}${name.substring(1)}';
  }

  String? _name(BuildContext context) {
    final at = _at;
    if (at == null) return null;
    if (at.isRoot) return 'Note before the first move';
    final node = widget.session.tree?.nodeAt(at);
    if (node == null) return null;
    final number = moveNumberLabel(node, startsLine: true);
    return 'Note on ${displaySan(context, '$number ${node.san}')}';
  }

  /// A waiting box has no words on screen to scroll.
  static Widget _bars(
    BuildContext context, {
    required bool shown,
    required Widget child,
  }) {
    final bars = ScrollbarTheme.of(context);
    return ScrollbarTheme(
      data: shown
          ? bars
          : bars.copyWith(thickness: const WidgetStatePropertyAll(0)),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // In the strip it is right over it, in the moves.
    final introduction = widget.search ? _introduction : '';
    final open = _open;
    final grows = open && !widget.search;
    final label = _label(context);
    final style = widget.search ? readingProseText : text.bodyMedium;
    final field = CallbackShortcuts(
      bindings: AppKey.commitComment.bind(_commit),
      child: Semantics(
        label: _at?.isRoot ?? true ? 'Chapter notes' : 'Move notes',
        child: TextField(
          controller: _controller,
          focusNode: _focus,
          enabled: _at != null,
          // The board shows another move than the one these words are for.
          readOnly: widget.session.handEditsWait,
          // A box of one line would take the line breaks out of what is
          // pasted in it, so the waiting one is a page a line high.
          minLines: grows ? 1 : null,
          maxLines: grows ? _typedLines : null,
          expands: !grows,
          textAlignVertical: TextAlignVertical.top,
          style: open ? style : style?.copyWith(color: Colors.transparent),
          // On the border while there are words in the box; until it is
          // typed in, the name is what the box shows.
          decoration: InputDecoration(
            isDense: true,
            border: const OutlineInputBorder(),
            labelText: open ? label : null,
            floatingLabelBehavior: FloatingLabelBehavior.always,
          ),
        ),
      ),
    );
    // One stack either way: taken apart, the field would lose the keys that
    // have just come to it.
    final box = Stack(
      alignment: AlignmentDirectional.centerStart,
      fit: widget.search ? StackFit.expand : StackFit.loose,
      children: [
        SizedBox(
          height: open ? null : rowExtent(context, columnSearchHeight),
          child: _bars(context, shown: open, child: field),
        ),
        if (!open && label != null)
          IgnorePointer(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.m),
              child: Text(
                label,
                style: text.bodySmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (introduction.isNotEmpty) ...[
          Text('Before this move', style: text.labelSmall),
          const SizedBox(height: Space.xs),
          Text(
            introduction,
            style: text.bodySmall?.copyWith(fontStyle: FontStyle.italic),
          ),
          const SizedBox(height: Space.s),
        ],
        if (widget.search) Expanded(child: box) else box,
      ],
    );
  }
}

/// The words of one note as they are typed. A note still being typed in goes
/// on at its end.
final class _Words extends TextEditingController {
  _Words(String words) : super.fromValue(at(words));

  static TextEditingValue at(String words) => TextEditingValue(
    text: words,
    selection: TextSelection.collapsed(offset: words.length),
  );

  /// Tells the box its history starts with these words, which it otherwise
  /// first notes when they change.
  void begin() => notifyListeners();
}

/// The document a path of the session's is a path into: the file and, for
/// one shown a game at a time, the game.
typedef _Document = (int, String?, int?);

_Document _documentOf(DocumentSession session) =>
    (session.generation, session.source?.section, session.game);
