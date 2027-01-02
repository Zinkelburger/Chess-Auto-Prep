import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/generation/evaluation_source.dart';
import '../../chess/generation/expectimax_options.dart';
import '../../chess/generation/mainline_book.dart' show MainlineConfig;
import '../../chess/opponent_model.dart';
import '../../storage/settings.dart';
import '../../storage/settings_store.dart';
import '../../ui/app_icons.dart';
import '../../ui/choice_card.dart';
import '../../ui/choice_field.dart';
import '../../ui/field_row.dart';
import '../../ui/screen_keys.dart';
import '../../ui/segments.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../document/document_session.dart';
import 'search_settings.dart';

/// The Expectimax tab's `Settings`: what the next search is for, then what it
/// does for the player and how the opponent replies, a setting a line with its
/// name at the left and its value at the right. What is rarely changed waits
/// folded under them.
///
/// A setting that has no part in the search is not shown. While a search runs
/// they are shown, not changed: it keeps the ones it was started with.
class SearchForm extends StatefulWidget {
  const SearchForm({
    super.key,
    required this.settings,
    required this.session,
    required this.locked,
    required this.onProblem,
    this.onShowMoves,
  });

  final SettingsStore settings;
  final DocumentSession session;

  /// A search is running.
  final bool locked;

  /// What is typed in a box and cannot be taken, or null once it can.
  final ValueChanged<String?> onProblem;

  /// Puts the moves back where the settings are; null while there are none.
  final VoidCallback? onShowMoves;

  @override
  State<SearchForm> createState() => _SearchFormState();
}

class _SearchFormState extends State<SearchForm> {
  bool _more = false;

  bool get _locked => widget.locked;
  Settings get _now => widget.settings.value;
  ExpectimaxOptions get _options => _now.expectimax;

  void _set(Settings settings) => unawaited(widget.settings.update(settings));

  void _change(ExpectimaxOptions Function(ExpectimaxOptions now) edit) =>
      _set(_now.copyWith(expectimax: edit(_options)));

