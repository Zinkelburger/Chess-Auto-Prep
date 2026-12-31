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
/// screen the move is so the board can hang under it.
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

/// Floats a small board over [child] while [preview] has one to show, as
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
/// everything while there is one: right under the hovered move, where the eye
/// is already ([previewPlace]). It takes no pointer, so the moves it covers can
/// still be pointed at. [child] is laid out as if it were not there.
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
    final size = widget.size;
    final at = previewPlace(
      move: widget.anchor(preview),
      size: size,
      window: MediaQuery.sizeOf(context),
    );
    return Positioned(
      left: at.dx,
      top: at.dy,
      width: size.width,
      height: size.height,
      // Its own squares set it off from the page; an outline would only be one
      // more line over the moves.
      child: IgnorePointer(
        child: Material(
          type: MaterialType.transparency,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: widget.builder(context, preview),
          ),
        ),
      ),
    );
  }
}

/// Where the top left corner of something [size] big goes in [window]: right
/// under the hovered [move], starting where it starts, or over it where the
/// window has no room below.
Offset previewPlace({
  required Rect move,
  required Size size,
  required Size window,
}) {
  final under = move.bottom + previewBoardGap;
  final fits = under + size.height <= window.height - Space.s;
  final last = window.width - size.width - Space.s;
  return Offset(
    move.left.clamp(Space.s, max(Space.s, last)),
    fits ? under : max(Space.s, move.top - size.height - previewBoardGap),
  );
}
