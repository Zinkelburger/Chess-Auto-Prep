import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/fen.dart';
import '../../chess/game_filter.dart';
import '../../ui/app_icons.dart';
import '../../ui/theme.dart';
import '../../workspace/board/board_view.dart';
import '../../workspace/explorer/file_filter.dart';
import '../../workspace/explorer/filter_rules.dart';
import 'export_dialog.dart';
import 'pgn_viewer.dart';

/// The Filter tab: which of the open file's games the list shows. How many
/// pass, one Field / Rule / Value row per rule starting with a blank one,
/// `Add rule`, the position on the board as a rule, `All` / `Any` once
/// there are two, and what can be done with the games that pass.
///
/// Typing in a value applies a moment after it rests; adding, removing and
/// clearing apply at once. The explorer's `This file` reads the same
/// filter, so its table narrows with the list.
class ViewerFilterPane extends StatelessWidget {
  const ViewerFilterPane({
    super.key,
    required this.viewer,
    required this.filter,
    this.onPosition,
    this.onSaveToStudy,
    this.say,
  });

  final PgnViewer viewer;
  final FileFilter filter;

  /// Keeps the games that reach the position on the board; the filter's
  /// own board when the host has no other.
  final VoidCallback? onPosition;

  /// The games that pass, into a study.
  final VoidCallback? onSaveToStudy;
  final void Function(String?)? say;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([viewer, filter]),
    builder: (context, _) {
      if (viewer.file == null) {
        return Padding(
          padding: const EdgeInsets.all(Space.l),
          child: Text(
            'Open a file to filter its games.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        );
      }
      final editing = filter.filter;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.s, Space.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Count(filter: filter),
            FilterRules(
              filter: editing,
              fields: [
                ...filterFields.values,
                for (final header in filter.fields)
                  if (!filterFields.containsKey(header)) header,
              ],
              valuesOf: filter.valuesOf,
              onEdit: filter.edit,
              onApply: filter.apply,
              between: [_position()],
            ),
            if (filter.narrowing) ...[
              const Divider(height: Space.xl),
              _matching(context),
            ],
          ],
        ),
      );
    },
  );

  /// The position the games must reach: the board's, taken on a click, or
  /// the one taken, shown on hover with the way to drop it.
  Widget _position() => switch (filter.applied.position) {
    final position? => _PositionChip(
      position: position,
      onRemove: () =>
          filter.apply(filter.applied.copyWith(clearPosition: true)),
    ),
    null => TextButton.icon(
      onPressed: onPosition ?? filter.reachingBoardPosition,
      icon: const Icon(AppIcons.position, size: IconSize.menu),
      label: const Text('Reaching this position'),
    ),
  };

  /// What can be done with the games the filter found.
  Widget _matching(BuildContext context) {
    final ready =
        !filter.busy && filter.problem == null && viewer.visible.isNotEmpty;
    return Wrap(
      spacing: Space.xs,
      children: [
        TextButton.icon(
          onPressed: ready
              ? () => exportViewerPgn(context, viewer, say ?? (_) {})
              : null,
          icon: const Icon(AppIcons.saveCopy, size: IconSize.action),
          label: const Text('Export games…'),
        ),
        if (onSaveToStudy case final save?)
          TextButton.icon(
            onPressed: ready ? save : null,
            icon: const Icon(AppIcons.add, size: IconSize.action),
            label: const Text('Add games to study…'),
          ),
      ],
    );
  }
}

/// How many of the file's games pass, or why that cannot be said, and the
/// way back to all of them.
class _Count extends StatelessWidget {
  const _Count({required this.filter});

  final FileFilter filter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final games = filter.total == 1 ? '1 game' : '${filter.total} games';
    final words = filter.busy
        ? 'Filtering games…'
        : filter.problem ??
              (filter.narrowing ? '${filter.kept} of $games' : games);
    return SizedBox(
      // The height of the button, held while there is none, so the rules
      // under it stay where they are when the filter starts to narrow.
      height: filterCountHeight,
      child: Row(
        children: [
          Expanded(
            child: Text(
              words,
              key: const ValueKey('filter-count'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: filter.problem != null && !filter.busy
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (!filter.filter.isEmpty)
            TextButton(
              onPressed: () => filter.apply(GameFilter.none),
              child: const Text('Clear filters'),
            ),
        ],
      ),
    );
  }
}

/// The position the filter keeps games through, shown on hover, and the
/// way to stop.
class _PositionChip extends StatelessWidget {
  const _PositionChip({required this.position, required this.onRemove});

  final Fen position;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => InputChip(
    avatar: const Icon(AppIcons.position, size: IconSize.menu),
    label: Tooltip(
      richMessage: WidgetSpan(
        child: SizedBox(
          width: diagramSize,
          child: BoardView(
            fen: position,
            orientation: Side.white,
            onMove: (_) {},
            movable: false,
            coordinates: false,
          ),
        ),
      ),
      child: const Text('Reaching a position'),
    ),
    deleteButtonTooltipMessage: 'Remove position filter',
    onDeleted: onRemove,
  );
}
