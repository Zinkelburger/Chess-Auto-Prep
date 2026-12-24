import 'dart:async';
import 'dart:math';

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show Move, Side;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../chess/fen.dart';
import '../../ui/listening_state.dart';
import '../../ui/theme.dart';

/// What the small board under a hovered engine move shows: the position
/// after the move, the move itself for the highlight, and where on the
/// screen the move is so the board can sit level with it.
final class LinePreview {
  const LinePreview({
    required this.fen,
    required this.lastMove,
    required this.anchor,
  });

  final Fen fen;

  /// As UCI.
  final String lastMove;

  /// The hovered move's box, in screen coordinates.
  final Rect anchor;
}

/// Floats a small board beside [child] while [preview] has one to show, as
/// [FloatingPreview] does.
class LinePreviewOverlay extends StatelessWidget {
  const LinePreviewOverlay({
    super.key,
    required this.preview,
    required this.orientation,
    required this.child,
  });

  final ValueListenable<LinePreview?> preview;
  final Side orientation;
  final Widget child;

  @override
  Widget build(BuildContext context) => FloatingPreview<LinePreview>(
    preview: preview,
    anchor: (preview) => preview.anchor,
    size: const Size.square(previewBoardSize),
    builder: (context, preview) => StaticChessboard(
      size: previewBoardSize,
      orientation: orientation,
      fen: preview.fen.value,
      lastMove: Move.parse(preview.lastMove),
      settings: BoardTheme.of(context).previewSettings,
    ),
    child: child,
  );
}

/// What a floated board shows while the pointer rests on a move: set once
/// the pointer has stayed [previewDelay] on it, cleared as it leaves. A
/// pane hands it to a [FloatingPreview] and disposes it with itself, which
/// also drops a rest still being timed. A move gone from the screen may say
/// the pointer left it after that, which changes nothing.
final class HoverPreview<T extends Object> extends ValueNotifier<T?> {
  HoverPreview() : super(null);

  Timer? _settle;
  bool _disposed = false;

  /// What [shown] answers goes up once the pointer has rested; a [rest] or
  /// [leave] before then replaces it. An answer of null shows nothing.
  void rest(T? Function() shown) {
    if (_disposed) return;
    _settle?.cancel();
    _settle = Timer(previewDelay, () {
      if (shown() case final preview?) value = preview;
    });
  }

  /// The pointer left: the board goes, and a rest still being timed too.
  void leave() {
    if (_disposed) return;
    _settle?.cancel();
    value = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _settle?.cancel();
    super.dispose();
  }
}

/// Floats what [builder] makes of [preview]'s value, [size] big, over
/// everything while there is one, inside a margin and a 1px outline: beside
/// [child] and level with the hovered move, so it covers neither the line
/// being read nor the moves about to be ([previewPlace]). It takes no
/// pointer. [child] is laid out as if it were not there.
class FloatingPreview<T extends Object> extends StatefulWidget {
  const FloatingPreview({
    super.key,
    required this.preview,
    required this.anchor,
    required this.size,
    required this.builder,
    required this.child,
  });

  final ValueListenable<T?> preview;

  /// The hovered move's box, in screen coordinates.
  final Rect Function(T value) anchor;
  final Size size;
  final Widget Function(BuildContext context, T value) builder;
  final Widget child;

  @override
  State<FloatingPreview<T>> createState() => _FloatingPreviewState<T>();
}

class _FloatingPreviewState<T extends Object> extends State<FloatingPreview<T>>
    with ListeningState<FloatingPreview<T>> {
  final _portal = OverlayPortalController();

  @override
  Listenable listenableOf(FloatingPreview<T> widget) => widget.preview;

  @override
  void changed() {
    if (widget.preview.value == null) {
      _portal.hide();
    } else if (_portal.isShowing) {
      setState(() {});
    } else {
      _portal.show();
    }
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: _floating,
      child: widget.child,
    );
  }

  Widget _floating(BuildContext context) {
    final preview = widget.preview.value;
    if (preview == null) return const SizedBox.shrink();
    final size = widget.size + const Offset(2 * Space.xs, 2 * Space.xs);
    final pane = this.context.findRenderObject()! as RenderBox;
    final at = previewPlace(
      move: widget.anchor(preview),
      pane: pane.localToGlobal(Offset.zero) & pane.size,
      size: size,
      window: MediaQuery.sizeOf(context),
    );
    return Positioned(
      left: at.dx,
      top: at.dy,
      width: size.width,
      height: size.height,
      child: IgnorePointer(
        // Flat, as every surface is: an outline sets it off, not a shadow,
        // and a margin, as it often floats over another board.
        child: Material(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(color: Theme.of(context).colorScheme.outline),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(Space.xs),
            child: widget.builder(context, preview),
          ),
        ),
      ),
    );
  }
}

/// Where the top left corner of something [size] big goes in [window]: to the
/// left of [pane], where the board it is about usually is, or to its right
/// when the left has no room, level with [move] in it. With room on neither
/// side it goes under the move, or over it at the bottom of the window.
Offset previewPlace({
  required Rect move,
  required Rect pane,
  required Size size,
  required Size window,
}) {
  double within(double at, double extent, double room) =>
      at.clamp(Space.s, max(Space.s, room - extent - Space.s));
  final level = within(
    move.center.dy - size.height / 2,
    size.height,
    window.height,
  );
  final left = pane.left - previewBoardGap - size.width;
  if (left >= Space.s) return Offset(left, level);
  final right = pane.right + previewBoardGap;
  if (right + size.width <= window.width - Space.s) return Offset(right, level);
  final under = move.bottom + previewBoardGap;
  final fits = under + size.height <= window.height - Space.s;
  return Offset(
    within(move.center.dx - size.width / 2, size.width, window.width),
    fits ? under : max(0, move.top - size.height - previewBoardGap),
  );
}
