import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import 'dialog_content.dart';
import 'theme.dart';

/// White and Black as two whole buttons side by side, each with a disc of its
/// colour; the [value] is filled. A click on either answers.
class SideChoice extends StatelessWidget {
  const SideChoice({super.key, this.value, required this.onChanged});

  /// The one chosen; null while neither is.
  final Side? value;
  final ValueChanged<Side> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (final side in Side.values) ...[
        if (side != Side.values.first) const SizedBox(width: Space.m),
        Expanded(child: _button(context, side)),
      ],
    ],
  );

  Widget _button(BuildContext context, Side side) {
    final scheme = Theme.of(context).colorScheme;
    final chosen = side == value;
    return Semantics(
      selected: chosen,
      child: OutlinedButton(
        onPressed: () => onChanged(side),
        style: OutlinedButton.styleFrom(
          backgroundColor: chosen ? scheme.secondaryContainer : null,
          side: BorderSide(
            color: chosen ? scheme.primary : scheme.outline,
            width: chosen ? 2 : 1,
          ),
          padding: const EdgeInsets.all(Space.m),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SideDisc(side),
            const SizedBox(width: Space.s),
            Flexible(
              child: Text(
                side == Side.white ? 'White' : 'Black',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A disc in the colour of [side]'s pieces, outlined so that it shows on any
/// ground.
class SideDisc extends StatelessWidget {
  const SideDisc(this.side, {super.key});

  final Side side;

  @override
  Widget build(BuildContext context) => Container(
    width: IconSize.menu,
    height: IconSize.menu,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: side == Side.white ? resultBarDrawInk : resultBarBlack,
      border: Border.all(color: Theme.of(context).colorScheme.outline),
    ),
  );
}

/// Asks for a side with one click on it; null when the user backs out.
Future<Side?> showSideDialog(BuildContext context, {required String title}) =>
    showDialog<Side>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: DialogContent(
          child: SideChoice(
            onChanged: (side) => Navigator.of(context).pop(side),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
