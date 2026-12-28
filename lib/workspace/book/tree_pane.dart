import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/pgn/move_label.dart' show numberedMoves;
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/listening_state.dart';
import '../../ui/move_notation.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../board/line_preview.dart';
import '../board/move_hover.dart';
import '../board/preview_target.dart';
import '../document/document_session.dart';
import 'repertoire_tree.dart';

/// The explorer's Book: the active book's chapters as an opening
/// explorer. For the position on the board, every move any of the book's
/// chapters for the side plays, most lines first: the move, how many lines go
/// through it, how the biggest of them goes on, and which files hold it.
///
/// While it is up the board is a free board: clicking a move, or playing
/// any move on the board, steps into the file when the file plays it and
/// otherwise plays it past the file without writing it, and the tree
/// follows. Clicking the file a move is found in opens that file there.
/// Resting the pointer on a move draws it on the board ([MoveHover]).
class TreePane extends StatefulWidget {
  const TreePane({
    super.key,
    required this.session,
    required this.tree,
    this.onOpen,
  });

  final DocumentSession session;
  final RepertoireTree tree;

  /// Asked to put another file on the board where a move leads, which is
  /// the shell's business. Null when nothing can, and then only the moves
  /// of the document on the board can be clicked.
  final ValueChanged<TreePlace>? onOpen;

  @override
  State<TreePane> createState() => _TreePaneState();
}

class _TreePaneState extends State<TreePane> with ListeningState<TreePane> {
  late final _hover = MoveHover(
    pointed: () => widget.session.cursor.pointed,
    board: () => widget.tree.board.value?.fen ?? widget.session.cursor.boardFen,
  );

  @override
  Listenable listenableOf(TreePane widget) => widget.tree;

  /// A row rebuilt or gone from under the pointer never hears it leave, so
  /// what it showed goes whenever the rows do.
  @override
  void changed() => _hover.leave();

  @override
  void initState() {
    super.initState();
    widget.tree.watch();
  }

  @override
  void didUpdateWidget(TreePane old) {
    super.didUpdateWidget(old);
    if (old.tree != widget.tree) {
      old.tree.unwatch();
      widget.tree.watch();
    }
  }

  @override
  void dispose() {
    // Ending the free board tells the board's builders, which may not be
    // marked dirty while the framework is unmounting this pane: the tab is
    // let go once the frame is done instead.
    scheduleMicrotask(widget.tree.unwatch);
    _hover.dispose();
    super.dispose();
  }

  void _play(TreeRow row) {
    _hover.leave();
    widget.tree.play(row.uci);
  }

  void _open(TreePlace place) {
    _hover.leave();
    widget.onOpen?.call(place);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.tree,
        widget.tree.board,
        widget.session,
      ]),
      builder: (context, _) => LinePreviewOverlay(
        preview: _hover.preview,
        orientation: widget.session.orientation,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Summary(tree: widget.tree),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() => switch (widget.tree.state) {
    TreeReading() => const ListMessage.loading(
      'Reading your book…',
      inset: Space.m,
    ),
    TreeNothing(:final sentence) => ListMessage(sentence, inset: Space.m),
    // A pane too narrow for every column drops `Goes on` whole rather
    // than squeezing it to a sliver.
    TreeShown(:final rows) => LayoutBuilder(
      builder: (context, size) {
        final goesOn = size.maxWidth >= _goesOnFrom;
        return ListView.builder(
          itemCount: rows.length + 1,
          itemBuilder: (context, index) => index == 0
              ? _Header(goesOn: goesOn)
              : _MoveRow(
                  key: ValueKey(rows[index - 1].uci),
                  row: rows[index - 1],
                  goesOn: goesOn,
                  onHover: (anchor) => _hover.rest(
                    anchor,
                    from: widget.tree.fen,
                    line: [
                      (uci: rows[index - 1].uci, after: rows[index - 1].after),
                    ],
                  ),
                  onLeave: _hover.leave,
                  onTap: () => _play(rows[index - 1]),
                  onOpen: widget.onOpen == null
                      ? null
                      : () => _open(rows[index - 1].places.first),
                ),
        );
      },
    ),
  };
}

/// The narrowest table that shows `Goes on`: the fixed columns and their
/// gaps, and room for a few moves of the line.
const _goesOnFrom =
    explorerMoveWidth + treeLinesWidth + treeFilesWidth + Space.m * 4 + 120;

