import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chess/players/player.dart';
import '../../chess/tactics/game_ids.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';

/// One person's usernames on one [site] while they are edited. One is the
/// text in the box; of several, each is a chip beside it.
final class SiteAccounts extends ChangeNotifier {
  SiteAccounts(this.site, Player? player)
    : _before = [
        if (player != null)
          for (final account in player.accounts)
            if (account.site == site) account.username,
      ] {
    if (_before.length == 1) {
      box.text = _before.single;
    } else {
      chips = [..._before];
    }
    _length = box.text.length;
    focus.addListener(notifyListeners);
  }

  final GameSite site;
  final List<String> _before;
  final box = TextEditingController();
  final focus = FocusNode();
  List<String> chips = [];

  /// Why what is in the box is no username.
  String? problem;

  /// How much the box held at the last change.
  int _length = 0;

  List<String> get _all => [
    ...chips,
    if (box.text.trim() case final typed
        when typed.isNotEmpty && !_has(usernameIn(typed)))
      usernameIn(typed),
  ];

  bool _has(String name) =>
      chips.any((chip) => chip.toLowerCase() == name.toLowerCase());

  bool get edited => !const ListEquality<String>().equals(_all, _before);

  /// As a player's record keeps them: `alexk, alex2`.
  String get text => _all.join(', ');

  static final _username = RegExp(r'^[A-Za-z0-9_-]+$');
  static final _breaks = RegExp(r'[,;\s]+');

  /// A comma or a space after a username makes a chip of it, and the box is
  /// ready for another; a profile's address pasted is its username.
  void typed(String text) {
    problem = null;
    final pasted = text.length > _length + 1;
    final parts = text.trimLeft().split(_breaks);
    if (parts.length > 1) {
      final rest = parts.removeLast();
      final wrong = <String>[];
      for (final part in parts.map(usernameIn).where((p) => p.isNotEmpty)) {
        if (!_username.hasMatch(part)) {
          wrong.add(part);
        } else if (!_has(part)) {
          chips.add(part);
        }
      }
      _put([...wrong, usernameIn(rest)].join(' ').trim());
      if (wrong.isNotEmpty) problem = _refusal;
    } else if (pasted && usernameIn(text) != text) {
      _put(usernameIn(text));
    }
    _length = box.text.length;
    notifyListeners();
  }

  void _put(String text) => box.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );

  String get _refusal => 'Not a ${site.label} username.';

  void remove(String chip) {
    chips.remove(chip);
    notifyListeners();
  }

  /// The last chip back in the empty box, to be typed on or taken away.
  bool takeBack() {
    if (box.text.isNotEmpty || chips.isEmpty) return false;
    _put(chips.removeLast());
    _length = box.text.length;
    notifyListeners();
    return true;
  }

  /// Whether it can be saved. What was there before is, whatever it is.
  bool check() {
    problem = !edited || _all.every(_username.hasMatch) ? null : _refusal;
    notifyListeners();
    return problem == null;
  }

  @override
  void dispose() {
    box.dispose();
    focus.dispose();
    super.dispose();
  }
}

/// The box of a person's usernames on one site, named for the site.
class AccountsBox extends StatelessWidget {
  const AccountsBox(this.accounts, {super.key});

  final SiteAccounts accounts;

  KeyEventResult _key(FocusNode _, KeyEvent event) =>
      event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.backspace &&
          accounts.takeBack()
      ? KeyEventResult.handled
      : KeyEventResult.ignored;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: accounts,
    builder: (context, _) => _decorated(context),
  );

  Widget _decorated(BuildContext context) {
    final chips = accounts.chips;
    return GestureDetector(
      onTap: accounts.focus.requestFocus,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: accounts.site.label,
          errorText: accounts.problem,
        ),
        // As a text field has it, so that the names stand on one line.
        baseStyle: Theme.of(context).textTheme.bodyLarge,
        isFocused: accounts.focus.hasFocus,
        isEmpty: chips.isEmpty && accounts.box.text.isEmpty,
        child: chips.isEmpty
            ? _box(context)
            : Wrap(
                spacing: Space.s,
                runSpacing: Space.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final chip in chips) _chip(context, chip),
                  SizedBox(
                    width: accountTypedWidth * textScaleOf(context),
                    child: _box(context),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _box(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _key,
    child: Semantics(
      label: accounts.site.label,
      child: TextField(
        controller: accounts.box,
        focusNode: accounts.focus,
        onChanged: accounts.typed,
        decoration: const InputDecoration.collapsed(hintText: null),
      ),
    ),
  );

  Widget _chip(BuildContext context, String name) => InputChip(
    label: Text(name),
    labelStyle: bodySmallInk(Theme.of(context)),
    // As low as a line of the box, which then does not grow for a chip.
    visualDensity: const VisualDensity(horizontal: -2, vertical: -4),
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: EdgeInsets.zero,
    labelPadding: const EdgeInsets.only(left: Space.s),
    deleteButtonTooltipMessage: 'Remove $name',
    onDeleted: () => accounts.remove(name),
  );
}
