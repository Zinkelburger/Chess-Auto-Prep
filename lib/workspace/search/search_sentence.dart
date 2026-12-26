import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/generation/expectimax_options.dart';
import '../../chess/generation/mainline_book.dart' show MainlineConfig;
import '../../chess/opponent_model.dart';
import '../../storage/settings.dart';
import '../../storage/settings_store.dart';
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/choice_field.dart';
import '../../ui/field_row.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../document/document_session.dart';
import 'search_settings.dart';

/// What the next search will do, said as a sentence whose values are typed
/// where they stand: for whom, how many moves are compared, whose replies
/// they meet and how far it looks. A value that has no part in the search is
/// not in the sentence; what is rarely changed is behind the gear
/// ([SearchSettingsRows]).
///
/// Example: `For Black compare the best 4 moves / against players rated 2200
/// as Maia predicts them / looking ahead until paused`.
class SearchSentence extends StatelessWidget {
  const SearchSentence({
    super.key,
    required this.settings,
    required this.session,
    required this.locked,
    required this.onProblem,
  });

  final SettingsStore settings;
  final DocumentSession session;

  /// A search is running: it keeps what it was started with.
  final bool locked;

  /// What is typed in a box and cannot be taken, or null once it can.
  final ValueChanged<String?> onProblem;

  ExpectimaxOptions get _options => settings.value.expectimax;

