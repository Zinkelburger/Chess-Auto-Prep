import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chess/fen.dart';
import '../../chess/typed_move.dart';
import '../../ui/app_keys.dart';
import '../../ui/listening_state.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';

/// The move being typed: its words, its focus and whether its box is up.
///
/// The window keeps one for the life of the workspace instead of the box
/// keeping its own: the board is built anew as a lesson takes it and gives it
/// back, and the keys come from outside the box — a move's first letter typed
/// on the board, on a list, or on a lesson that is asking for one.
final class MoveEntry {
  MoveEntry() {
    focus.addListener(_focusMoved);
  }

  final words = TextEditingController();
  final focus = FocusNode(debugLabel: 'typed move');

  /// Whether the box is up: from a move's first letter, or the key that asks
  /// for it ([ask]), until the move is played, its words are gone, or the keys
  /// go elsewhere.
  final open = ValueNotifier(false);
  late final Listenable _changes = Listenable.merge([words, open]);

  /// The box in the window, the position it reads the words in, and whether
  /// that board takes a move now.
  _MoveFieldState? _board;
  Fen? _position;
  bool _takesMoves = false;
  bool _played = false;

  /// Whether a move was just played and the board is not built with it yet:
  /// what is typed meanwhile is the next move's, and waits in [_ahead].
  bool _settling = false;

  /// When the last key was typed here, and when the one that played the move
  /// was, until another key is pressed; then the key that ended it.
  Duration? _keyAt;
  Duration? _playedAt;
  LogicalKeyboardKey? _endedBy;

  /// How long after a move is played Enter or Space still belongs to it.
  static const _endOfMove = Duration(seconds: 1);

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
    if (!next) close();
  }

  /// The words were a move, which is now played: the box goes with them, and
  /// the next letters are the next move's, even those typed before the board
  /// shows it.
  void played() {
    _played = true;
    _settling = true;
    _playedAt = _keyAt;
    close();
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _settling = false;
        _board?._settled();
        // With no board to type them on they are for none.
        if (!_settling && _aheadIn == null) _ahead = '';
      })
      ..ensureVisualUpdate();
  }

  /// Whether [event] is the Enter or the Space a player ends a move with out
  /// of habit. The move was played at its last letter, so there is nothing
  /// left for the key to do, least of all walk into a variation, start the
  /// game playing or show a puzzle's solution.
  bool ends(KeyEvent event) {
    if (event is KeyUpEvent) return false;
    if (event is KeyRepeatEvent && event.logicalKey == _endedBy) return true;
    final at = _playedAt;
    _playedAt = null;
    _endedBy = null;
    if (at == null ||
        event.timeStamp - at >= _endOfMove ||
        !AppKey.playMove.accepts(event) && !AppKey.play.accepts(event)) {
      return false;
    }
    _endedBy = event.logicalKey;
    return true;
  }

  /// Puts the box away and gives the keys back to whatever had them.
  void close() {
    if (!open.value) return;
    open.value = false;
    words.clear();
    focus.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
  }

  /// The keys gone to nobody are a window left for another: they come back
  /// to the box with it, which has to be there still, or to nobody at all.
  void _focusMoved() {
    final manager = FocusManager.instance;
    if (focus.hasFocus || manager.primaryFocus == manager.rootScope) return;
    close();
  }

  /// The box up with the keys in it before anything is typed; false while
  /// the board takes no move. Up already, it keeps its words.
  bool ask() {
    if (!_takesMoves) return false;
    open.value = true;
    focus.requestFocus();
    return true;
  }

  /// Whether the box has the keys and no words: the arrows have no caret to
  /// move there and stay the board's.
  bool get waits => focus.hasFocus && words.text.isEmpty;

  /// Whether an F pressed now may be a move's first letter. The position is
  /// not known while the last move is on its way to the board.
  bool get mayStartWithF {
    final position = _position;
    return _takesMoves &&
        position != null &&
        (_settling || readTypedMove(position, 'f') is! NoMatch);
  }

  /// [character] after the words, in the box, which it brings up.
  void type(String character) {
    if (_settling) {
      _ahead += character;
      return;
    }
    open.value = true;
    focus.requestFocus();
    final text = words.text + character;
    if (text.length > _longestMove) return;
    words.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// Whether [event], pressed where nothing is being written, types a move:
  /// its first letter brings the box up, and what comes before the box has
  /// the keys goes into it too. F is the board's ([takesAfterF]).
  bool takes(KeyEvent event) {
    if (!_takesMoves) return false;
    if (open.value && AppKey.clearMove.accepts(event)) {
      close();
      return true;
    }
    final letter = _characterOf(event);
    if (letter == null) return false;
    if (!open.value &&
        !(_settling && _ahead.isNotEmpty) &&
        (event is! KeyDownEvent || !_firstCharacter.hasMatch(letter))) {
      return false;
    }
    _keyAt = event.timeStamp;
    type(letter);
    return true;
  }

  /// Whether [event] makes the F pressed just before it the first letter of
  /// a move (`f4`, `fxe5`) rather than the key that flips the board, which
  /// [turnBack] calls off or undoes before the move is played on it.
  bool takesAfterF(KeyEvent event, {required VoidCallback turnBack}) {
    final position = _position;
    final letter = _characterOf(event);
    if (!_takesMoves ||
        position == null ||
        event is! KeyDownEvent ||
        letter == null ||
        !_afterF.hasMatch(letter) ||
        !_settling && readTypedMove(position, 'f$letter') is NoMatch) {
      return false;
    }
    _keyAt = event.timeStamp;
    turnBack();
    type('f');
    type(letter);
    return true;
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
    while (_ahead.isNotEmpty && !_settling) {
      final next = _ahead[0];
      _ahead = _ahead.substring(1);
      type(next);
    }
  }

  void dispose() {
    focus.removeListener(_focusMoved);
    open.dispose();
    words.dispose();
    focus.dispose();
  }
}

