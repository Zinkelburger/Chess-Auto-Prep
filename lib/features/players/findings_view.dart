import 'package:flutter/material.dart';

import '../../ui/app_icons.dart';
import '../../ui/check_row.dart';
import '../../ui/field_row.dart';
import '../../ui/list_row.dart';
import '../../ui/longest_fit.dart';
import '../../ui/move_notation.dart';
import '../../ui/number_field.dart';
import '../../ui/problem_line.dart';
import '../../ui/progress_line.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'player_analysis.dart';
import 'player_hunt.dart';

/// The top of the Findings list: the button that runs the engine over the
/// player's most played positions, its settings folded beside it, how far
/// the run is, and the findings put aside.
class EngineRun extends StatefulWidget {
  const EngineRun({
    super.key,
    required this.analysis,
    required this.hunt,
    required this.dismissed,
    required this.showDismissed,
    required this.onShowDismissed,
  });

  final PlayerAnalysis analysis;
  final PlayerHunt hunt;

  /// How many findings are put aside, and whether the list shows those.
  final int dismissed;
  final bool showDismissed;
  final ValueChanged<bool> onShowDismissed;

  @override
  State<EngineRun> createState() => _EngineRunState();
}

class _EngineRunState extends State<EngineRun> {
  bool _settingsOpen = false;

  void _toggleSettings() {
    if (mounted) setState(() => _settingsOpen = !_settingsOpen);
  }

