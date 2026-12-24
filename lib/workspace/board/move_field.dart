import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chess/fen.dart';
import '../../chess/typed_move.dart';
import '../../ui/app_keys.dart';
import '../../ui/listening_state.dart';
import '../../ui/theme.dart';

/// The typed-move field's words and focus.
///
/// The window keeps one for the life of the workspace instead of the field
/// keeping its own: the field under the board is built anew as a lesson
/// takes the board and gives it back, and keys reach it from outside the
/// field — a move's first letter from a lesson that is asking for one.
final class MoveEntry {
  final words = TextEditingController();
  final problem = ValueNotifier<String?>(null);
  final focus = FocusNode(debugLabel: 'move field');
  Fen? _position;
  bool _played = false;

  /// The letters typed before the move they are for is asked for, and what
  /// they were typed in.
  String _ahead = '';
  Object? _aheadIn;

  /// The entry survives board widgets; notation belongs to its position.
  /// What was typed since a move was [played] is for the position it led to.
  void follow(Fen fen) {
    final next = _played;
    _played = false;
    if (_position == fen) return;
    _position = fen;
    if (next) return;
    words.clear();
    problem.value = null;
  }

  /// The words were a move, which is now played: they go, and the next ones
  /// are the next move's, even those typed before the board shows it.
  void played() {
    _played = true;
    words.clear();
  }

  /// [character] after the words, and the focus in the field, as if it had
  /// been typed there.
  void type(String character) {
    focus.requestFocus();
    final text = words.text + character;
    words.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// A [character] of the move [asked] waits for: typed at once while the
  /// board shows [at], where it is to be played, and held until then while
  /// that is still on its way.
  void typeFor(Object asked, String character, {required Fen? at}) {
    if (at != null && (_position == null || _position == at)) {
      keepAhead(null);
      return type(character);
    }
    keepAhead(asked);
    _aheadIn = asked;
    _ahead += character;
  }

  /// Lets go of what was typed ahead for anything but [asked].
  void keepAhead(Object? asked) {
    if (_aheadIn == asked) return;
    _ahead = '';
    _aheadIn = null;
  }

  /// The board takes a move: what was typed ahead is typed now, up to the
  /// move it names. The rest waits for the one after.
  void _typeHeld() {
    while (_ahead.isNotEmpty && !_played) {
      final next = _ahead[0];
      _ahead = _ahead.substring(1);
      type(next);
    }
  }

  void dispose() {
    problem.dispose();
    words.dispose();
    focus.dispose();
  }
}

/// A move typed instead of played on the board: SAN or UCI, played the
/// moment the words name one legal move and could not go on to name
/// another (see [readTypedMove]).
///
/// The move goes to [onMove], the way a move made on the board goes, so a
/// typed move is saved, taken back and judged as a dragged one is. Enter
/// plays what the words still leave; Esc clears them and gives the keys
/// back to whatever had them before. Words no move is written as turn the
/// field the error colour; a submitted refusal explains what to change.
class MoveField extends StatefulWidget {
  const MoveField({
    super.key,
    required this.entry,
    required this.fen,
    required this.onMove,
  });

  final MoveEntry entry;

  /// The position on the board, which the words are read in.
  final Fen fen;

  /// Where a move goes, as UCI; null while the board takes none, which
  /// leaves the field read-only.
  final ValueChanged<String>? onMove;

  @override
  State<MoveField> createState() => _MoveFieldState();
}

class _MoveFieldState extends State<MoveField> with ListeningState<MoveField> {
  /// Enter found no move in the words; the next change forgets it.
  bool _refused = false;

  /// The words as last heard, so a caret moving is not a change.
  String _heard = '';

  TextEditingController get _words => widget.entry.words;

  @override
  void initState() {
    super.initState();
    _followBoard();
    _heard = _words.text;
  }

