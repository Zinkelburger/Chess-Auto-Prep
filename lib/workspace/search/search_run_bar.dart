import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../chess/generation/expectimax_options.dart';
import '../../chess/generation/mainline_book.dart' show MainlineConfig;
import '../../chess/generation/search_node.dart';
import '../../chess/opponent_model.dart';
import '../../storage/settings_store.dart';
import '../../ui/app_icons.dart';
import '../../ui/choice_field.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'fill_gaps.dart';
import 'fill_states.dart';
import 'search_settings.dart';

/// The Expectimax panel's bar: the one button that starts, pauses and
/// resumes the search, its depth, where replies come from, and the gear,
/// each where it always is whatever the search is doing. A field that
/// does not fit the bar moves to a row under it.
class SearchRunBar extends StatelessWidget {
  const SearchRunBar({
    super.key,
    required this.fill,
    required this.settings,
    required this.settingsOpen,
    required this.onToggleSettings,
    required this.onProblem,
    required this.onSearch,
    required this.onDeeper,
    this.onShowPositions,
  });

  final FillGaps fill;
  final SettingsStore settings;

  /// The gear's settings are shown where the results are.
  final bool settingsOpen;
  final VoidCallback onToggleSettings;

  /// What is typed in a box and cannot be taken, or null once it can.
  final ValueChanged<String?> onProblem;

  /// Starts or resumes the search from the board.
  final VoidCallback onSearch;

  /// Searches to the depth given, deeper than the one set.
  final ValueChanged<int> onDeeper;

  final VoidCallback? onShowPositions;

  ExpectimaxOptions get _options => settings.value.expectimax;