  @override
  Widget build(BuildContext context) {
    final hunt = widget.hunt;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.xs, Space.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _controls(hunt),
          if (_settingsOpen)
            Padding(
              padding: const EdgeInsets.only(right: Space.s),
              child: _EngineFields(hunt: hunt),
            ),
          if (hunt.running) ...[
            const SizedBox(height: Space.s),
            Padding(
              padding: const EdgeInsets.only(right: Space.s),
              child: ProgressLine(
                value: hunt.total == 0 ? null : hunt.done / hunt.total,
              ),
            ),
          ],
          if (hunt.practicalWarning case final warning?)
            Text(warning, style: theme.textTheme.bodySmall),
          if (hunt.error case final error?) ProblemLine(error),
          ?_summary(hunt, theme),
        ],
      ),
    );
  }

  Widget _controls(PlayerHunt hunt) => Row(
    children: [
      Expanded(
        child: Tooltip(
          message:
              'Check the most played positions for bad evaluations and '
              'strong replies these games never met. Scores are from the '
              'player’s side.',
          child: FilledButton.icon(
            onPressed: widget.analysis.busy
                ? null
                : hunt.running
                ? hunt.stop
                : hunt.start,
            icon: Icon(
              hunt.running ? AppIcons.stop : AppIcons.run,
              size: IconSize.action,
            ),
            label: Text(
              hunt.running
                  ? 'Stop · ${hunt.done} / ${hunt.total}'
                  : 'Analyze with engine',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
      // The gear the engine under the board has, for the same thing: how
      // hard this engine looks.
      ToolButton(
        icon: AppIcons.settings,
        tooltip: _settingsOpen
            ? 'Hide the analysis settings'
            : 'Analysis settings',
        selected: _settingsOpen,
        onPressed: _toggleSettings,
      ),
    ],
  );

  /// What the last run came to, and the way to the findings put aside.
  Widget? _summary(PlayerHunt hunt, ThemeData theme) {
    if (hunt.total == 0 && hunt.findings.isEmpty) return null;
    final found = switch (hunt.findings.length) {
      0 => 'No findings',
      1 => '1 finding',
      final n => '$n findings',
    };
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: rowExtent(context, listRowHeight)),
      child: Row(
        children: [
          Expanded(
            child: Text(
              hunt.running && hunt.findings.isEmpty
                  ? ''
                  : hunt.running
                  ? '$found so far'
                  : '$found · ${hunt.done} checked',
              style: theme.textTheme.labelSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (widget.dismissed > 0 || widget.showDismissed)
            TextButton(
              onPressed: () => widget.onShowDismissed(!widget.showDismissed),
              child: Text(
                widget.showDismissed
                    ? 'Back to findings'
                    : 'Dismissed (${widget.dismissed})',
              ),
            ),
        ],
      ),
    );
  }
}

/// The settings of the next run. Nothing here changes while one is going.
class _EngineFields extends StatelessWidget {
  const _EngineFields({required this.hunt});

  final PlayerHunt hunt;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FieldRow(
        label: 'Depth',
        child: NumberField(
          label: 'Depth',
          value: hunt.depth,
          min: 8,
          max: 30,
          onChanged: (v) => hunt.configure(depth: v),
        ),
      ),
      FieldRow(
        label: 'Positions to check',
        tooltip: 'The most played positions are checked first.',
        child: NumberField(
          label: 'Positions to check',
          value: hunt.limit,
          min: 1,
          max: 1000,
          step: 25,
          onChanged: (v) => hunt.configure(limit: v),
        ),
      ),
      if (hunt.model == null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Text(
            'Practical chances need the opponent model, which is not installed.',
            style: Theme.of(context).textTheme.labelSmall,
          ),
        )
      else
        CheckRow(
          label: 'Include practical chances',
          tooltip:
              'Uses the opponent model to estimate the replies a player of '
              'this rating '
              'is likely to find.',
          value: hunt.practical,
          onChanged: hunt.running
              ? null
              : (on) => hunt.configure(practical: on),
        ),
      if (hunt.practical) ...[
        FieldRow(
          label: 'Player rating',
          child: NumberField(
            label: 'Player rating',
            value: hunt.rating,
            min: 400,
            max: 3000,
            step: 100,
            onChanged: (v) => hunt.configure(rating: v),
          ),
        ),
        FieldRow(
          label: 'Positions to probe',
          child: NumberField(
            label: 'Positions to probe',
            value: hunt.probes,
            min: 1,
            max: 100,
            onChanged: (v) => hunt.configure(probes: v),
          ),
        ),
      ],
    ],
  );
}

/// One finding: the moves to the position, on a second line when the column
/// needs one, and the engine's score from the player's side, over how many games reached it and how it
/// goes on, or the reply nobody has tried on them. All of it on hover.
class FindingRow extends StatelessWidget {
  const FindingRow({
    super.key,
    required this.finding,
    required this.dismissed,
    required this.onOpen,
    required this.onToggle,
  });

  final PlayerWeakness finding;

  /// Whether this is a finding put aside, which the button brings back.
  final bool dismissed;
  final VoidCallback onOpen;

  /// Puts the finding aside or brings it back; null while a save is going.
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = monoText.copyWith(color: theme.colorScheme.onSurface);
    final games = finding.position.count;
    final counted = games == 1 ? '1 game' : '$games games';
    final onward = displaySan(context, finding.continuation);
    final moves = [
      for (final moves in finding.position.shortLabels)
        displaySan(context, moves),
    ];
    return ListRow(
      onTap: onOpen,
      // As tall as the moves.
      height: null,
      padding: const EdgeInsets.only(
        left: Space.m,
        top: Space.xs,
        bottom: Space.xs,
      ),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: [
                finding.title,
                ...moves.take(1),
                '$counted · $onward',
              ].join('\n'),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LongestFit(
                    lines: 2,
                    choices: moves.isEmpty
                        ? const ['Start']
                        : [for (final line in moves) unbrokenMoves(line)],
                    style: ink,
                  ),
                  Text(
                    [
                      counted,
                      finding.unseen ? 'never met $onward' : onward,
                    ].join(' · '),
                    style: theme.textTheme.labelSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: Space.s),
          Text(finding.score.text, style: ink),
          ToolButton(
            icon: dismissed ? AppIcons.undo : AppIcons.close,
            tooltip: dismissed ? 'Restore finding' : 'Dismiss finding',
            size: IconSize.menu,
            onPressed: onToggle,
          ),
        ],
      ),
    );
  }
}
