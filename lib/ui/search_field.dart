import 'package:flutter/material.dart';

import 'app_icons.dart';
import 'app_keys.dart';
import 'theme.dart';

/// The one search input: a magnifier, the words typed into it, and a clear
/// action once there is something to clear.
///
/// It rebuilds itself from the controller, so the clear button appears and
/// goes without the screen around it having to know the text. Esc clears the
/// words, and with none gives the keys back to whatever had them; in a dialog
/// it closes the dialog, as everywhere in one.
class SearchField extends StatelessWidget {
  const SearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.label,
    this.autofocus = false,
    this.onSubmitted,
  });

  final TextEditingController controller;

  /// Accessible name and hover help, such as `Search repertoires`.
  final String hint;

  /// The box's name on its border, where what it searches does not follow
  /// from the list under it.
  final String? label;

  final ValueChanged<String> onChanged;

  final bool autofocus;

  /// What the enter key does, when the screen has something for it to do.
  final ValueChanged<String>? onSubmitted;

  void _clear() {
    controller.clear();
    onChanged('');
  }

  KeyEventResult _key(BuildContext context, KeyEvent event) {
    if (!AppKey.leave.accepts(event) || ModalRoute.of(context) is PopupRoute) {
      return KeyEventResult.ignored;
    }
    if (controller.text.isNotEmpty) {
      _clear();
      return KeyEventResult.handled;
    }
    FocusManager.instance.primaryFocus?.unfocus(
      disposition: UnfocusDisposition.previouslyFocusedChild,
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: controller,
      builder: (context, value, _) => Tooltip(
        message: hint,
        child: Semantics(
          label: hint,
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, event) => _key(context, event),
            child: TextField(
              controller: controller,
              autofocus: autofocus,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              // The body size, not a text field's own larger one: the box sits in
              // a column of rows and must not be the loudest thing in it.
              style: Theme.of(context).textTheme.bodyMedium,
              decoration: InputDecoration(
                isDense: true,
                labelText: label,
                floatingLabelBehavior: FloatingLabelBehavior.always,
                prefixIcon: const Icon(AppIcons.search, size: IconSize.action),
                suffixIcon: value.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(AppIcons.close, size: IconSize.menu),
                        tooltip: 'Clear search',
                        onPressed: _clear,
                      ),
                border: const OutlineInputBorder(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
