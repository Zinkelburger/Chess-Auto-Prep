import 'package:flutter/material.dart';

import '../../chess/pgn/game_tree.dart';
import '../../ui/app_icons.dart';
import '../../ui/theme.dart';

/// A piece of a variation beside the rule that runs down it. With [onFold]
/// the rule folds the variation away, and its first piece has the mark that
/// says so. The pieces of one variation light their rule together, told by
/// [pointed].
class LineFrame extends StatelessWidget {
  const LineFrame({
    super.key,
    required this.line,
    required this.begins,
    required this.ends,
    required this.pointed,
    required this.onFold,
    required this.child,
  });

  /// The variation's first move.
  final NodePath line;

  /// Whether this is the first piece of the variation, and the last: it is
  /// set apart from what is around it there.
  final bool begins;
  final bool ends;

  /// The variation whose rule the pointer is on.
  final ValueNotifier<NodePath?> pointed;
  final ValueChanged<NodePath>? onFold;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fold = onFold;
    final rule = fold == null
        ? DecoratedBox(decoration: _rule(context, lit: false))
        : MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => pointed.value = line,
            onExit: (_) {
              if (pointed.value == line) pointed.value = null;
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => fold(line),
              child: ValueListenableBuilder(
                valueListenable: pointed,
                builder: (context, at, _) => DecoratedBox(
                  decoration: _rule(context, lit: at == line),
                  child: begins ? _mark(context, lit: at == line) : null,
                ),
              ),
            ),
          );
    return Padding(
      padding: EdgeInsets.only(
        top: begins ? Space.xs : 0,
        bottom: ends ? Space.xs : 0,
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: variationIndent + 1),
            child: child,
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: variationIndent + 1,
            child: rule,
          ),
        ],
      ),
    );
  }

  static BoxDecoration _rule(BuildContext context, {required bool lit}) {
    final scheme = Theme.of(context).colorScheme;
    return BoxDecoration(
      border: Border(
        left: BorderSide(color: lit ? scheme.onSurfaceVariant : scheme.outline),
      ),
    );
  }

  /// In the middle of the first line of moves.
  Widget _mark(BuildContext context, {required bool lit}) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.topCenter,
      child: Tooltip(
        message: 'Fold this line',
        child: SizedBox(
          height: MediaQuery.textScalerOf(
            context,
          ).scale(readingProseText.fontSize! * readingProseText.height!),
          child: Icon(
            AppIcons.expanded,
            size: variationIndent,
            color: lit ? scheme.onSurface : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
