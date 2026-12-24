import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../../chess/explorer_choice.dart';
import '../../chess/game_filter.dart';
import '../../ui/app_icons.dart';
import '../../ui/choice_field.dart';
import '../../ui/column_top.dart' show wordsWidth;
import '../../ui/fold_button.dart';
import '../../ui/list_sizes.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import '../../ui/tool_button.dart';
import 'explorer.dart';

/// The top of the Explorer tab: the databases side by side, the chosen one
/// pressed, and at the end `Filters` for the one that can be narrowed.
/// The filters fold away under it so the table keeps the room.
class ExplorerSourceBar extends StatefulWidget {
  const ExplorerSourceBar({
    super.key,
    required this.explorer,
    this.book,
    this.thisFile,
    this.onDownload,
    this.onSearchGames,
  });

  /// Under the databases while `This file` is chosen: what narrows the
  /// file's games, which is the business of the mode that opened it.
  final Widget? thisFile;

  final Explorer explorer;
  final VoidCallback? onDownload;

  /// Beside TWIC: asked for every game that reached the position, of the
  /// ones its filter keeps. Null offers none.
  final ValueChanged<GameFilter>? onSearchGames;

  /// Beside the databases while `Book` is chosen: which book, and the way
  /// to edit them.
  final Widget? book;

  @override
  State<ExplorerSourceBar> createState() => _ExplorerSourceBarState();
}

class _ExplorerSourceBarState extends State<ExplorerSourceBar> {
  bool _unfolded = false;

  Explorer get _explorer => widget.explorer;

  bool get _twic => _explorer.choice.source == ExplorerSource.twic;

  /// Asks for every game that reached the position, not the few listed; null
  /// where there is no such way.
  VoidCallback? get _search {
    final (rules, search) = (_explorer.everyGame, widget.onSearchGames);
    return rules == null || search == null ? null : () => search(rules);
  }

  void _fold() => setState(() => _unfolded = !_unfolded);

  @override
  Widget build(BuildContext context) {
    final choice = _explorer.choice;
    final narrowable = choice.source == ExplorerSource.lichess || _twic;
    final unfolded = narrowable && _unfolded;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.s, 0),
          child: LayoutBuilder(
            builder: (context, room) {
              final fit = _SourcesFit.of(
                context,
                _explorer.sources,
                room.maxWidth,
              );
              return fit == _SourcesFit.field
                  ? _narrow(narrowable: narrowable)
                  : _wide(
                      narrow: fit == _SourcesFit.tight,
                      narrowable: narrowable,
                    );
            },
          ),
        ),
        if (choice.source == ExplorerSource.thisFile) ?_fileBar(),
        if (unfolded)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: _twic
                ? _TwicFilters(explorer: _explorer)
                : _LichessFilters(explorer: _explorer),
          ),
        const SizedBox(height: Space.xs),
      ],
    );
  }

  /// The databases side by side, and what goes with the chosen one after
  /// them, or under them where the card is too narrow for both.
  Widget _wide({required bool narrow, required bool narrowable}) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      _Sources(explorer: _explorer, narrow: narrow),
      ?_about(),
      if (_twic && widget.onDownload != null)
        TextButton.icon(
          onPressed: widget.onDownload,
          icon: const Icon(AppIcons.download, size: IconSize.action),
          label: const Text('Download TWIC…'),
        ),
      if (_twic && widget.onSearchGames != null)
        Tooltip(
          message: _searchTip,
          child: TextButton.icon(
            onPressed: _search,
            icon: const Icon(AppIcons.search, size: IconSize.action),
            label: const Text('Search in Databases'),
          ),
        ),
      if (narrowable)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: explorerTrailingMaxWidth),
          child: FoldButton(
            label: 'Filters',
            unfolded: _unfolded,
            onPressed: _fold,
          ),
        ),
    ],
  );

  /// Too narrow for the databases side by side: one box to type or pick one
  /// in, and what goes with it as symbols at the end of its line, so the
  /// table starts where it does for any of them.
  Widget _narrow({required bool narrowable}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(child: _SourceField(explorer: _explorer)),
          if (_twic && widget.onDownload != null)
            ToolButton(
              icon: AppIcons.download,
              tooltip: 'Download TWIC…',
              onPressed: widget.onDownload,
              extent: _symbol,
            ),
          if (_twic && widget.onSearchGames != null)
            ToolButton(
              icon: AppIcons.search,
              tooltip: 'Search in Databases\n$_searchTip',
              onPressed: _search,
              extent: _symbol,
            ),
          if (narrowable)
            ToolButton(
              icon: AppIcons.filter,
              tooltip: 'Filters',
              selected: _explorer.choice.narrowed,
              onPressed: _fold,
              extent: _symbol,
            ),
        ],
      ),
      ?_about(),
    ],
  );

  static const _symbol = Size.square(columnButtonSize);
  static const _searchTip = 'Every game that reached this position';

  /// Which book, and the way to edit them; or what a source on this machine
  /// answers over.
  Widget? _about() {
    final words = _explorer.summary;
    final about = _explorer.choice.source == ExplorerSource.book
        ? widget.book
        : words == null
        ? null
        : _Summary(words);
    return about == null
        ? null
        : ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: explorerTrailingMaxWidth,
            ),
            child: about,
          );
  }

  /// The mode's own row under the databases, for `This file`.
  Widget? _fileBar() => switch (widget.thisFile) {
    final bar? => Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, 0),
      child: bar,
    ),
    null => null,
  };
}