  @override
  Widget build(BuildContext context) {
    final builds = _options.method == SearchMethod.mainline;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heading(context),
          if (_locked)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: Text(
                'Pause the search to change these.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          _Goals(
            chosen: _options.method,
            onChanged: _locked
                ? null
                : (method) => _change((o) => o.copyWith(method: method)),
          ),
          _Group('You', [
            _side(),
            if (builds) _bookDepth() else ...[_rootMoves(), _depth()],
          ]),
          if (!builds) _Group('Opponent', _opponent()),
          _moreSwitch(context),
          if (_more) ..._rarelyChanged(builds: builds),
        ],
      ),
    );
  }

  Widget _heading(BuildContext context) => SizedBox(
    height: searchHeadingHeight * textScaleOf(context),
    child: Row(
      children: [
        Expanded(
          child: Text(
            'Settings',
            style: Theme.of(context).textTheme.titleMedium,
            maxLines: 1,
          ),
        ),
        if (widget.onShowMoves case final show?)
          OutlinedButton(
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            onPressed: show,
            child: const Text('Show moves'),
          ),
      ],
    ),
  );

  /// The side the search is for is the bottom of the board, so picking the
  /// other turns it.
  Widget _side() => _SettingLine(
    name: 'Side',
    tip: 'The search is for the side at the bottom of the board',
    control: Segments<Side>(
      segments: const [
        ButtonSegment(value: Side.white, label: Text('White')),
        ButtonSegment(value: Side.black, label: Text('Black')),
      ],
      selected: widget.session.orientation,
      onChanged: _locked ? null : (_) => widget.session.flip(),
    ),
  );

  Widget _rootMoves() => _number(
    SearchSettingCopy.rootMoves,
    value: _options.rootMoves,
    min: 1,
    max: ExpectimaxOptions.maxMoves,
    onChanged: (n) => _change((o) => o.copyWith(rootMoves: n)),
  );

  Widget _depth() => _SettingLine(
    name: SearchSettingCopy.depth.$1,
    unit: 'half-moves',
    tip:
        '${SearchSettingCopy.depth.$2}: 2 is a move each. Empty goes on '
        'until paused.',
    control: SearchNumberBox(
      name: SearchSettingCopy.depth.$1,
      empty: 'until paused',
      value: _options.depth,
      min: ExpectimaxOptions.minDepth,
      max: ExpectimaxOptions.maxDepth,
      width: _options.depth == null ? searchDepthWidth : settingNumberWidth,
      enabled: !_locked,
      onProblem: widget.onProblem,
      onChanged: (depth) => _change((o) => o.withDepth(depth)),
    ),
  );

  Widget _bookDepth() => _SettingLine(
    name: SearchSettingCopy.branch,
    unit: 'half-moves',
    tip:
        'Every reply masters play often is answered this far from the board. '
        'Past it each line goes on with the most played reply, to '
        '${MainlineConfig.fullLinePlies} half-moves in all.',
    control: SearchNumberBox(
      name: SearchSettingCopy.branch,
      empty: '${MainlineConfig.defaultBranchPlies}',
      value: _options.depth,
      min: ExpectimaxOptions.minDepth,
      max: ExpectimaxOptions.maxDepth,
      enabled: !_locked,
      onProblem: widget.onProblem,
      onChanged: (depth) => _change((o) => o.withDepth(depth)),
    ),
  );

  /// Who answers for the opponent: a model at a rating, or a database, with
  /// what fills in where it has too few games.
  List<Widget> _opponent() {
    final model = _now.opponentModel;
    final database = _options.replies != ReplySource.maia;
    return [
      _SettingLine(
        name: SearchSettingCopy.replies.$1,
        note: _options.replies == ReplySource.lichess
            ? '${SearchSettingCopy.lichessGames(_now.explorer)}, from the '
                  'Explorer tab'
            : null,
        tip:
            'What says how the opponent replies, and how often: Maia for any '
            'rating, DSC for masters, or the games of a database.',
        control: _Replies(
          settings: _now,
          enabled: !_locked,
          onProblem: widget.onProblem,
          onPicked: _set,
        ),
      ),
      if (database) _fallback(model),
      if (database && _options.maiaFallback)
        _SettingLine(
          name: SearchSettingCopy.model.$1,
          tip: SearchSettingCopy.model.$2,
          control: Segments<OpponentModel>(
            segments: [
              for (final (value, label) in SearchSettingCopy.models)
                ButtonSegment(value: value, label: Text(label)),
            ],
            selected: model,
            onChanged: _locked
                ? null
                : (chosen) => _set(_now.copyWith(opponentModel: chosen)),
          ),
        ),
      if (!database || _options.maiaFallback)
        _number(
          (
            SearchSettingCopy.opponentRating,
            'Replies are predicted for this rating, ${Settings.minElo} to '
                '${Settings.maxElo}. Replies and gaps use the same one.',
          ),
          value: _now.opponentElo,
          min: Settings.minElo,
          max: Settings.maxElo,
          onChanged: (n) => _set(_now.copyWith(opponentElo: n)),
        ),
    ];
  }

  /// Whether the model answers where the database has too few games, and how
  /// few that is.
  Widget _fallback(OpponentModel model) => _SettingLine(
    name: SearchSettingCopy.fallback(model).$1,
    unit: 'games',
    tip: SearchSettingCopy.fallback(model).$2,
    tick: _tick(
      SearchSettingCopy.fallbackTick(model),
      on: _options.maiaFallback,
      onChanged: (on) => _change((o) => o.copyWith(maiaFallback: on)),
    ),
    control: SearchNumberBox(
      name: SearchSettingCopy.fallback(model).$1,
      value: _options.fallbackUnder,
      min: 1,
      max: ExpectimaxOptions.maxFallbackUnder,
      enabled: !_locked && _options.maiaFallback,
      onChanged: (n) => _change((o) => o.copyWith(fallbackUnder: n)),
      onProblem: widget.onProblem,
    ),
  );

  /// A box left mid-number puts its setting back before it goes.
  void _fold() {
    // Only a box gives the focus up: the workspace's keys, which have it
    // otherwise, would pass it on to where no key reaches them.
    if (typingInText()) FocusManager.instance.primaryFocus?.unfocus();
    widget.onProblem(null);
    setState(() => _more = !_more);
  }

  Widget _moreSwitch(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.m),
    child: Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: _fold,
        icon: Icon(
          _more ? AppIcons.expanded : AppIcons.collapsed,
          size: IconSize.action,
        ),
        label: const Text('More settings'),
      ),
    ),
  );

  List<Widget> _rarelyChanged({required bool builds}) => [
    if (!builds)
      _number(
        SearchSettingCopy.candidateMoves,
        noted: true,
        value: _options.candidateMoves,
        min: 1,
        max: ExpectimaxOptions.maxMoves,
        onChanged: (n) => _change((o) => o.copyWith(candidateMoves: n)),
      ),
    _number(
      SearchSettingCopy.rare,
      noted: true,
      value: _options.rareOnceIn,
      min: 2,
      max: ExpectimaxOptions.maxRareOnceIn,
      orZero: true,
      onChanged: (n) => _change((o) => o.copyWith(rareOnceIn: n)),
    ),
    if (!builds) ...[
      _number(
        SearchSettingCopy.evalDepth,
        noted: true,
        value: _options.evalDepth,
        min: ExpectimaxOptions.minEvalDepth,
        max: ExpectimaxOptions.maxEvalDepth,
        onChanged: (n) => _change((o) => o.copyWith(evalDepth: n)),
      ),
      _SettingLine(
        name: SearchSettingCopy.source.$1,
        note: SearchSettingCopy.source.$2,
        control: Segments<EvaluationSource>(
          segments: [
            for (final (value, label) in SearchSettingCopy.sources)
              ButtonSegment(value: value, label: Text(label)),
          ],
          selected: _options.source,
          onChanged: _locked
              ? null
              : (source) => _change((o) => o.copyWith(source: source)),
        ),
      ),
      _SettingLine(
        name: SearchSettingCopy.bothSides.$1,
        note: SearchSettingCopy.bothSides.$2,
        tick: _tick(
          SearchSettingCopy.bothSides.$1,
          on: _options.bothSides,
          onChanged: (on) => _change((o) => o.copyWith(bothSides: on)),
        ),
      ),
      _SettingLine(
        name: SearchSettingCopy.chessDbColumn.$1,
        note: SearchSettingCopy.chessDbColumn.$2,
        tick: _tick(
          SearchSettingCopy.chessDbColumn.$1,
          on: _options.chessDbColumn,
          onChanged: (on) => _change((o) => o.copyWith(chessDbColumn: on)),
        ),
      ),
    ],
  ];

  /// A setting that is a number. [noted] says what it does under its name
  /// rather than only on hover.
  Widget _number(
    (String, String) copy, {
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
    bool orZero = false,
    bool noted = false,
  }) => _SettingLine(
    name: copy.$1,
    note: noted ? copy.$2 : null,
    tip: noted ? null : copy.$2,
    control: SearchNumberBox(
      name: copy.$1,
      value: value,
      min: min,
      max: max,
      orZero: orZero,
      enabled: !_locked,
      onChanged: (n) => onChanged(n!),
      onProblem: widget.onProblem,
    ),
  );

  Widget _tick(
    String name, {
    required bool on,
    required ValueChanged<bool> onChanged,
  }) => Checkbox(
    value: on,
    semanticLabel: name,
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    onChanged: _locked ? null : (on) => onChanged(on ?? false),
  );
}

