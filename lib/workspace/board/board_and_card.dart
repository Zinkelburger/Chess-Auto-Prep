import 'dart:math';

import 'package:flutter/material.dart';

import '../../ui/listening_state.dart';
import '../../ui/theme.dart';
import '../action_layout.dart';

/// The board and reading card share the width recorded by the layout.
/// Pixel minima keep both usable as the window changes; the current mode
/// supplies their content without replacing the retained layout owner.
class BoardAndCard extends StatefulWidget {
  const BoardAndCard({
    super.key,
    required this.board,
    required this.card,
    this.layout,
    this.boardWidth,
  });

  final ActionLayout? layout;

  /// How wide the board's side has to be for the largest board a room this
  /// high takes. Until the divider is dragged the board's side is that wide,
  /// between [defaultBoardFraction] and half the room; null keeps it at
  /// [defaultBoardFraction].
  final double Function(double height)? boardWidth;

  final WidgetBuilder board;
  final WidgetBuilder card;

  @override
  State<BoardAndCard> createState() => BoardAndCardState();
}

class BoardAndCardState extends State<BoardAndCard>
    with ListeningState<BoardAndCard> {
  double _share = defaultBoardFraction;

  @override
  Listenable? listenableOf(BoardAndCard widget) => widget.layout;

  @override
  void initState() {
    super.initState();
    _share = widget.layout?.boardFraction ?? defaultBoardFraction;
  }

  @override
  void didUpdateWidget(BoardAndCard oldWidget) {
    if (oldWidget.layout != widget.layout) {
      _share = widget.layout?.boardFraction ?? defaultBoardFraction;
    }
    super.didUpdateWidget(oldWidget);
  }

  @override
  void changed() =>
      setState(() => _share = widget.layout?.boardFraction ?? _share);

  void _resize(double share) {
    setState(() => _share = share.clamp(0.2, 0.8));
    widget.layout?.resizeBoard(_share);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final width = max(0.0, room.maxWidth - paneDividerWidth);
      final minimum = min(
        boardPaneMinWidth,
        width * boardPaneMinWidth / (boardPaneMinWidth + readingPaneMinWidth),
      );
      final maximum = width - min(readingPaneMinWidth, width - minimum);
      final fit = _share == defaultBoardFraction ? widget.boardWidth : null;
      final wanted = fit == null
          ? width * _share
          : fit(room.maxHeight).clamp(width * _share, width / 2);
      final first = wanted.clamp(minimum, maximum);
      final share = width == 0 ? _share : first / width;
      return Stack(
        children: [
          Row(
            children: [
              SizedBox(
                key: const ValueKey('board-area'),
                width: first,
                child: widget.board(context),
              ),
              Container(
                width: paneDividerWidth,
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              Expanded(child: widget.card(context)),
            ],
          ),
          Positioned(
            left: first - paneDividerGrab,
            top: 0,
            bottom: 0,
            width: 2 * paneDividerGrab + paneDividerWidth,
            child: Semantics(
              label: 'Board width',
              onIncrease: () => _resize(share + 0.05),
              onDecrease: () => _resize(share - 0.05),
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: GestureDetector(
                  key: const ValueKey('board-card-divider'),
                  behavior: HitTestBehavior.opaque,
                  onDoubleTap: () => _resize(defaultBoardFraction),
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
