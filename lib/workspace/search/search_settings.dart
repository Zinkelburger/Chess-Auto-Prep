import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chess/explorer_choice.dart';
import '../../chess/generation/evaluation_source.dart';
import '../../chess/generation/expectimax_options.dart';
import '../../chess/opponent_model.dart';
import '../../ui/listening_state.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';

/// What each Expectimax setting is called and the one line under it, said
/// the same way in the tab's own Settings and in Settings ▸ Expectimax.
abstract final class SearchSettingCopy {
  static const depth = ('Depth', 'Half-moves searched from the board');

  static const method = (
    'Goal',
    'Score each move against players, or build lines of ChessDB\'s best play',
  );

  /// What each goal gives, under its name.
  static String goal(SearchMethod method) => switch (method) {
    SearchMethod.practical =>
      'What each move should bring against real players',
    SearchMethod.mainline =>
      'ChessDB\'s best move against each reply masters play',
  };

  /// What the depth is called where lines are built.
  static const branch = 'Replies followed for';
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
    'Skip replies rarer than 1 in',
    'This many games; 0 skips none',
  );
  static const evalDepth = (
    'Engine depth',
    'Each position is scored this deep',
  );
  static const source = (
    'Evaluation',
    'What scores a position; the engine where a database cannot',
  );

  static const chessDbColumn = (
    'ChessDB column',
    'Its evaluation of each move, looked up online',
  );

  /// The evaluation sources by the name of what answers first.
  static const sources = [
    (EvaluationSource.stockfish, 'Engine'),
    (EvaluationSource.chessDb, 'ChessDB'),
    (EvaluationSource.lichess, 'Lichess'),
  ];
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
