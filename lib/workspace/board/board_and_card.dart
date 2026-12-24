import 'dart:math';

import 'package:flutter/material.dart';

import '../../ui/listening_state.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../action_layout.dart';
import 'board_room.dart';

/// The board and the card beside it, with the gutter between them as the
/// divider. Until it is dragged the board has its [startingBoardWidth];
/// after that the share the layout keeps. Pixel minima keep both usable as
/// the window changes.
class BoardAndCard extends StatefulWidget {
  const BoardAndCard({
    super.key,
    required this.board,
    required this.card,
    this.layout,
    required this.engineAsks,
  });

  final ActionLayout? layout;

  /// The room the engine asks for under the board; 0 where it is not there.
  final double engineAsks;

  final WidgetBuilder board;
  final WidgetBuilder card;

  @override
  State<BoardAndCard> createState() => BoardAndCardState();
}

class BoardAndCardState extends State<BoardAndCard>
    with ListeningState<BoardAndCard> {
  /// What the divider was dragged to; null until it is.
  double? _share;
  int _columns = 1;

  @override
  Listenable? listenableOf(BoardAndCard widget) => widget.layout;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(BoardAndCard oldWidget) {
    if (oldWidget.layout != widget.layout) _follow();
    super.didUpdateWidget(oldWidget);
  }

  void _follow() {
    _share = widget.layout?.boardFraction;
    _columns = widget.layout?.columns ?? 1;
  }

  @override
  void changed() => setState(_follow);

  void _resize(double? share) {
    setState(() => _share = share?.clamp(0.2, 0.8));
    widget.layout?.resizeBoard(_share);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final width = room.maxWidth;
      final minimum = min(
        boardPaneMinWidth,
        width * boardPaneMinWidth / (boardPaneMinWidth + readingPaneMinWidth),
      );
      final maximum = width - min(readingPaneMinWidth, width - minimum);
      final wanted = switch (_share) {
        final share? => width * share,
        null => startingBoardWidth(
          room.biggest,
          engineAsks: widget.engineAsks,
          columns: _columns,
          scale: textScaleOf(context),
        ),
      };
      final first = wanted.clamp(minimum, maximum);
      final share = width == 0 ? 0.5 : first / width;
      return Stack(
        children: [
          Row(
            children: [
              SizedBox(
                key: const ValueKey('board-area'),
                width: first,
                child: widget.board(context),
              ),
              Expanded(child: widget.card(context)),
            ],
          ),
          Positioned(
            left: first - Space.l,
            top: 0,
            bottom: 0,
            width: Space.l,
            child: Semantics(
              label: 'Board width',
              onIncrease: () => _resize(share + 0.05),
              onDecrease: () => _resize(share - 0.05),
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: GestureDetector(
                  key: const ValueKey('board-card-divider'),
                  behavior: HitTestBehavior.opaque,
                  onDoubleTap: () => _resize(null),
                  onHorizontalDragUpdate: width == 0
                      ? null
                      : (drag) => _resize(
                          (first + drag.delta.dx).clamp(minimum, maximum) /
                              width,
                        ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
