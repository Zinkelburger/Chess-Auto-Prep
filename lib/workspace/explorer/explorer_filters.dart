import 'package:flutter/material.dart';

import '../../chess/explorer_choice.dart';
import '../../chess/game_filter.dart';
import '../../ui/app_icons.dart';
import '../../ui/choice_field.dart';
import '../../ui/fold_button.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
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

  @override
  Widget build(BuildContext context) {
    final choice = _explorer.choice;
    final narrowable =
        choice.source == ExplorerSource.lichess ||
        choice.source == ExplorerSource.twic;
    final unfolded = narrowable && _unfolded;
    final summary = _explorer.summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.s, 0),
          // The end of the row goes under the databases when the card is
          // too narrow for both, and the databases become one box to type
          // or pick a database in when it is too narrow for them alone:
          // nothing is cut off.
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _Sources(explorer: _explorer),
              if (choice.source == ExplorerSource.book && widget.book != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: explorerTrailingMaxWidth,
                  ),
                  child: widget.book,
                ),
              if (choice.source == ExplorerSource.twic &&
                  widget.onDownload != null)
                TextButton.icon(
                  onPressed: widget.onDownload,
                  icon: const Icon(AppIcons.download, size: IconSize.action),
                  label: const Text('Download TWIC…'),
                ),
              if (choice.source == ExplorerSource.twic)
                if (widget.onSearchGames case final search?)
                  _SearchButton(explorer: _explorer, onSearch: search),
              if (summary != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: explorerTrailingMaxWidth,
                  ),
                  child: _Summary(summary),
                ),
              if (narrowable)
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: explorerTrailingMaxWidth,
                  ),
                  child: FoldButton(
                    label: 'Filters',
                    unfolded: unfolded,
                    onPressed: () => setState(() => _unfolded = !_unfolded),
                  ),
                ),
            ],
          ),
        ),
        if (choice.source == ExplorerSource.thisFile) ?_fileBar(),
        if (unfolded)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: switch (choice.source) {
              ExplorerSource.lichess => _LichessFilters(explorer: _explorer),
              ExplorerSource.twic => _TwicFilters(explorer: _explorer),
              ExplorerSource.book ||
              ExplorerSource.masters ||
              ExplorerSource.thisFile ||
              ExplorerSource.myGames => const SizedBox.shrink(),
            },
          ),
        const SizedBox(height: Space.xs),
      ],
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

/// The way to every game that reached the position, not the few listed.
class _SearchButton extends StatelessWidget {
  const _SearchButton({required this.explorer, required this.onSearch});

  final Explorer explorer;
  final ValueChanged<GameFilter> onSearch;

  @override
  Widget build(BuildContext context) {
    final rules = explorer.everyGame;
    return Tooltip(
      message: 'Every game that reached this position',
      child: TextButton.icon(
        onPressed: rules == null ? null : () => onSearch(rules),
        icon: const Icon(AppIcons.search, size: IconSize.action),
        label: const Text('Search in Databases'),
      ),
    );
  }
}

/// The databases side by side, the chosen one pressed.
class _Sources extends StatelessWidget {
  const _Sources({required this.explorer});

  final Explorer explorer;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final sources = explorer.sources;
      if (_widthOf(context, sources) <= room.maxWidth) return _buttons();
      final choice = explorer.choice;
      return Container(
        width: explorerSourceFieldWidth,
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
    },
  );

  /// The width the databases need side by side: each title, its padding
  /// and the borders between them.
  static double _widthOf(BuildContext context, List<ExplorerSource> sources) {
    final style = Theme.of(context).textTheme.labelLarge;
    final scale = MediaQuery.textScalerOf(context);
    var width = 0.0;
    for (final source in sources) {
      final painter = TextPainter(
        text: TextSpan(text: source.title, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scale,
        maxLines: 1,
      )..layout();
      width += painter.width + 2 * Space.s + _segmentSlack;
      painter.dispose();
    }
    return width;
  }

  /// The border and rounding each segment adds to its words and padding.
  static const _segmentSlack = 4.0;

  Widget _buttons() {
    final choice = explorer.choice;
    return Segments<ExplorerSource>(
      segments: [
        for (final source in explorer.sources)
          ButtonSegment(value: source, label: Text(source.title)),
      ],
      selected: choice.source,
      onChanged: (picked) => explorer.choose(choice.copyWith(source: picked)),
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