  void _setOptions(ExpectimaxOptions options) =>
      unawaited(settings.update(settings.value.copyWith(expectimax: options)));

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (_options.method == SearchMethod.mainline) ...[
        _Clause([
          const Text('For'),
          _side(),
          const Text('play ChessDB\'s best moves'),
        ]),
        _Clause([
          const Text('against the replies masters play for'),
          _bookDepth(),
          const Text('half-moves'),
        ]),
      ] else ...[
        _Clause([
          const Text('For'),
          _side(),
          const Text('compare the best'),
          _moves(),
          Text(_options.rootMoves == 1 ? 'move' : 'moves'),
        ]),
        _Clause([
          if (_options.replies == ReplySource.maia) ...[
            const Text('against players rated'),
            _rating(),
            const Text('as'),
            _replies(context),
            const Text('predicts them'),
          ] else ...[
            const Text('against replies from'),
            _replies(context),
          ],
        ]),
        _Clause([
          const Text('looking ahead'),
          _depth(),
          if (_options.depth != null) const Text('half-moves'),
        ]),
      ],
    ],
  );

  /// The side the search is for, which is the bottom of the board, as a
  /// button that turns the board to the other.
  Widget _side() => SearchSideButton(session: session, enabled: !locked);

  Widget _moves() => Tooltip(
    message: 'The engine\'s best moves here, compared with each other.',
    child: SearchNumberBox(
      name: SearchSettingCopy.rootMoves.$1,
      value: _options.rootMoves,
      min: 1,
      max: ExpectimaxOptions.maxMoves,
      width: searchCountWidth,
      enabled: !locked,
      onProblem: onProblem,
      onChanged: (n) => _setOptions(_options.copyWith(rootMoves: n)),
    ),
  );

  Widget _rating() => Tooltip(
    message:
        'The opponent\'s rating, ${Settings.minElo} to ${Settings.maxElo}. '
        'Replies and gaps use the same one.',
    child: SearchNumberBox(
      name: SearchSettingCopy.opponentRating,
      value: settings.value.opponentElo,
      min: Settings.minElo,
      max: Settings.maxElo,
      enabled: !locked,
      onProblem: onProblem,
      onChanged: (n) =>
          unawaited(settings.update(settings.value.copyWith(opponentElo: n))),
    ),
  );

  Widget _depth() => Tooltip(
    message:
        'Half-moves searched from the board: 2 is a move each. Empty goes on '
        'until paused.',
    child: SearchNumberBox(
      name: SearchSettingCopy.depth.$1,
      empty: 'until paused',
      value: _options.depth,
      min: ExpectimaxOptions.minDepth,
      max: ExpectimaxOptions.maxDepth,
      width: _options.depth == null ? searchDepthWidth : searchCountWidth,
      enabled: !locked,
      onProblem: onProblem,
      onChanged: (depth) => _setOptions(_options.withDepth(depth)),
    ),
  );

  Widget _bookDepth() => Tooltip(
    message:
        'Every reply masters play often is answered this many half-moves '
        'from the board. Past it each line goes on with the most played '
        'reply, to ${MainlineConfig.fullLinePlies} half-moves in all.',
    child: SearchNumberBox(
      name: SearchSettingCopy.branch,
      empty: '${MainlineConfig.defaultBranchPlies}',
      value: _options.depth,
      min: ExpectimaxOptions.minDepth,
      max: ExpectimaxOptions.maxDepth,
      width: searchCountWidth,
      enabled: !locked,
      onProblem: onProblem,
      onChanged: (depth) => _setOptions(_options.withDepth(depth)),
    ),
  );

  /// Where the opponent's replies come from: typed or picked, and taken as
  /// soon as the words fit one source alone. Each opponent model is a choice of its own, and picking one
  /// makes it the app's model; a database leaves the model as it is.
  Widget _replies(BuildContext context) => Tooltip(
    key: const ValueKey('replies'),
    message:
        'What says how the opponent replies, and how often: Maia for any '
        'rating, DSC for masters, or the games of a database.',
    child: SizedBox(
      width:
          textScaleOf(context) *
          (_options.replies == ReplySource.maia
              ? searchModelWidth
              : searchDatabaseWidth),
      child: _inLine(
        context,
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          // Left, the box shows the setting again, which is no problem.
          onFocusChange: (inside) => inside ? null : onProblem(null),
          child: ChoiceField(
            text: _options.replies.labelWith(settings.value.opponentModel),
            options: _sources,
            hint: SearchSettingCopy.replies.$1,
            enabled: !locked,
            onChanged: _repliesTyped,
          ),
        ),
      ),
    ),
  );

  /// [field] with its name left to the sentence, and as low as the number
  /// boxes it stands in line with.
  static Widget _inLine(BuildContext context, Widget field) {
    final theme = Theme.of(context);
    return NamedByRow(
      child: Theme(
        data: theme.copyWith(
          inputDecorationTheme: theme.inputDecorationTheme.copyWith(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: Space.s,
              vertical: Space.xs,
            ),
          ),
        ),
        child: field,
      ),
    );
  }

  static final _sources = [
    for (final model in OpponentModel.values) model.label,
    for (final source in ReplySource.values)
      if (source != ReplySource.maia) source.label,
  ];

  /// Words that fit one source are that source, so a search started straight
  /// after uses it; until they do, the status line says which there are.
  void _repliesTyped(String text) {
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
    if (one != null) _repliesPicked(one);
  }

  void _repliesPicked(String picked) {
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
  }
}

/// One clause of the sentence on a line of its own; a pane too narrow for it
/// breaks it between its words and its values.
class _Clause extends StatelessWidget {
  const _Clause(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: Space.xs),
    child: DefaultTextStyle.merge(
      style: Theme.of(context).textTheme.bodyMedium,
      child: Wrap(
        spacing: Space.s,
        runSpacing: Space.s,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: children,
      ),
    ),
  );
}

/// The side a search is for, which is the bottom of the board, as a button
/// that turns the board to the other.
class SearchSideButton extends StatelessWidget {
  const SearchSideButton({
    super.key,
    required this.session,
    required this.enabled,
  });

  final DocumentSession session;

  /// Off while a search runs, which keeps the side it was started for.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final white = session.orientation == Side.white;
    return Tooltip(
      message: AppKey.flip.tip(
        'Search for ${white ? 'Black' : 'White'} and turn the board',
      ),
      child: TextButton.icon(
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: Space.xs),
        ),
        onPressed: enabled ? session.flip : null,
        icon: const Icon(AppIcons.flip, size: IconSize.action),
        label: Text(
          white ? 'White' : 'Black',
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}
