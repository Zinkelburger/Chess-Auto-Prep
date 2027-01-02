import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chess/players/found_player.dart';
import '../../ui/list_row.dart';
import '../../ui/listening_state.dart';
import '../../ui/theme.dart';
import 'name_search.dart';

/// The `Name` box of a player, with the people [search] finds for what is
/// typed in a list under it, over whatever is there. The arrow keys walk
/// the list and Enter picks; with none walked to, Enter is the dialog's, so
/// a name typed by hand never becomes somebody else.
class NameBox extends StatefulWidget {
  const NameBox({
    super.key,
    required this.controller,
    required this.search,
    required this.onPick,
    required this.validator,
  });

  final TextEditingController controller;
  final NameSearch search;
  final ValueChanged<FoundPlayer> onPick;
  final FormFieldValidator<String> validator;

  @override
  State<NameBox> createState() => _NameBoxState();
}

class _NameBoxState extends State<NameBox> with ListeningState<NameBox> {
  final _focus = FocusNode();
  final _list = OverlayPortalController();
  final _under = LayerLink();
  final _scroll = ScrollController();

  /// The row walked to; null for none.
  FoundPlayer? _at;

  /// Put away with Escape, until something else is typed.
  bool _away = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(changed);
  }

  @override
  void dispose() {
    stopListening();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Listenable listenableOf(NameBox widget) => widget.search;

  List<FoundPlayer> get _found => widget.search.players;

  @override
  void changed() {
    if (!mounted) return;
    final shows =
        _focus.hasFocus &&
        !_away &&
        (_found.isNotEmpty || widget.search.message != null);
    final at = _at;
    setState(() {
      // The later answer may have the same person in another row, with more
      // known of them.
      _at = shows && at != null
          ? _found.where((player) => _same(player, at)).firstOrNull
          : null;
    });
    shows ? _list.show() : _list.hide();
  }

  /// Whether [a] and [b] go by one number in either register.
  static bool _same(FoundPlayer a, FoundPlayer b) =>
      a.usChessId != null && a.usChessId == b.usChessId ||
      a.fideId != null && a.fideId == b.fideId;

  void _typed(String text) {
    _away = false;
    widget.search.typed(text);
  }

  void _pick(FoundPlayer player) {
    widget.search.clear();
    widget.onPick(player);
  }

  /// Walks [by] rows, off the top back into the box.
  void _walk(int by) {
    final to = (_at == null ? -1 : _found.indexOf(_at!)) + by;
    if (to >= _found.length) return;
    setState(() => _at = to < 0 ? null : _found[to]);
    if (to >= 0) {
      revealRow(
        _scroll,
        to,
        count: _found.length,
        extent: rowExtent(context, foundRowHeight),
      );
    }
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (!_list.isShowing || event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _walk(1);
      case LogicalKeyboardKey.arrowUp:
        _walk(-1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter
          when _at != null:
        _pick(_at!);
      case LogicalKeyboardKey.escape:
        _away = true;
        changed();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => OverlayPortal(
      controller: _list,
      overlayChildBuilder: (context) => CompositedTransformFollower(
        link: _under,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomLeft,
        offset: const Offset(0, Space.xs),
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: box.maxWidth,
            // Clicked, it is part of the box, which keeps the keys.
            child: TextFieldTapRegion(child: _panel(context)),
          ),
        ),
      ),
      child: CompositedTransformTarget(
        link: _under,
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _key,
          child: TextFormField(
            controller: widget.controller,
            focusNode: _focus,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Name'),
            onChanged: _typed,
            validator: widget.validator,
          ),
        ),
      ),
    ),
  );

  Widget _panel(BuildContext context) {
    final theme = Theme.of(context);
    final extent = rowExtent(context, foundRowHeight);
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(readingCardRadius),
        side: BorderSide(color: theme.colorScheme.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: _found.isEmpty
          ? SizedBox(
              // As tall as a row, which covers the box under it whole.
              height: extent,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.l),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    widget.search.message ?? '',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ),
            )
          : ConstrainedBox(
              constraints: BoxConstraints(maxHeight: extent * foundRowsShown),
              child: Scrollbar(
                controller: _scroll,
                thumbVisibility: _found.length > foundRowsShown,
                child: ListView.builder(
                  controller: _scroll,
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  itemExtent: extent,
                  itemCount: _found.length,
                  itemBuilder: (context, i) => _FoundRow(
                    _found[i],
                    walkedTo: _found[i] == _at,
                    last: i == _found.length - 1,
                    onPick: () => _pick(_found[i]),
                  ),
                ),
              ),
            ),
    );
  }
}

/// `Hikaru Nakamura   GM   2846` over `US Chess 12641216 · FIDE 2016192 ·
/// NY`, with a hairline to the next.
class _FoundRow extends StatelessWidget {
  const _FoundRow(
    this.player, {
    required this.walkedTo,
    required this.last,
    required this.onPick,
  });

  final FoundPlayer player;
  final bool walkedTo, last;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall;
    return Semantics(
      button: true,
      selected: walkedTo,
      child: InkWell(
        onTap: onPick,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Space.l),
          decoration: BoxDecoration(
            color: walkedTo ? theme.colorScheme.secondaryContainer : null,
            border: last
                ? null
                : Border(bottom: BorderSide(color: theme.dividerColor)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      player.name,
                      style: theme.textTheme.bodyMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  for (final fact in [?player.title, '${player.rating ?? ''}'])
                    if (fact.isNotEmpty) ...[
                      const SizedBox(width: Space.m),
                      Text(fact, style: muted),
                    ],
                ],
              ),
              Text(
                player.facts,
                style: muted,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
