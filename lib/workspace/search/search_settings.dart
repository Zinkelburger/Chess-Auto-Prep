import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chess/explorer_choice.dart';
import '../../chess/generation/evaluation_source.dart';
import '../../chess/generation/expectimax_options.dart';
import '../../chess/opponent_model.dart';
import '../../storage/settings.dart';
import '../../storage/settings_store.dart';
import '../../ui/listening_state.dart';
import '../../ui/segments.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';

/// What each Expectimax setting is called and the one line under it, said
/// the same way behind the tab's gear and in Settings ▸ Expectimax.
abstract final class SearchSettingCopy {
  static const depth = ('Depth', 'Half-moves searched from the board');

  static const method = (
    'Method',
    'Score moves against players, or build ChessDB\'s best lines',
  );

  /// What the depth is called where the mainline book is built.
  static const branch = 'Half-moves';
  static const replies = (
    'Replies from',
    'Which replies the opponent has, and how often each is played',
  );

  /// The tick that lets [model] answer where a database has too few games.
  static String fallbackTick(OpponentModel model) =>
      'Fall back to ${model.label}';
  static (String, String) fallback(OpponentModel model) => (
    '${fallbackTick(model)} under',
    'Where the database has fewer games than this at a position',
  );

  /// The reply sources: [model] by its own name, the databases by the
  /// names the Explorer tab gives them.
  static List<(ReplySource, String)> replySources(OpponentModel model) => [
    (ReplySource.maia, model.label),
    (ReplySource.masters, 'Masters'),
    (ReplySource.lichess, 'Lichess'),
    (ReplySource.twic, 'TWIC'),
  ];

  /// Which network predicts the opponent's replies.
  static const model = (
    'Opponent model',
    'Predicts their replies: Maia for any rating, DSC for masters',
  );

  /// The models by name.
  static final models = [
    for (final model in OpponentModel.values) (model, model.label),
  ];

  /// The Lichess games [choice] is narrowed to: `Blitz Rapid · 2200 2500`.
  static String lichessGames(ExplorerChoice choice) =>
      '${choice.speedsInOrder.map((s) => s.title).join(' ')} · '
      '${choice.ratingsInOrder.join(' ')}';

  /// The one rating every prediction of the opponent's replies uses.
  static const opponentRating = 'Opponent rating';
  static (String, String) rating(OpponentModel model) =>
      ('${model.label} rating', 'Their replies are predicted for this Elo');
  static const rootMoves = (
    'Moves compared',
    'Our best engine moves where the search starts',
  );
  static const candidateMoves = (
    'Moves compared later',
    'At each later move of ours; 1 looks deepest',
  );
  static const bothSides = (
    'Other side too',
    'Scores the other side as well; about twice the time',
  );
  static const rare = (
    'Search replies met once in',
    'This many games; rarer ones are left out, 0 leaves out none',
  );
  static const evalDepth = (
    'Engine depth',
    'Each position is scored this deep',
  );
  static const source = (
    'Evaluation',
    'What scores a position; the engine where a database cannot',
  );

  /// The evaluation sources by the name of what answers first.
  static const sources = [
    (EvaluationSource.stockfish, 'Engine'),
    (EvaluationSource.chessDb, 'ChessDB'),
    (EvaluationSource.lichess, 'Lichess'),
  ];
}

/// The Expectimax settings that are rarely changed, which the gear shows
/// under the sentence that has the others (`SearchSentence`): the method,
/// who fills in for a database, how wide the search goes on, and what scores
/// a position. Written to the same settings Settings ▸ Expectimax shows.
/// While a search runs they are shown, not changed: a search keeps the
/// settings it started with.
class SearchSettingsRows extends StatelessWidget {
  const SearchSettingsRows({
    super.key,
    required this.settings,
    required this.locked,
    required this.onProblem,
  });

  final SettingsStore settings;

  /// A search is running.
  final bool locked;

  /// What is typed cannot be taken, in words for the status line; null
  /// once it can.
  final ValueChanged<String?> onProblem;

  void _change(ExpectimaxOptions Function(ExpectimaxOptions now) edit) =>
      unawaited(
        settings.update(
          settings.value.copyWith(expectimax: edit(settings.value.expectimax)),
        ),
      );

  Widget _number(
    (String, String) copy, {
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
    bool orZero = false,
  }) => _SettingLine(
    copy: copy,
    control: SearchNumberBox(
      name: copy.$1,
      value: value,
      min: min,
      max: max,
      orZero: orZero,
      enabled: !locked,
      onChanged: (n) => onChanged(n!),
      onProblem: onProblem,
    ),
  );