/// What a move can be written with: SAN and UCI letters, digits, and the
/// marks the reading ignores. Space is a key, never a word here.
final _moveCharacters = RegExp(r'[a-hA-HKkQqRrNnOox0-9=+#!?:-]');
final _oneCharacter = RegExp('^${_moveCharacters.pattern}\$');

/// What a move starts with, but for the f that flips the board.
final _firstCharacter = RegExp(r'^[a-eghA-EGHKkQqRrNnOo0]$');
final _afterF = RegExp(r'^[a-h1-8x]$');

/// `exd8=Q+!` is eight; nothing a move is written as is longer.
const _longestMove = 8;

/// The character of a move [event] types, null for any other key.
String? _characterOf(KeyEvent event) {
  final letter = event is KeyUpEvent ? null : event.character;
  final keys = HardwareKeyboard.instance;
  return letter == null ||
          !_oneCharacter.hasMatch(letter) ||
          keys.isControlPressed ||
          keys.isMetaPressed ||
          keys.isAltPressed
      ? null
      : letter;
}

/// A move typed instead of played on the board: SAN or UCI, played the
/// moment the words name one legal move and could not go on to name
/// another (see [readTypedMove]).
///
/// Always on the board that takes the moves, and nothing to see until one is
/// being typed: then a box holds the words, with why they are no move
/// beside them. The move goes to [onMove], the way a move made on the board
/// goes, so a typed move is saved, taken back and judged as a dragged one is.
/// Enter plays what the words still leave; Esc, and the focus going elsewhere,
/// put the box away.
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

  /// Where a move goes, as UCI; null while the board takes none.
  final ValueChanged<String>? onMove;

  @override
  State<MoveField> createState() => _MoveFieldState();
}

class _MoveFieldState extends State<MoveField> with ListeningState<MoveField> {
  /// Enter found more than one move in the words; the next change forgets it.
  bool _entered = false;

  /// The words as last heard, so a caret moving is not a change.
  String _heard = '';

  TextEditingController get _words => widget.entry.words;

  @override
  void initState() {
    super.initState();
    _heard = _words.text;
    _takeBoard();
    _followBoard();
  }

  /// The entry's keys are for this board from now on.
  void _takeBoard() {
    widget.entry
      .._board = this
      .._takesMoves = widget.onMove != null;
  }

  @override
  void dispose() {
    final entry = widget.entry;
    // The board that replaced this one may be there already.
    if (entry._board == this) {
      entry
        .._board = null
        .._takesMoves = false;
    }
    super.dispose();
  }