/// How the databases are shown in the room there is.
enum _SourcesFit {
  /// Side by side.
  roomy,

  /// Side by side, closer to the borders between them.
  tight,

  /// One box to type or pick a database in.
  field;

  /// The databases share the row evenly, so each needs what the widest does.
  static _SourcesFit of(
    BuildContext context,
    List<ExplorerSource> sources,
    double room,
  ) {
    final style = Theme.of(context).textTheme.labelLarge;
    final words = [
      for (final source in sources) wordsWidth(context, source.title, style),
    ].fold(0.0, max);
    double needed(double inset) =>
        sources.length * (words + 2 * inset + _border);
    return needed(Space.s) <= room
        ? roomy
        : needed(Space.xs) * _least <= room
        ? tight
        : field;
  }

  /// How much smaller they may be set, all alike, to stay side by side.
  static const _least = 0.9;

  /// The border each adds to its words and padding.
  static const _border = 1.0;
}

/// The databases side by side, the chosen one pressed.
class _Sources extends StatelessWidget {
  const _Sources({required this.explorer, required this.narrow});

  final Explorer explorer;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final choice = explorer.choice;
    return Segments<ExplorerSource>(
      segments: [
        for (final source in explorer.sources)
          ButtonSegment(value: source, label: Text(source.title)),
      ],
      selected: choice.source,
      narrow: narrow,
      onChanged: (picked) => explorer.choose(choice.copyWith(source: picked)),
    );
  }
}

/// The databases as one box to type or pick one in.
class _SourceField extends StatelessWidget {
  const _SourceField({required this.explorer});

  final Explorer explorer;

  @override
  Widget build(BuildContext context) {
    final choice = explorer.choice;
    final sources = explorer.sources;
    return Padding(
      // The box's name sits on its edge, half of it above.
      padding: const EdgeInsets.only(top: Space.s),
      child: ChoiceField(
        text: choice.source.title,
        options: [for (final source in sources) source.title],
        hint: 'Database',
        onSubmitted: (title) {
          for (final source in sources) {
            if (source.title == title) {
              explorer.choose(choice.copyWith(source: source));
            }
          }
        },
      ),
    );
  }
}

/// What a source on this machine answers over, in muted words where the
/// filters of the online databases would be.
class _Summary extends StatelessWidget {
  const _Summary(this.words);

  final String words;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: Space.s, right: Space.s),
      child: Text(
        words,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.right,
        style: theme.textTheme.bodySmall,
      ),
    );
  }
}

/// TWIC's one narrowing.
class _TwicFilters extends StatelessWidget {
  const _TwicFilters({required this.explorer});

  final Explorer explorer;

  @override
  Widget build(BuildContext context) {
    final choice = explorer.choice;
    return Align(
      alignment: Alignment.centerLeft,
      child: ToggleChip(
        label: 'Classical OTB only',
        selected: choice.classicalOnly,
        onSelected: (on) => explorer.choose(choice.copyWith(classicalOnly: on)),
      ),
    );
  }
}

/// The speeds and the rating bands the Lichess database is narrowed by.
/// The last chip of a row cannot be turned off: a request for no speed or
/// no rating is one Lichess answers with nothing.
class _LichessFilters extends StatelessWidget {
  const _LichessFilters({required this.explorer});

  final Explorer explorer;

  @override
  Widget build(BuildContext context) {
    final choice = explorer.choice;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ChipRow(
          label: 'Speed',
          chips: [
            for (final speed in LichessSpeed.values)
              ToggleChip(
                label: speed.title,
                selected: choice.speeds.contains(speed),
                onSelected: (on) => _speed(choice, speed, on),
              ),
          ],
        ),
        const SizedBox(height: Space.xs),
        _ChipRow(
          label: 'Rating',
          chips: [
            for (final rating in lichessRatings)
              ToggleChip(
                label: '$rating',
                selected: choice.ratings.contains(rating),
                onSelected: (on) => _rating(choice, rating, on),
              ),
          ],
        ),
      ],
    );
  }

  void _speed(ExplorerChoice choice, LichessSpeed speed, bool on) {
    final speeds = {...choice.speeds};
    if (on) {
      speeds.add(speed);
    } else if (speeds.length > 1) {
      speeds.remove(speed);
    }
    explorer.choose(choice.copyWith(speeds: speeds));
  }

  void _rating(ExplorerChoice choice, int rating, bool on) {
    final ratings = {...choice.ratings};
    if (on) {
      ratings.add(rating);
    } else if (ratings.length > 1) {
      ratings.remove(rating);
    }
    explorer.choose(choice.copyWith(ratings: ratings));
  }
}

/// A muted label in its own gutter, then the chips.
class _ChipRow extends StatelessWidget {
  const _ChipRow({required this.label, required this.chips});

  final String label;
  final List<Widget> chips;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: explorerMoveWidth,
          height: explorerChipHeight,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(label, style: theme.textTheme.labelSmall),
          ),
        ),
        Expanded(
          child: Wrap(spacing: Space.xs, runSpacing: Space.xs, children: chips),
        ),
      ],
    );
  }
}
