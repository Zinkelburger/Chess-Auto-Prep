import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app_action.dart';

/// Where a key does what it says.
enum KeyPlace {
  window('Window'),
  board('Board and moves'),
  squares('Chessboard square focus'),
  tabs('Focused tabs and list rows'),
  comment('Comment box'),
  moveBox('Typed move'),
  trainer('Training'),
  bughouse('Bughouse');

  const KeyPlace(this.label);

  final String label;
}

/// Every key the app answers to, in one list: the handlers bind these keys,
/// the tooltips name them and Settings ▸ Shortcuts lists them, so the three
/// cannot disagree. A new key is a value here, bound where it is handled
/// with [bind] or [accepts].
///
/// Ctrl bindings carry a Cmd twin for macOS; the first key of each is the
/// one a tooltip names.
enum AppKey {
  moveActions('Actions for the focused move', KeyPlace.board, [
    SingleActivator(LogicalKeyboardKey.f10, shift: true),
    SingleActivator(LogicalKeyboardKey.contextMenu),
  ]),
  // The window: the shell binds these over every mode.
  settings('Settings', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.comma, control: true),
    SingleActivator(LogicalKeyboardKey.comma, meta: true),
  ]),
  openFile('Open PGN file', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.keyO, control: true),
    SingleActivator(LogicalKeyboardKey.keyO, meta: true),
  ]),
  paste('Paste PGN or FEN', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.keyV, control: true),
    SingleActivator(LogicalKeyboardKey.keyV, meta: true),
  ]),
  analysisBoard('New analysis tab', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.keyN, control: true),
    SingleActivator(LogicalKeyboardKey.keyN, meta: true),
  ]),
  fullScreen('Full screen', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.f11),
  ]),

  /// The row of tabs over every mode.
  newTab('New tab', KeyPlace.window, [
    SingleActivator(
      LogicalKeyboardKey.keyT,
      control: true,
      includeRepeats: false,
    ),
    SingleActivator(LogicalKeyboardKey.keyT, meta: true, includeRepeats: false),
  ]),
  reopenTab('Reopen closed tab', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.keyT, control: true, shift: true),
    SingleActivator(LogicalKeyboardKey.keyT, meta: true, shift: true),
  ]),
  nextTab('Next tab', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.tab, control: true),
    SingleActivator(LogicalKeyboardKey.pageDown, control: true),
  ]),
  previousTab('Previous tab', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true),
    SingleActivator(LogicalKeyboardKey.pageUp, control: true),
  ]),

  /// The first eight in the row, and 9 for its last, as in a browser.
  goToTab('Go to that tab, 9 the last', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.digit1, control: true),
    SingleActivator(LogicalKeyboardKey.digit2, control: true),
    SingleActivator(LogicalKeyboardKey.digit3, control: true),
    SingleActivator(LogicalKeyboardKey.digit4, control: true),
    SingleActivator(LogicalKeyboardKey.digit5, control: true),
    SingleActivator(LogicalKeyboardKey.digit6, control: true),
    SingleActivator(LogicalKeyboardKey.digit7, control: true),
    SingleActivator(LogicalKeyboardKey.digit8, control: true),
    SingleActivator(LogicalKeyboardKey.digit9, control: true),
    SingleActivator(LogicalKeyboardKey.digit1, meta: true),
    SingleActivator(LogicalKeyboardKey.digit2, meta: true),
    SingleActivator(LogicalKeyboardKey.digit3, meta: true),
    SingleActivator(LogicalKeyboardKey.digit4, meta: true),
    SingleActivator(LogicalKeyboardKey.digit5, meta: true),
    SingleActivator(LogicalKeyboardKey.digit6, meta: true),
    SingleActivator(LogicalKeyboardKey.digit7, meta: true),
    SingleActivator(LogicalKeyboardKey.digit8, meta: true),
    SingleActivator(LogicalKeyboardKey.digit9, meta: true),
  ], named: 'Ctrl+1–9'),
  closeTab('Close tab', KeyPlace.window, [
    SingleActivator(
      LogicalKeyboardKey.keyW,
      control: true,
      includeRepeats: false,
    ),
    SingleActivator(LogicalKeyboardKey.keyW, meta: true, includeRepeats: false),
  ]),
  historyBack('Back to the last place', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true),
  ]),
  historyForward('Forward again', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.arrowRight, alt: true),
  ]),
  play('Play the game; show the puzzle solution', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.space),
  ]),
  nextGame('Next game or puzzle', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.arrowDown),
  ]),
  previousGame('Previous game or puzzle', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.arrowUp),
  ]),

  /// Bound by Flutter's dialog route rather than [bind]: every dialog
  /// closes on it. Listed so its close button and Shortcuts name it.
  closeDialog('Close the dialog', KeyPlace.window, [
    SingleActivator(LogicalKeyboardKey.escape),
  ]),

  squareLeft('Explore left', KeyPlace.squares, [
    SingleActivator(LogicalKeyboardKey.arrowLeft),
  ]),
  squareRight('Explore right', KeyPlace.squares, [
    SingleActivator(LogicalKeyboardKey.arrowRight),
  ]),
  squareUp('Explore up', KeyPlace.squares, [
    SingleActivator(LogicalKeyboardKey.arrowUp),
  ]),
  squareDown('Explore down', KeyPlace.squares, [
    SingleActivator(LogicalKeyboardKey.arrowDown),
  ]),
  squareChoose('Select piece or destination', KeyPlace.squares, [
    SingleActivator(LogicalKeyboardKey.enter),
    SingleActivator(LogicalKeyboardKey.space),
  ]),
  squareClear('Clear selected piece', KeyPlace.squares, [
    SingleActivator(LogicalKeyboardKey.escape),
  ]),
  focusMenu('Open the tab or row menu', KeyPlace.tabs, [
    SingleActivator(LogicalKeyboardKey.f10, shift: true),
    SingleActivator(LogicalKeyboardKey.contextMenu),
  ]),

  // The workspace: the board, the moves and the card beside them.
  back('Back one move', KeyPlace.board, [
    SingleActivator(LogicalKeyboardKey.arrowLeft),
  ]),
  forward('Forward one move', KeyPlace.board, [
    SingleActivator(LogicalKeyboardKey.arrowRight),
  ]),
  start('To the start', KeyPlace.board, [
    SingleActivator(LogicalKeyboardKey.home),
    SingleActivator(LogicalKeyboardKey.pageUp),
  ]),
  end('To the end', KeyPlace.board, [
    SingleActivator(LogicalKeyboardKey.end),
    SingleActivator(LogicalKeyboardKey.pageDown),
  ]),
  enterVariation('Into the variation at the cursor', KeyPlace.board, [
    SingleActivator(LogicalKeyboardKey.enter),
    SingleActivator(LogicalKeyboardKey.numpadEnter),
  ]),
  leave('Out of the variation, edit strip or sitting', KeyPlace.board, [
    SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false),
  ]),
  flip('Flip board', KeyPlace.board, [
    SingleActivator(LogicalKeyboardKey.keyF),
  ]),

  /// Listed for the player to find. The letters are no keys of their own:
  /// `MoveEntry` reads a move's first one, whatever the keyboard's layout.
  typeMove('Play a move by typing it', KeyPlace.board, [], named: 'e4, Nf3'),

  /// The box a move is typed in, before its first letter: F is a letter
  /// there from the start.
  moveBox('Go to the move box', KeyPlace.board, [
    SingleActivator(LogicalKeyboardKey.tab),
  ]),
  undo('Undo', KeyPlace.board, [
    SingleActivator(LogicalKeyboardKey.keyZ, control: true),
    SingleActivator(LogicalKeyboardKey.keyZ, meta: true),
  ]),
  redo('Redo', KeyPlace.board, [
    SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true),
    SingleActivator(LogicalKeyboardKey.keyY, control: true),
    SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true),
    SingleActivator(LogicalKeyboardKey.keyY, meta: true),
  ]),
  save('Save', KeyPlace.board, [
    SingleActivator(LogicalKeyboardKey.keyS, control: true),
    SingleActivator(LogicalKeyboardKey.keyS, meta: true),
  ]),
  commitComment('Finish the comment', KeyPlace.comment, [
    SingleActivator(LogicalKeyboardKey.enter, control: true),
    SingleActivator(LogicalKeyboardKey.enter, meta: true),
  ]),
  playMove('Play the typed move', KeyPlace.moveBox, [
    SingleActivator(LogicalKeyboardKey.enter),
    SingleActivator(LogicalKeyboardKey.numpadEnter),
  ]),
  clearMove('Put the typed move away', KeyPlace.moveBox, [
    SingleActivator(LogicalKeyboardKey.escape),
  ]),

  nextStep('Next', KeyPlace.trainer, [
    SingleActivator(LogicalKeyboardKey.space),
  ]),
  skipLine('Skip this line', KeyPlace.trainer, [
    SingleActivator(LogicalKeyboardKey.arrowDown),
  ]),
  leaveLesson('Back to lines', KeyPlace.trainer, [
    SingleActivator(LogicalKeyboardKey.escape),
  ]),

  /// Again, Hard, Good, Easy, in that order.
  rate('Rate the review', KeyPlace.trainer, [
    SingleActivator(LogicalKeyboardKey.digit1),
    SingleActivator(LogicalKeyboardKey.digit2),
    SingleActivator(LogicalKeyboardKey.digit3),
    SingleActivator(LogicalKeyboardKey.digit4),
  ], named: '1–4'),

  stepBack('Step back', KeyPlace.bughouse, [
    SingleActivator(LogicalKeyboardKey.arrowLeft),
  ]),
  stepForward('Step forward', KeyPlace.bughouse, [
    SingleActivator(LogicalKeyboardKey.arrowRight),
  ]),
  firstMove('To the first move', KeyPlace.bughouse, [
    SingleActivator(LogicalKeyboardKey.home),
    SingleActivator(LogicalKeyboardKey.pageUp),
  ]),
  lastMove('To the last move', KeyPlace.bughouse, [
    SingleActivator(LogicalKeyboardKey.end),
    SingleActivator(LogicalKeyboardKey.pageDown),
  ]),
  flipBoards('Flip the boards', KeyPlace.bughouse, [
    SingleActivator(LogicalKeyboardKey.keyF),
  ]),
  closePreview('Close the preview', KeyPlace.bughouse, [
    SingleActivator(LogicalKeyboardKey.escape),
  ]);

  const AppKey(this.action, this.place, this.keys, {this._named});

  /// The keys a text field has no use for, so they are the window's while
  /// one has the caret too: a search does not have to be left to open a file.
  static const _whileTyping = {
    openFile,
    settings,
    fullScreen,
    newTab,
    reopenTab,
    goToTab,
    nextTab,
    previousTab,
    closeTab,
  };

  /// Whether [event] is one of the window's keys that work while typing.
  static bool worksWhileTyping(KeyEvent event) =>
      _whileTyping.any((key) => key.accepts(event));

  /// What the key does, as the Shortcuts list says it.
  final String action;
  final KeyPlace place;
  final List<ShortcutActivator> keys;
  final String? _named;

  /// The key in the words a tooltip uses: `Ctrl+S`, `F`, `←`.
  String get label => _named ?? keyName(keys.first);

  /// Every key that does it, without the macOS twins: `Home / PgUp`.
  String get allLabels =>
      _named ??
      {
        for (final key in keys)
          if (key is! SingleActivator || !key.meta) keyName(key),
      }.join(' / ');

  /// [description] with this key after it: `Flip board (F)`.
  String tip(String description) => withKey(description, label);

  /// Each of the keys, doing [run].
  Map<ShortcutActivator, T> bind<T>(T run) => {
    for (final key in keys) key: run,
  };

  /// Whether [event] is one of the keys.
  bool accepts(KeyEvent event) =>
      keys.any((key) => key.accepts(event, HardwareKeyboard.instance));
}

