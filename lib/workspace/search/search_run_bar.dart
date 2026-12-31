import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../chess/generation/expectimax_options.dart';
import '../../chess/generation/mainline_book.dart' show MainlineConfig;
import '../../chess/generation/search_node.dart';
import '../../storage/settings_store.dart';
import '../../ui/app_icons.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'board_search.dart';
import 'search_states.dart';

/// The Expectimax panel's bar: the one button that starts, pauses and
/// resumes the search, the way to what the searches found, and the gear, each
/// where it always is whatever the search is doing.
class SearchRunBar extends StatelessWidget {
  const SearchRunBar({
    super.key,
    required this.search,
    required this.settings,
    required this.settingsOpen,
    required this.onToggleSettings,
    required this.hasResults,
    required this.onSearch,
    required this.onDeeper,
    this.onToggleTraps,
  });

  final BoardSearch search;
  final SettingsStore settings;

  /// The settings are shown where the results were.
  final bool settingsOpen;
  final VoidCallback onToggleSettings;

  /// Whether the board has results, which closing the gear goes back to.
  final bool hasResults;

  /// Starts or resumes the search from the board.
  final VoidCallback onSearch;

  /// Searches to the depth given, deeper than the one set.
  final ValueChanged<int> onDeeper;

  /// Shows what the searches found, or puts back what that is in place of.
  final VoidCallback? onToggleTraps;

  ExpectimaxOptions get _options => settings.value.expectimax;

  bool get _book => _options.method == SearchMethod.mainline;

  @override
  Widget build(BuildContext context) {
    final scale = math.max(1.0, textScaleOf(context));
    return SizedBox(
      // Larger text adds to the button and the room around it.
      height: searchBarHeight + Space.xl * (scale - 1),
      child: Padding(
        padding: const EdgeInsets.only(left: Space.m, right: Space.xs),
        child: LayoutBuilder(
          builder: (context, size) {
            final doors =
                kMinInteractiveDimension +
                (onToggleTraps == null ? 0 : searchTrapsDoorWidth * scale);
            final whole = searchRunWidth * scale;
            final width = math.min(whole, size.maxWidth - doors);
            return Row(
              children: [
                SizedBox(
                  width: width,
                  // Pressing it does not leave the box being typed in: what
                  // stands there is what is searched, or says why not.
                  child: TextFieldTapRegion(
                    child: _runButton(tight: width < whole),
                  ),
                ),
                const Spacer(),
                ..._doors(),
              ],
            );
          },
        ),
      ),
    );
  }

  /// What the searches found and how they search, at the bar's end.
  List<Widget> _doors() => [
    if (onToggleTraps case final toggle?)
      Tooltip(
        message: 'The traps every search found, on small boards',
        child: OutlinedButton(
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          onPressed: toggle,
          child: const Text('Traps', maxLines: 1),
        ),
      ),
    // Without results the settings are what is up already.
    if (hasResults)
      ToolButton(
        icon: AppIcons.settings,
        tooltip: settingsOpen ? 'Show moves' : 'Expectimax settings',
        selected: settingsOpen,
        onPressed: onToggleSettings,
      ),
  ];

  /// Start, Resume or Pause: one button in one place. A [tight] one gives up
  /// its margins before its word.
  Widget _runButton({required bool tight}) {
    final style = tight
        ? FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: Space.s),
          )
        : null;
    final running = switch (search.state) {
      final SearchRunning running => running,
      _ => null,
    };
    if (running != null) {
      return Tooltip(
        message: 'Finish the current position, then pause and keep the results',
        child: FilledButton.icon(
          style: style,
          icon: const Icon(AppIcons.pause, size: IconSize.action),
          onPressed: running.stopping ? null : search.finish,
          label: const Text('Pause'),
        ),
      );
    }
    // A search with these settings covers the board: pressing goes on, or
    // when it already reaches the depth asked for, one half-move deeper.
    final request = SearchRequest.of(settings.value);
    final node = search.nodeAtBoard(request: request);
    final resumable = node is OurNode || node is OpponentNode;
    final depth = _book ? request.branchPlies : request.depthPlies;
    final deepest = _book
        ? MainlineConfig.fullLinePlies
        : ExpectimaxOptions.maxDepth;
    if (resumable &&
        depth != null &&
        depth < deepest &&
        search.doneAtBoard(request)) {
      final next = _book
          ? MainlineConfig.nextBranch(depth, oursToMove: node is OurNode)
          : depth + 1;
      return Tooltip(
        message: _book
            ? 'Replies followed $depth half-moves deep here; follow $next'
            : 'Searched $depth half-moves deep here; search $next',
        child: FilledButton.icon(
          style: style,
          onPressed: search.canStart ? () => onDeeper(next) : null,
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
        onPressed: search.canStart ? onSearch : null,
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
