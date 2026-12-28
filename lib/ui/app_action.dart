import 'package:flutter/widgets.dart';

/// The top bar's menus, in the order they stand in. File, Board and View
/// mean the same in every mode; the ones between are named for what the
/// mode works on, and a mode has one of them at most.
enum TopMenu {
  file('File'),
  board('Board'),
  repertoire('Repertoire'),
  study('Study'),
  game('Game'),
  puzzle('Puzzle'),
  player('Player'),
  group('Group'),
  view('View');

  const TopMenu(this.label);

  final String label;
}

/// One thing the user can ask for by name: a menu entry, a button and a
/// key are ways to the same [run].
///
/// The shell gathers these from the workspace and the mode showing for the
/// top bar's menus. An action with no [run] is shown but cannot be taken now;
/// one that cannot be taken for a long time is left out by whoever offers it.
@immutable
final class AppAction {
  const AppAction(
    this.label,
    this.run, {
    this.shortcut,
    this.menu,
    this.icon,
    this.alternatives = const [],
  });

  final String label;

  /// Contextual destinations for actions that open a workspace tool.
  final List<AppAction> alternatives;

  /// Optional familiar symbol; the action keeps its text label.
  final IconData? icon;
  final VoidCallback? run;

  /// The key, in the words a tooltip uses: `Ctrl+S`, `F`. Null when none.
  final String? shortcut;

  /// The top bar's menu it is in; null for one offered elsewhere, as in a
  /// row's right-click menu.
  final TopMenu? menu;
}

/// [description] with the key that does it after it — `Flip board (F)` —
/// the way every control with a key says so in its tooltip; [description]
/// alone when there is no key.
String withKey(String description, String? key) =>
    key == null ? description : '$description ($key)';
