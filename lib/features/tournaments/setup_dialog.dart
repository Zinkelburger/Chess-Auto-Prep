import 'dart:async';

import 'package:chessground/chessground.dart';
import 'package:collection/collection.dart';
import 'package:dartchess/dartchess.dart' show Setup, Side;
import 'package:flutter/material.dart';

import '../../chess/fen.dart';
import '../../chess/position_setup.dart';
import '../../chess/tournament/config.dart';
import '../../ui/app_icons.dart';
import '../../ui/check_row.dart';
import '../../ui/choice_field.dart';
import '../../ui/dialog_content.dart';
import '../../ui/field_row.dart';
import '../../ui/form_dialog.dart';
import '../../ui/number_field.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import '../../ui/tool_button.dart';
import '../../workspace/board/board_editor.dart';

Future<TournamentConfig?> tournamentSetup(
  BuildContext context, {
  required List<TournamentEngine> engines,
  required Fen position,
  TournamentConfig? previous,
}) => showDialog<TournamentConfig>(
  context: context,
  builder: (_) =>
      _Setup(engines: engines, position: position, previous: previous),
);

class _Setup extends StatefulWidget {
  const _Setup({required this.engines, required this.position, this.previous});
  final List<TournamentEngine> engines;
  final Fen position;
  final TournamentConfig? previous;
  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> {
  late final _name = TextEditingController(text: widget.previous?.name ?? '');
  late final _fen = TextEditingController(
    text: widget.previous?.root.value ?? Fen.initial.value,
  );
  late final _seats = [...?widget.previous?.engines];
  late final _time = <String, Object?>{...?(widget.previous?.time)};
  late final _rules = <String, Object?>{...?(widget.previous?.adjudication)};
  late final _values = <String, Object?>{...?(widget.previous?.json)};

  /// The run as the form stands: a number not set shows what it is played by.
  TournamentConfig get _draft => TournamentConfig({
    ..._values,
    'timeControl': _time,
    'adjudication': _rules,
  });
  String? _problem;
  @override
  void initState() {
    super.initState();
    if (_seats.isEmpty) {
      _seats.addAll([
        TournamentEngine.bundled('Stockfish A'),
        TournamentEngine.bundled('Stockfish B'),
      ]);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _fen.dispose();
    super.dispose();
  }

  void _change(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  Widget build(BuildContext context) => FormDialog(
    title: widget.previous == null ? 'New tournament' : 'Configure next run',
    width: dialogWide,
    confirm: 'Start new run',
    confirmIcon: AppIcons.run,
    onConfirm: _start,
    canFail: true,
    problem: _problem,
    body: DialogFields(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.m,
        children: [
          TextField(
            controller: _name,
            autofocus: widget.previous == null,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          for (var i = 0; i < _seats.length; i++) _seat(i),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () =>
                  _change(() => _seats.add(TournamentEngine.bundled())),
              icon: const Icon(AppIcons.add, size: IconSize.action),
              label: const Text('Add engine'),
            ),
          ),
          _startPosition(),
          _sideBySide(_schedule(), _timeControl()),
          _adjudicationFold(),
        ],
      ),
    ),
  );

  /// What is played beside how long it may take, one over the other in a
  /// window too narrow for both.
  Widget _sideBySide(List<Widget> left, List<Widget> right) => LayoutBuilder(
    builder: (context, room) {
      Widget column(List<Widget> rows) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      );
      if (room.maxWidth < tournamentColumnsWidth * textScaleOf(context)) {
        return column([...left, ...right]);
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: column(left)),
          const SizedBox(width: Space.xl),
          Expanded(child: column(right)),
        ],
      );
    },
  );

  List<Widget> _schedule() => [
    _choices('Format', _values, 'format', {
      'roundRobin': 'Round robin',
      'gauntlet': 'Gauntlet',
    }, 'roundRobin'),
    _number(
      'Games per pairing',
      _values,
      'gamesPerPairing',
      _draft.gamesPerPairing,
      1,
      1000,
    ),
    _number(
      'Simultaneous games',
      _values,
      'concurrency',
      _draft.concurrency,
      1,
      64,
    ),
    _toggle('Alternate colors', _values, 'alternateColors', true),
    _toggle('Annotate evaluations', _values, 'annotateMoves', false),
  ];

  List<Widget> _timeControl() => [
    _choices('Time control', _time, 'kind', {
      'movetime': 'Time per move',
      'incremental': 'Clock + increment',
      'fixedDepth': 'Fixed depth',
      'fixedNodes': 'Fixed nodes',
    }, 'movetime'),
    ..._limits(),
    _presets(),
  ];

  Widget _adjudicationFold() => ExpansionTile(
    title: Text('Adjudication', style: Theme.of(context).textTheme.bodyMedium),
    // In line with the rows over it, and with no rules of its own.
    tilePadding: EdgeInsets.zero,
    shape: const Border(),
    collapsedShape: const Border(),
    dense: true,
    children: _adjudication(),
  );

  /// The FEN the games start from beside a small board showing it, greyed
  /// while no game could start from it; typed, taken from the board on
  /// screen, or set up in the board editor.
  Widget _startPosition() {
    final setup = SetupEdits.read(_fen.text);
    final playable = setup != null && setup.illegal == null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Opacity(
          opacity: playable ? 1 : 0.4,
          child: StaticChessboard(
            size: setupPreviewSize,
            orientation: Side.white,
            fen: (setup ?? Setup.standard).fen,
            settings: BoardTheme.of(context).previewSettings,
          ),
        ),
        const SizedBox(width: Space.m),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _fen,
                style: monoText,
                onChanged: (_) => _change(() {}),
                decoration: InputDecoration(
                  labelText: 'Starting FEN',
                  errorText: playable ? null : 'Use a legal starting FEN.',
                ),
              ),
              Wrap(
                children: [
                  TextButton(
                    onPressed: () =>
                        _change(() => _fen.text = Fen.initial.value),
                    child: const Text('Start position'),
                  ),
                  TextButton(
                    onPressed: () =>
                        _change(() => _fen.text = widget.position.value),
                    child: const Text('Current board'),
                  ),
                  TextButton(
                    onPressed: () => unawaited(_editPosition()),
                    child: const Text('Edit position'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _editPosition() async {
    final start = playableFen(_fen.text) ?? Fen.initial;
    final edited = await showBoardEditor(context, initial: start);
    if (edited != null) _change(() => _fen.text = edited.value);
  }

  // ChoiceField submits its displayed text. Give every suggestion a unique
  // label, including when a registered name already contains a suffix.
  late final Map<String, TournamentEngine> _options = _engineOptions();

  Map<String, TournamentEngine> _engineOptions() {
    final engines = [TournamentEngine.bundled(), ...widget.engines];
    for (final seat in widget.previous?.engines ?? const <TournamentEngine>[]) {
      if (!engines.any(
        (e) => const DeepCollectionEquality().equals(e.json, seat.json),
      )) {
        engines.add(seat);
      }
    }
    final names = {for (final engine in engines) engine.name};
    final options = <String, TournamentEngine>{};
    for (final engine in engines) {
      var label = engine.name;
      if (options.containsKey(label)) {
        var suffix = 2;
        do {
          label = '${engine.name} ($suffix)';
          suffix++;
        } while (names.contains(label) || options.containsKey(label));
      }
      options[label] = engine;
    }
    return options;
  }

  Widget _seat(int index) {
    final engine = _seats[index];
    final options = _options.entries;
    final selected =
        options.where((e) => identical(e.value, engine)).firstOrNull ??
        options
            .where(
              (e) => const DeepCollectionEquality().equals(
                e.value.json,
                engine.json,
              ),
            )
            .firstOrNull;
    return Row(
      children: [
        Expanded(
          child: ChoiceField(
            text: selected?.key ?? engine.name,
            hint: 'Engine ${index + 1}',
            options: _options.keys.toList(),
            onChanged: (name) {
              final found = _options[name];
              if (found != null) _change(() => _seats[index] = found);
            },
          ),
        ),
        ToolButton(
          icon: AppIcons.remove,
          tooltip: 'Remove engine ${index + 1}',
          onPressed: _seats.length > 2
              ? () => _change(() => _seats.removeAt(index))
              : null,
        ),
      ],
    );
  }

  Widget _number(
    String name,
    Map<String, Object?> data,
    String key,
    int value,
    int min,
    int max, {
    String? tooltip,
  }) => FieldRow(
    label: name,
    tooltip: tooltip,
    child: NumberField(
      label: name,
      value: value,
      min: min,
      max: max,
      onChanged: (n) => _change(() => data[key] = n),
    ),
  );
  Widget _toggle(
    String name,
    Map<String, Object?> data,
    String key,
    bool value,
  ) => CheckRow(
    label: name,
    value: switch (data[key]) {
      final bool set => set,
      _ => value,
    },
    onChanged: (n) => _change(() => data[key] = n),
  );
  Widget _choices(
    String name,
    Map<String, Object?> data,
    String key,
    Map<String, String> options,
    String fallback,
  ) => FieldRow(
    label: name,
    child: SizedBox(
      width: tournamentChoiceWidth * textScaleOf(context),
      child: ChoiceField(
        text: options[data[key] ?? fallback] ?? options[fallback]!,
        options: options.values.toList(),
        hint: name,
        onChanged: (text) {
          final found = options.entries
              .where((e) => e.value == text)
              .firstOrNull;
          if (found != null) _change(() => data[key] = found.key);
        },
      ),
    ),
  );

  /// One click sets the whole time control; the fields above stay for a
  /// custom one, and a chip is lit while the fields still say what it set.
  Widget _presets() {
    final current = describeTime(_time);
    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: Wrap(
        spacing: Space.xs,
        runSpacing: Space.xs,
        children: [
          for (final preset in tournamentTimePresets)
            ToggleChip(
              label: preset.label,
              tooltip: describeTime(preset.time),
              selected: describeTime(preset.time) == current,
              onSelected: (_) => _change(
                () => _time
                  ..clear()
                  ..addAll(preset.time),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _limits() => switch (_time['kind'] ?? 'movetime') {
    'incremental' => [
      _number('Initial clock (ms)', _time, 'baseMs', _draft.baseMs, 1, 3600000),
      _number(
        'Increment (ms)',
        _time,
        'incrementMs',
        _draft.incrementMs,
        0,
        60000,
      ),
      _number(
        'Moves per period',
        _time,
        'movesPerSession',
        _draft.movesPerSession,
        0,
        1000,
        tooltip: '0 is sudden death',
      ),
    ],
    'fixedDepth' => [_number('Depth', _time, 'depth', _draft.depth, 1, 128)],
    'fixedNodes' => [
      _number('Nodes', _time, 'nodes', _draft.nodes, 1, 2000000000),
    ],
    _ => [
      _number(
        'Time per move (ms)',
        _time,
        'movetimeMs',
        _draft.movetimeMs,
        1,
        3600000,
      ),
    ],
  };
  List<Widget> _adjudication() => [
    _number('Maximum moves', _rules, 'maxMoves', _draft.maxMoves, 1, 10000),
    _toggle('Fifty-move rule', _rules, 'fiftyMoveRule', true),
    _toggle('Threefold repetition', _rules, 'threefoldRepetition', true),
    _toggle('Adjudicate draws', _rules, 'drawEnabled', true),
    _number(
      'Draw from move',
      _rules,
      'drawMoveNumber',
      _draft.drawMoveNumber,
      1,
      10000,
    ),
    _number(
      'Consecutive level moves',
      _rules,
      'drawMoveCount',
      _draft.drawMoveCount,
      1,
      1000,
    ),
    _number(
      'Draw threshold (cp)',
      _rules,
      'drawScoreCp',
      _draft.drawScoreCp,
      0,
      10000,
    ),
    _toggle('Adjudicate resignation', _rules, 'resignEnabled', true),
    _toggle('Both engines must agree', _rules, 'twoSidedResign', true),
    _number(
      'Consecutive losing moves',
      _rules,
      'resignMoveCount',
      _draft.resignMoveCount,
      1,
      1000,
    ),
    _number(
      'Resignation threshold (cp)',
      _rules,
      'resignScoreCp',
      _draft.resignScoreCp,
      1,
      32000,
    ),
  ];
  void _start() {
    FocusScope.of(context).unfocus();
    final value = TournamentConfig({
      ..._values,
      'name': _name.text.trim(),
      'startFen': _fen.text.trim(),
      'engines': _seats.map((e) => e.json).toList(),
      'timeControl': _time,
      'adjudication': _rules,
    });
    if (value.problem case final message?) {
      _change(() => _problem = message);
      return;
    }
    Navigator.pop(context, value);
  }
}
