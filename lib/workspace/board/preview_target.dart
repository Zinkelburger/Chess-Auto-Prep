import 'package:flutter/material.dart';

import '../../ui/move_notation.dart';
import '../../ui/theme.dart';

/// A move that says when the pointer comes to rest on it, with its box on
/// the screen, for the board floated beside it; and when the pointer leaves
/// it, or it goes from under the pointer, which the framework does not say.
///
/// With [moved] only a pointer that moved counts: in a page that scrolls as
/// the arrow keys walk it, the moves passing under a still one float nothing.
class PreviewRegion extends StatefulWidget {
  const PreviewRegion({
    super.key,
    required this.onHover,
    required this.onLeave,
    this.moved = false,
    this.cursor = MouseCursor.defer,
    required this.child,
  });

  final ValueChanged<Rect> onHover;

  /// May come once the frame that took this away is done, when whoever is
  /// told can be gone too.
  final VoidCallback onLeave;
  final bool moved;
  final MouseCursor cursor;
  final Widget child;

  @override
  State<PreviewRegion> createState() => _PreviewRegionState();
}

class _PreviewRegionState extends State<PreviewRegion> {
  bool _over = false;

  void _hover() {
    if (_over) return;
    _over = true;
    final box = context.findRenderObject()! as RenderBox;
    // As it is drawn: a move in a line of text is enlarged with it.
    widget.onHover(
      MatrixUtils.transformRect(
        box.getTransformTo(null),
        Offset.zero & box.size,
      ),
    );
  }

  void _leave() {
    if (!_over) return;
    _over = false;
    widget.onLeave();
  }

  /// Before the next frame's pointer is placed, so a move that comes up in
  /// this one's stead floats its own board after.
  @override
  void dispose() {
    if (_over) {
      final gone = widget.onLeave;
      WidgetsBinding.instance.addPostFrameCallback((_) => gone());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: widget.cursor,
    onEnter: widget.moved ? null : (_) => _hover(),
    onHover: (_) => _hover(),
    onExit: (_) => _leave(),
    child: widget.child,
  );
}

/// A row or a move that says when the pointer comes to rest on it, and goes
/// there when clicked. A pointer left on the table points at nothing: the
/// rows the arrow keys or a click bring up under it stay quiet until it
/// moves.
class PreviewTarget extends StatelessWidget {
  const PreviewTarget({
    super.key,
    required this.onHover,
    required this.onLeave,
    required this.onTap,
    this.token = false,
    required this.child,
  });

  /// Called with this target's box, for the board to sit level with.
  final ValueChanged<Rect> onHover;
  final VoidCallback onLeave;
  final VoidCallback onTap;

  /// A move in a line rather than a table's row: the pointer's tint is the
  /// move's own, with rounded corners.
  final bool token;
  final Widget child;

  @override
  Widget build(BuildContext context) => PreviewRegion(
    onHover: onHover,
    onLeave: onLeave,
    moved: true,
    child: InkWell(
      onTap: onTap,
      borderRadius: token ? moveTokenRadius : null,
      hoverColor: token ? hoverTint : null,
      child: child,
    ),
  );
}

/// One move of a line, as the engine and the bughouse lab write them: what
/// goes before it muted, the move in the text colour, bold when [strong].
/// Without [onTap] it is muted and does nothing.
class LineMoveToken extends StatelessWidget {
  const LineMoveToken({
    super.key,
    required this.label,
    required this.san,
    required this.height,
    this.strong = false,
    required this.onHover,
    required this.onLeave,
    this.onTap,
  });

  final String label;
  final String san;
  final double height;
  final bool strong;
  final ValueChanged<Rect> onHover;
  final VoidCallback onLeave;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Padding(
      padding: const EdgeInsets.symmetric(horizontal: tightInset),
      // As wide as its text, or the row's loose width would be taken.
      child: Center(
        widthFactor: 1,
        child: Text.rich(
          TextSpan(
            children: [
              if (label.isNotEmpty)
                TextSpan(
                  text: '$label ',
                  style: moveNumberGap(
                    monoText,
                  ).copyWith(color: scheme.onSurfaceVariant),
                ),
              TextSpan(text: displaySan(context, san)),
            ],
          ),
          style: monoText.copyWith(
            color: onTap == null ? scheme.onSurfaceVariant : scheme.onSurface,
            fontWeight: strong ? FontWeight.w600 : null,
          ),
        ),
      ),
    );
    final tap = onTap;
    return SizedBox(
      height: height,
      child: tap == null
          ? text
          : PreviewTarget(
              onHover: onHover,
              onLeave: onLeave,
              onTap: tap,
              token: true,
              child: text,
            ),
    );
  }
}
