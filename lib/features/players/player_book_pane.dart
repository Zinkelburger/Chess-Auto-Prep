import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/pgn/move_label.dart' show sansFrom;
import '../../ui/app_icons.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/longest_fit.dart';
import '../../ui/move_notation.dart';
import '../../ui/pane_header.dart';
import '../../ui/row_actions.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../../workspace/board/line_preview.dart';
import '../../workspace/board/move_hover.dart';
import '../../workspace/board/preview_target.dart';
import '../../workspace/document/document_session.dart';
import 'likely_lines.dart';
import 'player_analysis.dart';
import 'player_book.dart';

String _colour(Side side) => side == Side.white ? 'White' : 'Black';

/// The My book tab: the lines of the user's own book this person is likely
/// to go into, for the colour looked at — how likely, how those games went
/// for them, and how far the book goes or that it stops — with
/// the one button that trains them.
///
/// It follows the person, the colour and the filters by itself: stepping
/// through a tournament's players is all there is to do. A row puts the
/// position on the board in one of their games; its gap opens the book there.
class PlayerBookPane extends StatefulWidget {
  const PlayerBookPane({
    super.key,
    required this.book,
    required this.session,
    required this.bookChip,
    required this.onOpen,
    required this.onBook,
    required this.onAddLine,
    required this.onTrain,
    required this.onBooks,
    required this.onGames,
  });

  final PlayerBook book;
  final DocumentSession session;

  /// Which book is in use, and the way to another.
  final Widget bookChip;

  /// Shows the line in one of their games.
  final ValueChanged<LikelyLine> onOpen;

  /// Opens the book at a place in it.
  final ValueChanged<BookSpot> onBook;

  /// Puts the line in the prep study.
  final ValueChanged<LikelyLine> onAddLine;
  final ValueChanged<LinePick> onTrain;
  final VoidCallback onBooks;

  /// Gets more of their games.
  final ({String label, VoidCallback run})? Function(BuildContext context)
  onGames;

  @override
  State<PlayerBookPane> createState() => _PlayerBookPaneState();
}

class _PlayerBookPaneState extends State<PlayerBookPane> {
  late final _hover = MoveHover(
    pointed: () => widget.session.cursor.pointed,
    board: () => widget.session.cursor.boardFen,
  );

  PlayerBook get book => widget.book;
  PlayerAnalysis get analysis => book.analysis;

  @override
  void initState() {
    super.initState();
    book.watch();
  }

  @override
  void didUpdateWidget(PlayerBookPane old) {
    super.didUpdateWidget(old);
    if (old.book == book) return;
    old.book.unwatch();
    book.watch();
  }

  @override
  void dispose() {
    book.unwatch();
    _hover.dispose();
    super.dispose();
  }