  bool get _book => _options.method == SearchMethod.mainline;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      final replies = _book ? null : _repliesField();
      final fontSize = Theme.of(context).textTheme.labelLarge!.fontSize!;
      final scale = math.max(
        1.0,
        MediaQuery.textScalerOf(context).scale(fontSize) / fontSize,
      );
      final positions = onShowPositions == null
          ? 0.0
          : kMinInteractiveDimension;
      final available = size.maxWidth - Space.m - Space.xs - positions;
      final runWidth = math.min(
        searchRunWidth * scale,
        available - kMinInteractiveDimension,
      );
      final depthWidth = searchDepthWidth * scale;
      final repliesWidth = searchRepliesWidth * scale;
      final withDepth =
          runWidth + Space.s + depthWidth + kMinInteractiveDimension;
      // Account for the gear's whole hit target and scaled labels before
      // keeping controls on the bar. Extra fields move to the next row.
      final depthInBar = available >= withDepth;
      final inline = available >= withDepth + Space.s + repliesWidth;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: searchBarHeight + _taller(scale),
            child: Padding(
              padding: const EdgeInsets.only(left: Space.m, right: Space.xs),
              child: Row(
                children: [
                  SizedBox(
                    width: runWidth,
                    child: _runButton(tight: runWidth < searchRunWidth * scale),
                  ),
                  if (depthInBar) ...[
                    const SizedBox(width: Space.s),
                    _depthBox(width: depthWidth),
                  ],
                  if (inline && replies != null) ...[
                    const SizedBox(width: Space.s),
                    SizedBox(width: repliesWidth, child: replies),
                  ],
                  const Spacer(),
                  ..._doors(),
                ],
              ),
            ),
          ),
          if (!depthInBar || (!inline && replies != null))
            SizedBox(
              height: searchRepliesRowHeight + _taller(scale),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
                child: Row(
                  children: [
                    if (!depthInBar) _depthBox(width: depthWidth),
                    if (!depthInBar && replies != null)
                      const SizedBox(width: Space.s),
                    if (!inline && replies != null) Expanded(child: replies),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );

  /// What larger text adds to a row of fields: their words, and the names on
  /// their borders.
  static double _taller(double scale) => Space.xl * (scale - 1);

  /// What the searches found and how they search, at the bar's end.
  List<Widget> _doors() => [
    if (onShowPositions case final show?)
      ToolButton(
        icon: AppIcons.positions,
        tooltip: 'Positions the searches found',
        onPressed: show,
      ),
    ToolButton(
      icon: AppIcons.settings,
      tooltip: settingsOpen ? 'Show results' : 'Expectimax settings',
      selected: settingsOpen,
      onPressed: onToggleSettings,
    ),
  ];

  Widget _depthBox({required double width}) => Tooltip(
    message: _book
        ? 'Follow the replies masters play for this many half-moves '
              'from the board; past it each line goes on with the most '
              'played one, then as ChessDB\'s mainline, '
              '${MainlineConfig.fullLinePlies} half-moves in all.'
        : 'Half-moves searched from the board. Empty goes on '
              'until paused.',
    child: SearchNumberBox(
      name: _book ? SearchSettingCopy.branch : SearchSettingCopy.depth.$1,
      label: _book ? SearchSettingCopy.branch : SearchSettingCopy.depth.$1,
      empty: _book ? '${MainlineConfig.defaultBranchPlies}' : 'No limit',
      value: _options.depth,
      min: ExpectimaxOptions.minDepth,
      max: ExpectimaxOptions.maxDepth,
      width: width,
      enabled: !fill.running,
      onProblem: onProblem,
      onChanged: (depth) => unawaited(
        settings.update(
          settings.value.copyWith(expectimax: _options.withDepth(depth)),
        ),
      ),
    ),
  );

  /// Where the opponent's replies come from: typed or picked, taken at
  /// once. Each opponent model is a choice of its own, and picking one
  /// makes it the app's model; a database leaves the model as it is.
  Widget _repliesField() => Tooltip(
    message:
        'Where the opponent\'s replies and how often each is played '
        'come from.',
    child: ChoiceField(
      text: _options.replies.labelWith(settings.value.opponentModel),
      options: [
        for (final model in OpponentModel.values) model.label,
        for (final source in ReplySource.values)
          if (source != ReplySource.maia) source.label,
      ],
      hint: 'A model or a database',
      label: SearchSettingCopy.replies.$1,
      enabled: !fill.running,
      onSubmitted: (picked) {
        final now = settings.value;
        final model = OpponentModel.values
            .where((model) => model.label == picked)
            .firstOrNull;
        final source = model != null
            ? ReplySource.maia
            : ReplySource.values
                  .where((source) => source.label == picked)
                  .firstOrNull;
        if (source == null) return;
        final next = now.copyWith(
          opponentModel: model,
          expectimax: _options.copyWith(replies: source),
        );
        if (next != now) unawaited(settings.update(next));
      },
    ),
  );

  /// Start, Resume or Pause: one button in one place. A [tight] one gives up
  /// its margins before its word.
  Widget _runButton({required bool tight}) {
    final style = tight
        ? FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: Space.s),
          )
        : null;
    final running = switch (fill.state) {
      final FillRunning running => running,
      _ => null,
    };
    if (running != null) {
      return Tooltip(
        message: 'Finish the current position, then pause and keep the results',
        child: FilledButton.icon(
          style: style,
          icon: const Icon(AppIcons.pause, size: IconSize.action),
          onPressed: running.stopping ? null : fill.finish,
          label: const Text('Pause'),
        ),
      );
    }
    // A search with these settings covers the board: pressing goes on, or
    // when it already reaches the depth asked for, one half-move deeper.
    final request = FillRequest.of(settings.value);
    final node = fill.nodeAtBoard(request: request);
    final resumable = node is OurNode || node is OpponentNode;
    final depth = _book ? request.branchPlies : request.depthPlies;
    final deepest = _book
        ? MainlineConfig.fullLinePlies
        : ExpectimaxOptions.maxDepth;
    if (resumable &&
        depth != null &&
        depth < deepest &&
        fill.doneAtBoard(request)) {
      final next = _book
          ? MainlineConfig.nextBranch(depth, oursToMove: node is OurNode)
          : depth + 1;
      return Tooltip(
        message: _book
            ? 'Replies followed $depth half-moves deep here; follow $next'
            : 'Searched $depth half-moves deep here; search $next',
        child: FilledButton.icon(
          style: style,
          onPressed: fill.canStart ? () => onDeeper(next) : null,
          icon: const Icon(AppIcons.run, size: IconSize.action),
          label: const Text('Deeper'),
        ),
      );
    }
    return Tooltip(
      message: resumable
          ? 'Go on from the search at this board'
          : 'Search from the board',
      child: FilledButton.icon(
        style: style,
        onPressed: fill.canStart ? onSearch : null,
        icon: const Icon(AppIcons.run, size: IconSize.action),
        label: Text(
          resumable
              ? 'Resume'
              : _book
              ? 'Build'
              : 'Expectimax',
          maxLines: 1,
          softWrap: false,
        ),
      ),
    );
  }
}