/// [key] as a person writes it: modifiers first, then the key.
String keyName(ShortcutActivator key) => switch (key) {
  SingleActivator() => [
    if (key.control) 'Ctrl',
    if (key.meta) 'Cmd',
    if (key.alt) 'Alt',
    if (key.shift) 'Shift',
    _keyNames[key.trigger] ?? key.trigger.keyLabel,
  ].join('+'),
  CharacterActivator(:final character) => character,
  _ => '$key',
};

final _keyNames = {
  LogicalKeyboardKey.arrowLeft: '←',
  LogicalKeyboardKey.arrowRight: '→',
  LogicalKeyboardKey.arrowUp: '↑',
  LogicalKeyboardKey.arrowDown: '↓',
  LogicalKeyboardKey.escape: 'Esc',
  LogicalKeyboardKey.enter: 'Enter',
  LogicalKeyboardKey.numpadEnter: 'Enter',
  LogicalKeyboardKey.space: 'Space',
  LogicalKeyboardKey.pageUp: 'PgUp',
  LogicalKeyboardKey.pageDown: 'PgDn',
  LogicalKeyboardKey.home: 'Home',
  LogicalKeyboardKey.end: 'End',
  LogicalKeyboardKey.tab: 'Tab',
  LogicalKeyboardKey.comma: ',',
};