  void _open(LikelyLine line) {
    _hover.leave();
    widget.onOpen(line);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([book, widget.session.anyChange]),
    builder: (context, _) {
      final pick = book.reading ? null : book.pick;
      return LinePreviewOverlay(
        preview: _hover.preview,
        orientation: widget.session.orientation,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.m,
                Space.s,
                Space.s,
                Space.xs,
              ),
              child: Row(
                children: [
                  FilledButton(
                    onPressed: pick == null ? null : () => widget.onTrain(pick),
                    child: const Text('Train these lines'),
                  ),
                  const SizedBox(width: Space.s),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: widget.bookChip,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: _body(context)),
          ],
        ),
      );
    },
  );

  Widget _body(BuildContext context) {
    final corpus = analysis.corpus;
    if (corpus == null) {
      return analysis.busy
          ? const ListMessage.loading('Reading games…', inset: Space.m)
          : const ListMessage('No games read yet.', inset: Space.m);
    }
    final theirs = analysis.side;
    final ours = theirs.opposite;
    if (corpus.games.isEmpty) {
      // The ways to get some are in the column beside this.
      return const ListMessage('This player has no games yet.', inset: Space.m);
    }
    if (!corpus.games.any((game) => game.side == theirs)) {
      final others = corpus.games.length;
      return _say(
        'No games as ${_colour(theirs)}, $others as '
        '${_colour(ours)}.',
        (label: 'Show ${_colour(ours)}', run: () => analysis.setSide(ours)),
      );
    }
    if (book.problem case final problem?) {
      return _say(problem, (label: 'Try again', run: book.retry));
    }
    if (book.reading) {
      return const ListMessage.loading('Reading your book…', inset: Space.m);
    }
    if (!book.has(ours)) {
      return _say('Your book has no ${_colour(ours)} repertoire.', (
        label: 'Choose book',
        run: widget.onBooks,
      ));
    }
    final found = book.as(theirs);
    if (found.games == 0) {
      return const ListMessage(
        'No games match. Loosen the filters.',
        inset: Space.m,
      );
    }
    return LayoutBuilder(
      builder: (context, box) => _lines(
        context,
        found,
        counted: box.maxWidth >= likelyCountBreak * textScaleOf(context),
      ),
    );
  }

  /// The table, with a column for how many games each line is from where
  /// [counted] says there is room.
  Widget _lines(
    BuildContext context,
    LikelyLines found, {
    required bool counted,
  }) {
    final ours = analysis.side.opposite;
    final cursor = widget.session.cursor.fen;
    final words = _count(found);
    return ListView(
      children: [
        if (words.isNotEmpty) CountLine(words, action: _more(context, found)),
        if (found.lines.isEmpty)
          ListMessage(
            'None of them go into your ${_colour(ours)} book.',
            inset: Space.m,
          )
        else
          _Header(counted: counted),
        for (final line in found.lines) ...[
          const Divider(height: 1),
          _LineRow(
            line: line,
            counted: counted,
            chapter: switch (line.place?.chapter) {
              final ref? => book.nameOf(ref, ours),
              null => null,
            },
            selected: cursor.isAt(line.fen.position),
            hover: _hover,
            onOpen: () => _open(line),
            onBook: widget.onBook,
            onAddLine: () => widget.onAddLine(line),
          ),
        ],
        if (found.lines.isNotEmpty) const Divider(height: 1),
        ?_otherColour(ours),
      ],
    );
  }

  /// What the table does not say by itself: that it is from few games, and
  /// how many replies the book has no answer to.
  static String _count(LikelyLines found) => [
    if (found.games < scarceGames)
      found.games == 1 ? '1 game' : '${found.games} games',
    if (found.gaps > 0) found.gaps == 1 ? '1 gap' : '${found.gaps} gaps',
  ].join(' · ');

  /// With only a handful of games, the way to more of them.
  Widget? _more(BuildContext context, LikelyLines found) {
    if (found.games >= scarceGames) return null;
    final games = widget.onGames(context);
    return games == null
        ? null
        : TextButton(onPressed: games.run, child: Text(games.label));
  }

  /// The same for the other colour, which may be the one they get: what it
  /// comes to, and the way there.
  Widget? _otherColour(Side side) {
    if (!analysis.corpus!.games.any((game) => game.side == side)) {
      return Padding(
        padding: const EdgeInsets.all(Space.m),
        child: Text(
          'No games as ${_colour(side)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }
    final other = book.as(side);
    if (other.games == 0) return null;
    final lines = other.lines.length;
    final said = !book.has(side.opposite)
        ? 'your book has no ${_colour(side.opposite)} repertoire'
        : [
            switch (lines) {
              0 => 'no lines',
              1 => '1 line',
              _ => '$lines lines',
            },
            if (other.gaps > 0)
              other.gaps == 1 ? '1 gap' : '${other.gaps} gaps',
          ].join(', ');
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s),
        child: TextButton(
          onPressed: () => analysis.setSide(side),
          child: Text('${_colour(side)}: $said'),
        ),
      ),
    );
  }

  Widget _say(String words, ({String label, VoidCallback run})? help) =>
      ListMessage(
        words,
        inset: Space.m,
        action: help == null
            ? null
            : OutlinedButton(onPressed: help.run, child: Text(help.label)),
      );
}

/// The names over the rows' columns.
class _Header extends StatelessWidget {
  const _Header({required this.counted});