  /// Puts the entry in step with the board once the frame is built. The
  /// words and the problem under them are shown by others too — the problem
  /// beside the field, the words by a replaced board's field not yet gone —
  /// and none of them can be told while the window is being built.
  void _followBoard() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Words typed for another position mean nothing in this one; those
      // typed ahead for it are read now that it is here.
      widget.entry.follow(widget.fen);
      if (widget.onMove != null) widget.entry._typeHeld();
      if (_words.text.isNotEmpty) {
        _heard = '';
        changed();
      }
      // A board that stops taking moves gives the keys back.
      final focus = widget.entry.focus;
      if (widget.onMove == null && focus.hasFocus) {
        _words.clear();
        focus.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
      }
    });
  }

  @override
  Listenable listenableOf(MoveField widget) => widget.entry.words;

  @override
  void didUpdateWidget(MoveField old) {
    // Another field's words are where this one starts, not a change.
    if (old.entry != widget.entry) _heard = widget.entry.words.text;
    super.didUpdateWidget(old);
    _followBoard();
  }

  /// Heard on the controller rather than from the field, so words a lesson
  /// types in from outside are read the same as keys pressed here.
  @override
  void changed() {
    final text = _words.text;
    if (text == _heard) return;
    _heard = text;
    widget.entry.problem.value = null;
    if (_refused) setState(() => _refused = false);
    if (readTypedMove(widget.fen, text) case Resolved(:final uci)) _play(uci);
  }

  void _play(String uci) {
    final onMove = widget.onMove;
    if (onMove == null) return;
    widget.entry.played();
    onMove(uci);
  }

  void _entered(String text) {
    final uci = enteredMove(widget.fen, text);
    if (uci != null && widget.onMove != null) return _play(uci);
    setState(() => _refused = text.trim().isNotEmpty);
    widget.entry.problem.value = !_refused
        ? null
        : widget.onMove == null
        ? 'Moves are unavailable right now.'
        : readTypedMove(widget.fen, text) is StillTyping
        ? 'Specify the full move, such as Ngf3.'
        : 'That move is not legal here.';
  }

  /// A letter of a move goes into the words here rather than by way of the
  /// system's text input. That keeps a copy of the words of its own and is
  /// told of a cleared field only afterwards: letters typed meanwhile, the
  /// next move's, were lost.
  bool _typed(KeyEvent event) {
    final letter = event is KeyUpEvent ? null : event.character;
    final keys = HardwareKeyboard.instance;
    if (letter == null ||
        widget.onMove == null ||
        !_oneCharacter.hasMatch(letter) ||
        keys.isControlPressed ||
        keys.isMetaPressed ||
        keys.isAltPressed) {
      return false;
    }
    final TextEditingValue(:text, :selection) = _words.value;
    final at = selection.isValid
        ? selection
        : TextSelection.collapsed(offset: text.length);
    final words = at.textBefore(text) + letter + at.textAfter(text);
    if (words.length <= _longestMove) {
      _words.value = TextEditingValue(
        text: words,
        selection: TextSelection.collapsed(offset: at.start + 1),
      );
    }
    return true;
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (_typed(event)) return KeyEventResult.handled;
    if (!AppKey.clearMove.accepts(event)) return KeyEventResult.ignored;
    _words.clear();
    widget.entry.focus.unfocus(
      disposition: UnfocusDisposition.previouslyFocusedChild,
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _key,
      child: Tooltip(
        message: 'Type a move',
        child: ValueListenableBuilder(
          valueListenable: _words,
          builder: (context, value, _) {
            final wrong =
                _refused ||
                (value.text.isNotEmpty &&
                    readTypedMove(widget.fen, value.text) is NoMatch);
            final line = wrong
                ? theme.colorScheme.error
                : theme.colorScheme.outline;
            return TextField(
              controller: _words,
              focusNode: widget.entry.focus,
              readOnly: widget.onMove == null,
              // A letter typed on the lesson is in the words already when
              // the focus comes; the next one goes after it.
              selectAllOnFocus: false,
              onSubmitted: _entered,
              // Without this the field lets go of the focus on Enter; the
              // next move is typed into it too.
              onEditingComplete: () {},
              autocorrect: false,
              enableSuggestions: false,
              inputFormatters: [
                FilteringTextInputFormatter.allow(_moveCharacters),
                LengthLimitingTextInputFormatter(_longestMove),
              ],
              style: monoText.copyWith(
                color: wrong ? theme.colorScheme.error : null,
              ),
              decoration: InputDecoration(
                isDense: true,
                // The box's name on its border, as every field has.
                labelText: 'Move',
                floatingLabelBehavior: FloatingLabelBehavior.always,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: Space.s,
                  vertical: Space.s,
                ),
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: line),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(
                    color: wrong ? line : theme.colorScheme.primary,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// What a move can be written with: SAN and UCI letters, digits, and the
  /// marks the reading ignores. Space is a key, never a word here.
  static final _moveCharacters = RegExp(r'[a-hA-HKkQqRrNnOox0-9=+#!?:-]');
  static final _oneCharacter = RegExp('^${_moveCharacters.pattern}\$');

  /// `exd8=Q+!` is eight; nothing a move is written as is longer.
  static const _longestMove = 8;
}

/// A stable full-width line below board controls, also announced on refusal.
class MoveFeedback extends StatelessWidget {
  const MoveFeedback({super.key, required this.entry});
  final MoveEntry entry;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: moveFeedbackHeight,
    child: ValueListenableBuilder(
      valueListenable: entry.problem,
      builder: (context, problem, _) => Semantics(
        liveRegion: true,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            problem ?? '',
            maxLines: 2,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        ),
      ),
    ),
  );
}
