import 'package:flutter/material.dart';

import '../../chess/pgn/game_summary.dart' show shownResult;
import '../../chess/pgn/move_label.dart';
import '../../chess/pgn/shown_names.dart';
import '../../storage/master_corpus.dart';
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/listening_state.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/board/line_preview.dart';
import '../../workspace/board/preview_target.dart';
import 'database_library.dart';
import 'found_games.dart';
import 'position_board.dart';

/// The game on the board: who played it, its moves with the one on the
/// board marked, and the way to the PGN Viewer at that move.
class ShownGame extends StatefulWidget {
  const ShownGame({
    super.key,
    required this.library,
    required this.board,
    required this.onOpen,
  });

  final DatabaseLibrary library;
  final PositionBoard board;
  final ValueChanged<CorpusGame> onOpen;

  @override
  State<ShownGame> createState() => _ShownGameState();
}

class _ShownGameState extends State<ShownGame> with ListeningState<ShownGame> {
  final _preview = HoverPreview<LinePreview>();
  final _current = GlobalKey();

  @override
  Listenable listenableOf(ShownGame widget) => widget.board;

  @override
  void initState() {
    super.initState();
    _keepInSight();
  }

  @override
  void changed() {
    _preview.leave();
    _keepInSight();
  }

  /// The move on the board stays on the pane as the arrows walk the game.
  void _keepInSight() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final move = _current.currentContext;
    if (!mounted || move == null) return;
    for (final policy in const [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      Scrollable.ensureVisible(move, alignmentPolicy: policy);
    }
  });

  @override
  void dispose() {
    _preview.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.board.game;
    if (game == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall!;
    final opening = widget.library.opening != null;
    return LinePreviewOverlay(
      preview: _preview,
      orientation: widget.board.orientation,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  '${playerWithRating(spokenName(game.white), game.whiteElo)} – '
                  '${playerWithRating(spokenName(game.black), game.blackElo)}',
                  style: muted.copyWith(color: theme.colorScheme.onSurface),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ToolButton(
                icon: AppIcons.close,
                tooltip: AppKey.leave.tip('Back to the position'),
                size: IconSize.menu,
                extent: const Size.square(Space.xl),
                onPressed: widget.board.close,
              ),
            ],
          ),
          Text(
            [
              for (final fact in [
                shownResult(game.result),
                game.date,
                game.eco,
                game.event,
              ])
                if (fact.isNotEmpty) fact,
            ].join(' · '),
            style: muted,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: Space.xs),
          Expanded(
            child: SingleChildScrollView(child: _moves(theme.colorScheme)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                icon: const Icon(AppIcons.openElsewhere, size: IconSize.action),
                onPressed: opening ? null : () => widget.onOpen(game),
                label: Text(opening ? 'Opening…' : 'Open in PGN Viewer'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _moves(ColorScheme scheme) {
    final line = widget.board.line;
    return Wrap(
      children: [
        for (final (index, move) in line.moves.indexed)
          DecoratedBox(
            key: index + 1 == line.at ? _current : null,
            decoration: BoxDecoration(
              color: index + 1 == line.at ? scheme.secondaryContainer : null,
              borderRadius: moveTokenRadius,
            ),
            child: LineMoveToken(
              label: moveNumberLabel(move, startsLine: index == 0),
              san: move.san,
              height: explorerHeaderHeight,
              onHover: (anchor) => _preview.rest(
                () => LinePreview(
                  fen: move.fen,
                  lastMove: move.uci,
                  anchor: anchor,
                ),
              ),
              onLeave: _preview.leave,
              onTap: () => widget.board.go(index + 1),
            ),
          ),
      ],
    );
  }
}
