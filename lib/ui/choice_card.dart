import 'package:flutter/material.dart';

import 'theme.dart';

/// One of a few answers as a whole button, enclosed on every side: the
/// [chosen] one is filled with a thicker accent outline, so that which can be
/// clicked and which is picked are both seen at once.
class ChoiceCard extends StatelessWidget {
  const ChoiceCard({
    super.key,
    required this.chosen,
    required this.onPressed,
    required this.child,
  });

  final bool chosen;

  /// Null shows the answer but does not let it be picked.
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      selected: chosen,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: chosen ? scheme.secondaryContainer : null,
          side: BorderSide(
            color: chosen ? scheme.primary : scheme.outline,
            width: chosen ? 2 : 1,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.all(Space.m),
        ),
        child: child,
      ),
    );
  }
}
