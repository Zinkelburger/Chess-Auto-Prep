import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../chess/pgn/game_tree.dart';
import '../../ui/app_icons.dart';
import '../../ui/theme.dart';
import '../board/preview_target.dart';

/// A piece of a variation beside the rule that runs down it. With [onFold]
/// the rule folds the variation away, and its first piece has the mark that
/// says so, the one named button of the variation. The pieces of one
/// variation light their rule together, told by [pointed].
class LineFrame extends StatelessWidget {
  const LineFrame({
    super.key,
    required this.line,
    required this.begins,
    required this.ends,
    required this.pointed,
    required this.onPoint,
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
  final ValueListenable<NodePath?> pointed;

  /// Told as the pointer comes to a rule, and null as it leaves it.
  final ValueChanged<NodePath?> onPoint;
  final ValueChanged<NodePath>? onFold;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fold = onFold;
    final rule = fold == null
        ? DecoratedBox(decoration: _rule(context, lit: false))
        : PreviewRegion(
            cursor: SystemMouseCursors.click,
            onHover: (_) => onPoint(line),
            onLeave: () => onPoint(null),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: !begins,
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
            padding: const EdgeInsets.only(left: variationIndent),
            child: child,
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: variationIndent,
            child: fold != null && begins
                ? MergeSemantics(
                    child: Semantics(
                      button: true,
                      label: _foldLabel,
                      child: rule,
                    ),
                  )
                : rule,
          ),
        ],
      ),
    );
  }

  static const _foldLabel = 'Fold this line';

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
        message: _foldLabel,
        excludeFromSemantics: true,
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