  final bool counted;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    final scale = textScaleOf(context);
    Widget column(double width, String name, String tip) => SizedBox(
      width: width,
      child: Tooltip(
        message: tip,
        child: Text(name, style: style, textAlign: TextAlign.end),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(left: Space.m, right: Space.xs),
      child: SizedBox(
        height: searchHeaderHeight,
        child: Row(
          children: [
            Expanded(child: Text('Line', style: style)),
            if (counted)
              column(
                positionGamesWidth * scale,
                'Games',
                'How many of their games went here',
              ),
            column(
              likelyChanceWidth * scale,
              'Likely',
              'How often they go here when you play these moves',
            ),
            column(
              likelyBookWidth * scale,
              'Book to',
              'The move your longest line here goes to, or that it has no '
                  'answer',
            ),
            const SizedBox(width: likelyMenuWidth),
          ],
        ),
      ),
    );
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow({
    required this.line,
    required this.counted,
    required this.chapter,
    required this.selected,
    required this.hover,
    required this.onOpen,
    required this.onBook,
    required this.onAddLine,
  });

  final LikelyLine line;
  final bool counted;

  /// The chapter of the book it is in, and whose where every repertoire of
  /// the book may have one of that name.
  final String? chapter;
  final bool selected;
  final MoveHover hover;
  final VoidCallback onOpen;
  final ValueChanged<BookSpot> onBook;
  final VoidCallback onAddLine;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final LikelyLine(:record, :place) = line;
    final scale = textScaleOf(context);
    return PreviewRegion(
      moved: true,
      onHover: (anchor) {
        hover.rest(
          anchor,
          from: line.last.from,
          line: [(uci: line.last.uci, after: line.fen)],
        );
      },
      onLeave: hover.leave,
      child: ListRow(
        height: twoLineRowHeight,
        selected: selected,
        onTap: onOpen,
        menuTooltip: 'Line actions',
        menu: [
          rowAction(
            'Open in Repertoires',
            place == null ? null : () => onBook(place),
            icon: AppIcons.openElsewhere,
          ),
          rowAction('Add to prep study', onAddLine, icon: AppIcons.add),
        ],
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LongestFit(
                    choices: _moves(context),
                    style: monoText.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  if (chapter case final chapter?)
                    Text(
                      chapter,
                      style: theme.textTheme.labelSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            if (counted)
              SizedBox(
                width: positionGamesWidth * scale,
                child: Tooltip(
                  message: '+${record.wins} =${record.draws} −${record.losses}',
                  child: Text(
                    '${record.games}',
                    style: monoText.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.end,
                  ),
                ),
              ),
            SizedBox(
              width: likelyChanceWidth * scale,
              child: Text(
                '${(line.chance * 100).round()}%',
                style: monoText.copyWith(color: theme.colorScheme.onSurface),
                textAlign: TextAlign.end,
              ),
            ),
            SizedBox(width: likelyBookWidth * scale, child: _book(context)),
          ],
        ),
      ),
    );
  }

  /// All the moves, or as many of the last ones as there is room for.
  List<String> _moves(BuildContext context) => [
    for (var from = 0; from == 0 || from < line.sans.length; from++)
      displaySan(
        context,
        '${from == 0 ? '' : '… '}'
        '${sansFrom(line.sans, from, plies: line.sans.length)}',
      ),
  ];

  Widget _book(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    final gap = line.gaps.firstOrNull;
    if (gap == null) {
      return Text(
        'move ${(line.bookPly + 1) ~/ 2}',
        style: style,
        textAlign: TextAlign.end,
      );
    }
    final place = gap.place;
    final missing = displaySan(
      context,
      [
        for (final gap in line.gaps.take(3))
          '${gap.before.fullMove}.${gap.before.whiteToMove ? '' : '..'}'
              '${gap.san} '
              '(${gap.games == 1 ? '1 game' : '${gap.games} games'})',
        if (line.gaps.length > 3) '${line.gaps.length - 3} more',
      ].join(', '),
    );
    return Align(
      alignment: Alignment.centerRight,
      child: Tooltip(
        message: place == null
            ? 'Your book has nothing on $missing'
            : 'Your book has no answer to $missing. Click to open it there.',
        child: place == null
            ? Text('gap', style: bodySmallInk(Theme.of(context)))
            : InkWell(
                onTap: () => onBook(place),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Space.s),
                  child: Text(
                    'gap',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