  /// The tick that lets the model answer where the database has too few
  /// games, and how few that is.
  Widget _fallback(ExpectimaxOptions e, OpponentModel model) => _SettingLine(
    copy: SearchSettingCopy.fallback(model),
    leading: Checkbox(
      value: e.maiaFallback,
      semanticLabel: SearchSettingCopy.fallbackTick(model),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onChanged: locked
          ? null
          : (on) => _change((o) => o.copyWith(maiaFallback: on ?? false)),
    ),
    control: SearchNumberBox(
      name: SearchSettingCopy.fallback(model).$1,
      value: e.fallbackUnder,
      min: 1,
      max: ExpectimaxOptions.maxFallbackUnder,
      enabled: !locked && e.maiaFallback,
      onChanged: (n) => _change((o) => o.copyWith(fallbackUnder: n)),
      onProblem: onProblem,
    ),
  );

  /// The tick that searches the board for the other side as well.
  Widget _bothSides(ExpectimaxOptions e) => _SettingLine(
    copy: SearchSettingCopy.bothSides,
    leading: Checkbox(
      value: e.bothSides,
      semanticLabel: SearchSettingCopy.bothSides.$1,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onChanged: locked
          ? null
          : (on) => _change((o) => o.copyWith(bothSides: on ?? false)),
    ),
  );

  /// How often a reply must be met to be searched on, or followed by the
  /// mainline book.
  Widget _rare(ExpectimaxOptions e) => _number(
    SearchSettingCopy.rare,
    value: e.rareOnceIn,
    min: 2,
    max: ExpectimaxOptions.maxRareOnceIn,
    orZero: true,
    onChanged: (n) => _change((o) => o.copyWith(rareOnceIn: n)),
  );

  /// Who answers for the opponent where the sentence names a database:
  /// which Lichess games, whether the model fills in, which model that is
  /// and its rating. A model that alone replies is in the sentence with its
  /// rating, so neither has a second control here then.
  List<Widget> _opponent(Settings s) {
    final e = s.expectimax;
    final model = s.opponentModel;
    return [
      if (e.replies == ReplySource.lichess)
        _SettingLine(
          copy: (
            'Lichess games',
            '${SearchSettingCopy.lichessGames(s.explorer)}, from the '
                'Explorer tab',
          ),
        ),
      if (e.replies != ReplySource.maia) _fallback(e, model),
      if (e.replies != ReplySource.maia && e.maiaFallback) ...[
        const _SettingLine(copy: SearchSettingCopy.model),
        _Segments<OpponentModel>(
          name: SearchSettingCopy.model.$1,
          options: SearchSettingCopy.models,
          value: model,
          onChanged: locked
              ? null
              : (chosen) => unawaited(
                  settings.update(
                    settings.value.copyWith(opponentModel: chosen),
                  ),
                ),
        ),
        _number(
          SearchSettingCopy.rating(model),
          value: s.opponentElo,
          min: Settings.minElo,
          max: Settings.maxElo,
          onChanged: (n) => unawaited(
            settings.update(settings.value.copyWith(opponentElo: n)),
          ),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = settings.value;
    final e = s.expectimax;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SettingLine(copy: SearchSettingCopy.method),
        _Segments<SearchMethod>(
          name: SearchSettingCopy.method.$1,
          options: [for (final m in SearchMethod.values) (m, m.label)],
          value: e.method,
          onChanged: locked
              ? null
              : (m) => _change((o) => o.copyWith(method: m)),
        ),
        const SizedBox(height: Space.s),
        if (e.method == SearchMethod.practical) ...[
          ..._opponent(s),
          _number(
            SearchSettingCopy.candidateMoves,
            value: e.candidateMoves,
            min: 1,
            max: ExpectimaxOptions.maxMoves,
            onChanged: (n) => _change((o) => o.copyWith(candidateMoves: n)),
          ),
          _bothSides(e),
          _rare(e),
          _number(
            SearchSettingCopy.evalDepth,
            value: e.evalDepth,
            min: ExpectimaxOptions.minEvalDepth,
            max: ExpectimaxOptions.maxEvalDepth,
            onChanged: (n) => _change((o) => o.copyWith(evalDepth: n)),
          ),
          const _SettingLine(copy: SearchSettingCopy.source),
          _Segments<EvaluationSource>(
            name: SearchSettingCopy.source.$1,
            options: SearchSettingCopy.sources,
            value: e.source,
            onChanged: locked
                ? null
                : (source) => _change((o) => o.copyWith(source: source)),
          ),
        ] else
          _rare(e),
      ],
    );
  }
}

/// A setting's name over its one line, with its box at the row's end.
class _SettingLine extends StatelessWidget {
  const _SettingLine({required this.copy, this.control, this.leading});