  /// Puts the entry in step with the board once the frame is built, as
  /// nobody can be told of its words while the window is being built.
  void _followBoard() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
  }

  void _follow() {
    final entry = widget.entry;
    // After a move just played, the board is followed once it is there.
    if (!mounted || entry._settling) return;
    // Words typed for another position mean nothing in this one; those
    // typed ahead for it are read now that it is here.
    entry.follow(widget.fen);
    // A board that stops taking moves gives the keys back.
    if (widget.onMove == null) return entry.close();
    entry._typeHeld();
    if (_words.text.isEmpty) return;
    _heard = '';
    changed();
  }

  /// The frame after a move was played: the board has it, or shows what it
  /// did because the move was refused or is still being judged.
  void _settled() {
    if (!mounted) return;
    if (widget.entry._position != widget.fen) return _follow();
    if (widget.onMove != null) widget.entry._typeHeld();
  }

  @override
  Listenable listenableOf(MoveField widget) => widget.entry._changes;

  @override
  void didUpdateWidget(MoveField old) {
    // Another entry's words are where this one starts, not a change.
    if (old.entry != widget.entry) _heard = widget.entry.words.text;
    super.didUpdateWidget(old);
    _takeBoard();
    _followBoard();
  }

  /// Heard on the controller rather than from the text field, so letters
  /// typed from outside are read the same as keys pressed in the box.
  @override
  void changed() {
    final text = _words.text;
    if (text != _heard) {
      _heard = text;
      _entered = false;
      if (text.isEmpty) widget.entry.close();
      if (readTypedMove(widget.fen, text) case Resolved(:final uci)) {
        _play(uci);
      }
    }
    if (mounted) setState(() {});
  }

  void _play(String uci) {
    final onMove = widget.onMove;
    if (onMove == null) return;
    widget.entry.played();
    onMove(uci);
  }

  void _enter(String text) {
    final uci = enteredMove(widget.fen, text);
    if (uci != null) return _play(uci);
    setState(() => _entered = true);
  }

  /// Why the words are not played: no move is written so, or Enter found
  /// several. Null while they may still become one.
  String? get _problem => switch (readTypedMove(widget.fen, _words.text)) {
    NoMatch() => 'That move is not legal here.',
    StillTyping() when _entered => 'Specify the full move, such as Ngf3.',
    _ => null,
  };

  /// A letter of a move goes into the words here rather than by way of the
  /// system's text input. That keeps a copy of the words of its own and is
  /// told of a cleared field only afterwards: letters typed meanwhile, the
  /// next move's, were lost.
  bool _typed(KeyEvent event) {
    final letter = _characterOf(event);
    if (letter == null || widget.onMove == null) return false;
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
    widget.entry._keyAt = event.timeStamp;
    if (_typed(event)) return KeyEventResult.handled;
    if (AppKey.playMove.accepts(event)) {
      if (_words.text.isNotEmpty) _enter(_words.text);
    } else if (AppKey.clearMove.accepts(event)) {
      widget.entry.close();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.entry.open.value) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final problem = _problem;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _key,
      child: Material(
        color: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Space.s),
          side: BorderSide(
            color: problem == null ? scheme.outline : scheme.error,
          ),
        ),
        child: Container(
          // As high as the row under it, which it covers whole.
          constraints: const BoxConstraints(minHeight: navRowHeight),
          padding: const EdgeInsets.symmetric(
            horizontal: Space.m,
            vertical: Space.xs,
          ),
          child: Row(
            children: [
              SizedBox(
                width: moveFieldWidth * textScaleOf(context),
                child: Semantics(label: 'Typed move', child: _box(theme)),
              ),
              if (problem != null)
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      problem,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _box(ThemeData theme) => TextField(
    controller: _words,
    focusNode: widget.entry.focus,
    // The first letter is in the words already when the focus comes; the
    // next one goes after it.
    selectAllOnFocus: false,
    onSubmitted: _enter,
    // A press elsewhere gives the keys back to what had them, as Esc does; by
    // itself the field gives them to nobody, and a lesson lost its own.
    onTapOutside: (_) => widget.entry.close(),
    // Without this the field lets go of the focus on Enter, and with it of
    // the words that were refused.
    onEditingComplete: () {},
    autocorrect: false,
    enableSuggestions: false,
    inputFormatters: [
      FilteringTextInputFormatter.allow(_moveCharacters),
      LengthLimitingTextInputFormatter(_longestMove),
    ],
    style: monoText,
    decoration: InputDecoration(
      isDense: true,
      hintText: AppKey.typeMove.label,
      contentPadding: const EdgeInsets.symmetric(vertical: Space.xs),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
    ),
  );
}