/// The two things a search can be for, a card each: beside each other, or
/// under each other where the pane is narrow.
class _Goals extends StatelessWidget {
  const _Goals({required this.chosen, required this.onChanged});

  final SearchMethod chosen;

  /// Null while the goal cannot be changed.
  final ValueChanged<SearchMethod>? onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final cards = [
        for (final method in SearchMethod.values) _card(context, method),
      ];
      return room.maxWidth < searchGoalsBreak * textScaleOf(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.s,
              children: cards,
            )
          : IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.s,
                children: [for (final card in cards) Expanded(child: card)],
              ),
            );
    },
  );

  Widget _card(BuildContext context, SearchMethod method) {
    final text = Theme.of(context).textTheme;
    return ChoiceCard(
      chosen: method == chosen,
      onPressed: switch (onChanged) {
        final changed? => () => changed(method),
        null => null,
      },
      child: Align(
        alignment: Alignment.topLeft,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.xs,
          children: [
            Text(method.label, style: text.titleSmall),
            Text(SearchSettingCopy.goal(method), style: text.bodySmall),
          ],
        ),
      ),
    );
  }
}

/// Settings that belong together under one bold name, a hairline over it.
class _Group extends StatelessWidget {
  const _Group(this.name, this.lines);

  final String name;
  final List<Widget> lines;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: Space.l),
      Text(name, style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: Space.s),
      const Divider(height: 1),
      const SizedBox(height: Space.s),
      ...lines,
    ],
  );
}