  final (String, String) copy;
  final Widget? control;

  /// A tick box before the name, where the row is turned on and off.
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: settingRowHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: Row(
          children: [
            if (leading case final leading?) ...[
              leading,
              const SizedBox(width: Space.s),
            ],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(copy.$1, style: text.bodyMedium),
                  const SizedBox(height: Space.xs),
                  Text(copy.$2, style: text.labelSmall),
                ],
              ),
            ),
            if (control case final control?) ...[
              const SizedBox(width: Space.m),
              control,
            ],
          ],
        ),
      ),
    );
  }
}

/// Two or three choices side by side, as wide as the pane.
class _Segments<T extends Object> extends StatelessWidget {
  const _Segments({
    required this.name,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final String name;
  final List<(T, String)> options;
  final T value;

  /// Null while the choice cannot be changed.
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    label: name,
    child: Segments<T>(
      narrow: true,
      segments: [
        for (final (value, label) in options)
          ButtonSegment(value: value, label: Text(label)),
      ],
      selected: value,
      onChanged: onChanged == null ? null : (chosen) => onChanged!(chosen),
    ),
  );
}

/// A number typed into a box and taken as it is typed, so a search started
/// straight after uses it. What cannot be taken is said through
/// [onProblem] and leaves the setting as it was before the typing (`100` is
/// not taken as the 10 it starts with); leaving the box shows that again.
///
/// With [empty], no number is a value too, and the box says those words for
/// it until it is typed in.
class SearchNumberBox extends StatefulWidget {
  const SearchNumberBox({
    super.key,
    required this.name,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.onProblem,
    this.enabled = true,
    this.orZero = false,
    this.empty,
    this.width = settingNumberWidth,
  });

  /// What the number is, for the problem's words and a screen reader.
  final String name;
  final int? value;
  final int min;
  final int max;

  /// Zero is taken as well as [min] to [max].
  final bool orZero;
  final bool enabled;

  final String? empty;

  /// At the normal text size; the box grows with the text.
  final double width;
  final ValueChanged<int?> onChanged;
  final ValueChanged<String?> onProblem;

  @override
  State<SearchNumberBox> createState() => _SearchNumberBoxState();
}

class _SearchNumberBoxState extends State<SearchNumberBox>
    with ListeningState<SearchNumberBox> {
  late final _box = TextEditingController(text: _shown);
  final _focus = FocusNode();

  /// The setting as it was when the typing began.
  int? _before;

  String get _shown => widget.value?.toString() ?? widget.empty ?? '';

  String get _range =>
      '${widget.name}: ${widget.min} to ${widget.max}'
      '${widget.orZero ? ', or 0' : ''}'
      '${widget.empty == null ? '' : ', or empty'}';

  @override
  Listenable listenableOf(SearchNumberBox widget) => _focus;

  @override
  void initState() {
    super.initState();
    _before = widget.value;
  }

  @override
  void didUpdateWidget(SearchNumberBox old) {
    super.didUpdateWidget(old);
    if ((old.value != widget.value || old.empty != widget.empty) &&
        !_focus.hasFocus) {
      _box.text = _shown;
    }
  }

  @override
  void dispose() {
    stopListening();
    _focus.dispose();
    _box.dispose();
    super.dispose();
  }

  @override
  void changed() {
    if (_focus.hasFocus) {
      _before = widget.value;
      // What is typed takes the value's place.
      _box.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _box.text.length,
      );
      return;
    }
    if (_box.text != _shown) {
      _box.text = _shown;
      widget.onProblem(null);
    }
  }

  void _typed(String text) {
    if (!mounted) return;
    final trimmed = text.trim();
    final typed = int.tryParse(trimmed);
    final taken = trimmed.isEmpty
        ? widget.empty != null
        : typed != null &&
              (typed >= widget.min && typed <= widget.max ||
                  widget.orZero && typed == 0);
    widget.onProblem(taken ? null : _range);
    final next = taken ? typed : _before;
    if (next != widget.value) widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SizedBox(
      width: widget.width * textScaleOf(context),
      child: Semantics(
        label: widget.name,
        child: TextField(
          controller: _box,
          focusNode: _focus,
          enabled: widget.enabled,
          textAlign: TextAlign.center,
          style: monoText.copyWith(color: text.bodyMedium?.color),
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: _typed,
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(
              horizontal: Space.xs,
              vertical: Space.s,
            ),
            border: OutlineInputBorder(),
          ),
        ),
      ),
    );
  }
}