/// The `Goes on` column and the gap after it, then `Found in`, which takes
/// the room `Goes on` leaves when it is dropped.
List<Widget> _lastColumns(bool goesOn, Widget line, Widget files) => [
  if (goesOn) ...[
    Expanded(child: line),
    const SizedBox(width: Space.m),
    SizedBox(width: treeFilesWidth, child: files),
  ] else
    Expanded(child: files),
];

/// One muted line saying which side of the book is shown and how many
/// chapters,
/// or, past the file, the moves played off it with the ways back.
class _Summary extends StatelessWidget {
  const _Summary({required this.tree});

  final RepertoireTree tree;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final off = tree.offFile;
    final side = tree.side == Side.white ? 'White' : 'Black';
    final files = tree.fileCount;
    final words = off.isNotEmpty
        ? 'Off the file: ${displaySan(context, numberedMoves(off))}'
        : tree.state is TreeReading
        ? side
        : '$side · $files ${files == 1 ? 'chapter' : 'chapters'}';
    return SizedBox(
      height: engineBarHeight,
      child: Row(
        children: [
          const SizedBox(width: Space.m),
          Expanded(
            child: Text(
              words,
              style: text.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (off.isNotEmpty) ...[
            ToolButton(
              icon: AppIcons.undo,
              tooltip: AppKey.back.tip('Take back'),
              size: IconSize.menu,
              onPressed: tree.back,
            ),
            ToolButton(
              icon: AppIcons.back,
              tooltip: 'Back to the file',
              size: IconSize.menu,
              onPressed: tree.backToFile,
            ),
          ],
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.goesOn});

  final bool goesOn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall;
    return SizedBox(
      height: explorerHeaderHeight,
      child: Row(
        children: [
          const SizedBox(width: Space.m),
          SizedBox(
            width: explorerMoveWidth,
            child: Text('Move', style: style),
          ),
          SizedBox(
            width: treeLinesWidth,
            child: Text('Lines', style: style, textAlign: TextAlign.right),
          ),
          const SizedBox(width: Space.m),
          ..._lastColumns(
            goesOn,
            Text('Goes on', style: style),
            Text('Found in', style: style),
          ),
          const SizedBox(width: Space.m),
        ],
      ),
    );
  }
}

class _MoveRow extends StatelessWidget {
  const _MoveRow({
    super.key,
    required this.row,
    required this.goesOn,
    required this.onHover,
    required this.onLeave,
    required this.onTap,
    required this.onOpen,
  });

  final TreeRow row;
  final bool goesOn;
  final ValueChanged<Rect> onHover;
  final VoidCallback onLeave;
  final VoidCallback onTap;

  /// Opens the file with the most lines at the move; null when nothing can.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = monoText.copyWith(color: scheme.onSurfaceVariant);
    return Material(
      color: Colors.transparent,
      child: PreviewTarget(
        onHover: onHover,
        onLeave: onLeave,
        onTap: onTap,
        child: RowLine(
          child: SizedBox(
            height: replyRowHeight,
            child: Row(
              children: [
                const SizedBox(width: Space.m),
                SizedBox(
                  width: explorerMoveWidth,
                  child: _move(context, scheme),
                ),
                SizedBox(
                  width: treeLinesWidth,
                  child: Text(
                    '${row.lines}',
                    textAlign: TextAlign.right,
                    style: muted,
                  ),
                ),
                const SizedBox(width: Space.m),
                ..._lastColumns(
                  goesOn,
                  Text(
                    row.goesOn,
                    style: muted,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  _files(context),
                ),
                const SizedBox(width: Space.m),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The file with the most lines, and how many more; all of them under
  /// the pointer. Clicking it opens the first one there.
  Widget _files(BuildContext context) {
    final names = row.names;
    return Tooltip(
      message: [
        if (onOpen != null) 'Open ${names.first} here' else names.first,
        if (names.length > 1) 'Also in ${names.skip(1).join(', ')}',
      ].join('\n'),
      waitDuration: const Duration(milliseconds: 400),
      child: InkWell(
        onTap: onOpen,
        child: Text(
          names.length == 1
              ? names.first
              : '${names.first} +${names.length - 1}',
          style: Theme.of(context).textTheme.bodySmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }

  /// The move alone, as the explorer shows it: every row would carry the
  /// same number.
  Widget _move(BuildContext context, ColorScheme scheme) => Text(
    displaySan(context, row.san),
    style: monoText.copyWith(color: scheme.onSurface),
    overflow: TextOverflow.ellipsis,
  );
}