/// One setting: its name at the left, its value at the line's end. Words and
/// a value too wide for one line stand under each other.
class _SettingLine extends StatelessWidget {
  const _SettingLine({
    required this.name,
    this.unit,
    this.tip,
    this.note,
    this.tick,
    this.control,
  });

  final String name;

  /// What the value counts, muted after the name.
  final String? unit;

  /// What the setting does, on hover, or said under it as a [note].
  final String? tip;
  final String? note;

  /// A tick box before the name, where the line is turned on and off.
  final Widget? tick;
  final Widget? control;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            text: name,
            children: [
              if (unit case final unit?)
                TextSpan(text: '  $unit', style: text.bodySmall),
            ],
          ),
          style: text.bodyMedium,
        ),
        if (note case final note?) Text(note, style: text.bodySmall),
      ],
    );
    final named = tip == null ? words : Tooltip(message: tip, child: words);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: searchSettingHeight),
        child: _SplitLine(
          words: tick == null
              ? named
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: Space.s,
                  children: [
                    tick!,
                    Flexible(child: named),
                  ],
                ),
          value: control,
        ),
      ),
    );
  }
}

/// [words] at the left and [value] at the right of one line, or under them
/// where the line would leave the words less than half of it.
class _SplitLine extends StatelessWidget {
  const _SplitLine({required this.words, required this.value});

  final Widget words;
  final Widget? value;

  @override
  Widget build(BuildContext context) => switch (value) {
    null => Align(alignment: Alignment.centerLeft, child: words),
    final value => LayoutBuilder(
      builder: (context, line) =>
          line.maxWidth < searchSettingsBreak * textScaleOf(context)
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.xs,
              children: [words, value],
            )
          : Row(
              spacing: Space.m,
              children: [
                Expanded(child: words),
                value,
              ],
            ),
    ),
  };
}

/// Where the opponent's replies come from: typed or picked, and taken as
/// soon as the words fit one source alone. Each opponent model is a choice of
/// its own, and picking one makes it the app's model; a database leaves the
/// model as it is.
class _Replies extends StatelessWidget {
  const _Replies({
    required this.settings,
    required this.enabled,
    required this.onProblem,
    required this.onPicked,
  });

  final Settings settings;
  final bool enabled;
  final ValueChanged<String?> onProblem;
  final ValueChanged<Settings> onPicked;

  static final _sources = [
    for (final model in OpponentModel.values) model.label,
    for (final source in ReplySource.values)
      if (source != ReplySource.maia) source.label,
  ];

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const ValueKey('replies'),
    width: searchRepliesWidth * textScaleOf(context),
    child: NamedByRow(
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        // Left, the box shows the setting again, which is no problem.
        onFocusChange: (inside) => inside ? null : onProblem(null),
        child: ChoiceField(
          text: settings.expectimax.replies.labelWith(settings.opponentModel),
          options: _sources,
          hint: SearchSettingCopy.replies.$1,
          enabled: enabled,
          onChanged: _typed,
        ),
      ),
    ),
  );

  /// Words that fit one source are that source, so a search started straight
  /// after uses it; until they do, the status line says which there are.
  void _typed(String text) {
    final words = text.trim().toLowerCase();
    final fits = _sources.where((s) => s.toLowerCase().contains(words));
    final exact = fits.where((s) => s.toLowerCase() == words);
    final one = exact.firstOrNull ?? (fits.length == 1 ? fits.single : null);
    final offered = fits.isEmpty ? _sources : fits;
    onProblem(
      one == null
          ? '${SearchSettingCopy.replies.$1}: ${offered.join(', ')}'
          : null,
    );
    if (one != null) _pick(one);
  }

  void _pick(String picked) {
    final model = OpponentModel.values
        .where((model) => model.label == picked)
        .firstOrNull;
    final source = model != null
        ? ReplySource.maia
        : ReplySource.values
              .where((source) => source.label == picked)
              .firstOrNull;
    if (source == null) return;
    final next = settings.copyWith(
      opponentModel: model,
      expectimax: settings.expectimax.copyWith(replies: source),
    );
    if (next != settings) onPicked(next);
  }
}
