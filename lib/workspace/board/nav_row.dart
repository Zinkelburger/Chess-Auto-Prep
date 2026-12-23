import 'package:flutter/material.dart';

import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../document/document_session.dart';

/// The four buttons under the moves that walk the line: start, back,
/// forward, end. Each says its key, because each has one. Off while a lesson
/// has the board: the line is not on it.
class NavRow extends StatelessWidget {
  const NavRow({
    super.key,
    required this.session,
    this.book,
    this.bookRoom = false,
    this.leading,
    this.leadingWidth = navSwitchWidth,
  });

  final DocumentSession session;

  /// Before the buttons, at the row's start: `Read | Edit`, where the mode
  /// has one.
  final Widget? leading;

  /// The room [leading] takes at the normal text size.
  final double leadingWidth;

  /// Whether the opening book shows under the moves; its button leads the
  /// row, as Lichess's does, where the layout offers it.
  final ValueNotifier<bool>? book;

  /// Whether the book button's place is kept without a [book], so the arrows
  /// stay where they are when a layout that has one comes back.
  final bool bookRoom;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final buttons = SizedBox(height: navRowHeight, child: _buttons());
      final leading = this.leading;
      if (leading == null) return buttons;
      final before = Container(
        height: navRowHeight,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: Space.m),
        child: leading,
      );
      return LayoutBuilder(
        builder: (context, constraints) {
          final needed =
              MediaQuery.textScalerOf(context).scale(leadingWidth) +
              navButtonWidth * (book == null && !bookRoom ? 4 : 5);
          return constraints.maxWidth < needed
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [before, buttons],
                )
              : Row(
                  children: [
                    before,
                    Expanded(child: buttons),
                  ],
                );
        },
      );
    },
  );

  Widget _buttons() {
    final open = session.chapter != null && !session.cursorStays;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        if (book case final book?)
          Flexible(
            child: ValueListenableBuilder<bool>(
              valueListenable: book,
              builder: (context, open, _) => ToolButton(
                icon: open ? AppIcons.bookOpen : AppIcons.book,
                tooltip: open
                    ? 'Hide the opening book'
                    : 'Show the opening book under the moves',
                selected: open,
                onPressed: () => book.value = !open,
              ),
            ),
          ),
        if (book == null && bookRoom)
          const Flexible(
            child: Visibility(
              visible: false,
              maintainState: true,
              maintainAnimation: true,
              maintainSize: true,
              child: ToolButton(
                icon: AppIcons.book,
                tooltip: '',
                onPressed: null,
              ),
            ),
          ),
        _button(
          AppIcons.first,
          AppKey.start.tip('Start'),
          open,
          session.cursor.toStart,
        ),
        _button(
          AppIcons.previous,
          AppKey.back.tip('Back'),
          open,
          session.cursor.back,
        ),
        _button(
          AppIcons.next,
          AppKey.forward.tip('Forward'),
          open,
          session.cursor.forward,
        ),
        _button(
          AppIcons.last,
          AppKey.end.tip('End'),
          open,
          session.cursor.toEnd,
        ),
      ],
    );
  }

  /// One of the row's equal shares: a pane dragged to its narrowest has a
  /// little less than the buttons' own width.
  Widget _button(IconData icon, String tooltip, bool on, VoidCallback run) =>
      Flexible(
        child: ToolButton(
          icon: icon,
          tooltip: tooltip,
          onPressed: on ? run : null,
        ),
      );
}
