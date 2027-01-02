import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/training/line_order.dart';
import '../../chess/training/records.dart';
import '../../chess/training/schedule.dart';
import '../../chess/training/training_line.dart';
import '../../storage/chapter_files.dart';
import '../../storage/training_progress.dart';
import '../../ui/app_icons.dart';
import '../../ui/problem_line.dart';
import '../../ui/search_field.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'progress.dart';
import 'trainer.dart';
import 'trainer_state.dart';
import 'trainer_words.dart';
import 'training_choices.dart';
import 'training_head.dart';
import 'training_rows.dart';
import 'training_selection.dart';

/// Training between sittings: what is trained and where it stands, Review and
/// Learn, and its chapters or lines. The list's own controls come with a list
/// they are for: a switch where there is more than one, a search over a long
/// one. The same in Repertoires and in Study, whose scope is its own.
class TrainingHome extends StatefulWidget {
  const TrainingHome({
    super.key,
    required this.trainer,
    required this.ready,
    required this.onRead,
    required this.onChapter,
    this.bookChip,
    this.onSettings,
  });

  final Trainer trainer;
  final TrainerReady ready;

  /// Sends a line to be read, or the board to the place of a mistake.
  final ValueChanged<LineToRead> onRead;

  /// Trains one chapter of the scope alone.
  final ValueChanged<ChapterRef> onChapter;

  /// Which opening book is trained, shown while the scope is the book.
  final Widget? bookChip;
  final VoidCallback? onSettings;

  @override
  State<TrainingHome> createState() => _TrainingHomeState();
}

enum _Showing { chapters, lines, mistakes }

class _TrainingHomeState extends State<TrainingHome> {
  final _search = TextEditingController();
  var _query = '';
  var _picked = _Showing.chapters;

  /// Whether the gear has its options up in place of the list.
  var _optionsUp = false;

  void _showOptions(bool on) {
    if (!mounted) return;
    setState(() => _optionsUp = on);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Trainer get _trainer => widget.trainer;
  TrainerReady get _ready => widget.ready;

  /// A repertoire or a book is chapters first; a chapter is lines.
  bool get _hasChapters =>
      _trainer.selection.active &&
      _trainer.selection.scope != TrainScope.chapter;

  /// The lists there are: lines alone while some are being chosen, and the
  /// mistakes once one was made.
  List<_Showing> get _lists => _trainer.selection.choosing
      ? const [_Showing.lines]
      : [
          if (_hasChapters) _Showing.chapters,
          _Showing.lines,
          if (_ready.progress.mistakes.isNotEmpty) _Showing.mistakes,
        ];
  _Showing get _showing => _lists.contains(_picked) ? _picked : _lists.first;

  /// Whether the list on screen is long enough to be searched. A short one is
  /// shown whole, whatever was looked for in another.
  bool get _searchable =>
      switch (_showing) {
        _Showing.chapters => _ready.chapters.length,
        _Showing.lines => _ready.lines.length,
        _Showing.mistakes => _ready.progress.mistakes.length,
      } >
      _seenWhole;

  /// How many rows are taken in without a search.
  static const _seenWhole = 12;
  String get _wanted => _searchable ? _query : '';

  @override
  Widget build(BuildContext context) {
    final progress = _ready.progress;
    return ListenableBuilder(
      listenable: progress,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(
          readingCardInset,
          Space.s,
          readingCardInset,
          0,
        ),
        // A short card scrolls rather than squeezing the list to nothing.
        child: _AtLeast(
          height: MediaQuery.textScalerOf(context).scale(_shortest),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TrainingHead(
                trainer: _trainer,
                bookChip: widget.bookChip,
                gear: ToolButton(
                  icon: AppIcons.settings,
                  tooltip: _optionsUp ? 'Show the lines' : 'Training options',
                  selected: _optionsUp,
                  onPressed: () => _showOptions(!_optionsUp),
                ),
              ),
              TrainingStart(
                trainer: _trainer,
                ready: _ready,
                listsLines: _showing == _Showing.lines,
              ),
              ..._problems(progress),
              const SizedBox(height: Space.m),
              if (_optionsUp)
                Expanded(
                  child: TrainingChoices(
                    trainer: _trainer,
                    ready: _ready,
                    onDone: () => _showOptions(false),
                    onSettings: widget.onSettings,
                  ),
                )
              else ...[
                if (_lists.length > 1 || _searchable) ...[
                  _toolbar(progress),
                  const SizedBox(height: Space.s),
                ],
                Expanded(
                  child: switch (_showing) {
                    _Showing.chapters => _chapters(),
                    _Showing.lines => _lines(progress),
                    _Showing.mistakes => _mistakes(progress),
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// The height the head, the toolbar and a few rows need.
  static const _shortest = 380.0;

  List<Widget> _problems(TrainingProgress progress) => [
    if (progress.stale)
      ProblemLine(
        progressProblem(
          const ProgressConflict(),
          doing: 'save training progress',
        ),
        action: TextButton(
          onPressed: () => unawaited(_trainer.reload()),
          child: const Text('Reload'),
        ),
      )
    else if (_trainer.progressProblem case final problem?)
      ProblemLine(problem),
    if (_trainer.settings?.problem case final problem?) ProblemLine(problem),
    if (_trainer.unsaved case final name?)
      Padding(
        padding: const EdgeInsets.only(top: Space.s),
        child: Text(
          'Unsaved changes in “$name” are not in the training until you save '
          'them.',
        ),
      ),
  ];

  /// The switch between the lists and the search, each where it applies. The
  /// search goes under the switch when the card is too narrow for both.
  Widget _toolbar(TrainingProgress progress) => LayoutBuilder(
    builder: (context, constraints) {
      if (!_searchable) {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: _switch(progress),
        );
      }
      final narrow =
          constraints.maxWidth <
          MediaQuery.textScalerOf(context).scale(_toolbarRowWidth);
      final search = SearchField(
        controller: _search,
        hint: switch (_showing) {
          _Showing.chapters => 'Search chapters',
          _Showing.lines => 'Search lines',
          _Showing.mistakes => 'Search mistakes',
        },
        onChanged: (text) {
          if (!mounted) return;
          setState(() => _query = text.trim().toLowerCase());
        },
      );
      if (_lists.length == 1) return search;
      return Flex(
        direction: narrow ? Axis.vertical : Axis.horizontal,
        crossAxisAlignment: narrow
            ? CrossAxisAlignment.stretch
            : CrossAxisAlignment.center,
        children: [
          // The search keeps its room; a switch too wide beside it scrolls.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: narrow
                  ? constraints.maxWidth
                  : constraints.maxWidth - Space.m - _searchLeast,
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _switch(progress),
            ),
          ),
          narrow
              ? const SizedBox(height: Space.s)
              : const SizedBox(width: Space.m),
          narrow ? search : Expanded(child: search),
        ],
      );
    },
  );

  static const _toolbarRowWidth = 460.0;
  static const _searchLeast = 140.0;

  Widget _switch(TrainingProgress progress) => Segments<_Showing>(
    segments: [
      for (final list in _lists)
        ButtonSegment(
          value: list,
          label: Text(switch (list) {
            _Showing.chapters => 'Chapters',
            _Showing.lines => 'Lines',
            _Showing.mistakes => 'Mistakes · ${progress.mistakes.length}',
          }),
        ),
    ],
    selected: _showing,
    onChanged: (showing) {
      if (!mounted) return;
      setState(() => _picked = showing);
    },
  );

  Widget _nothing(String empty) => _Muted(
    _wanted.isEmpty ? empty : 'Nothing matches "${_search.text.trim()}".',
  );

  Widget _chapters() {
    final chapters = [
      for (final chapter in _ready.chapters)
        if (chapter.ref.fullName.toLowerCase().contains(_wanted)) chapter,
    ];
    if (chapters.isEmpty) return _nothing('No chapters here yet.');
    return ListView.builder(
      itemCount: chapters.length,
      itemBuilder: (context, index) => ChapterStandingRow(
        trainer: _trainer,
        chapter: chapters[index],
        onOpen: widget.onChapter,
        busy: _ready.progress.stale,
      ),
    );
  }

  List<TrainingLine> _visibleLines(TrainingProgress progress) {
    final order = canOrder(_ready.lines, _trainer.order)
        ? _trainer.order
        : LineOrder.training;
    final all = ordered(
      _ready.lines,
      order,
      reviews: progress.reviews,
      now: progress.now,
    );
    return [
      for (final line in all)
        if (_wanted.isEmpty || _searchText(line).contains(_wanted)) line,
    ];
  }

  Widget _lines(TrainingProgress progress) {
    final lines = _visibleLines(progress);
    if (lines.isEmpty) return _nothing('No lines here yet.');
    // Worked out over the rows shown, so a search never trims a row
    // against a line it hides.
    final departs = _departures(lines);
    final paused = {
      if (_trainer.selection.active)
        for (final chapter in _ready.chapters)
          if (_trainer.selection.chapterPaused(chapter.ref))
            for (final line in chapter.lines) line.key,
    };
    return ListView.builder(
      itemCount: lines.length,
      itemBuilder: (context, index) => TrainingLineRow(
        line: lines[index],
        departs: departs[lines[index].key] ?? 0,
        trainer: _trainer,
        ready: _ready,
        paused: paused.contains(lines[index].key),
        onRead: widget.onRead,
      ),
    );
  }

  Widget _mistakes(TrainingProgress progress) {
    final rows = [
      for (final m in progress.mistakes)
        if (_wanted.isEmpty ||
            '${_ready.lineOf(m.key)?.name ?? ''} ${m.played} ${m.expected}'
                .toLowerCase()
                .contains(_wanted))
          m,
    ];
    if (rows.isEmpty) return _nothing('No recorded mistakes.');
    return ListView.builder(
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final mistake = rows[index];
        final line = _ready.lineOf(mistake.key);
        return MistakeRow(
          mistake: mistake,
          line: line?.name,
          // The position the move was asked in, on the board; the list
          // stays, so the next mistake is one click away.
          onShow: line == null || !_stillAsks(line, mistake)
              ? null
              : () => widget.onRead(
                  _ready.toRead(line, ReadIn.board, ply: mistake.ply),
                ),
        );
      },
    );
  }

  /// Whether [line] still comes to the position [mistake] was made in, where
  /// it was made: its moves may have been changed since.
  static bool _stillAsks(TrainingLine line, Attempt mistake) =>
      mistake.ply >= 0 &&
      mistake.ply <= line.moves.length &&
      line.fenBefore(mistake.ply).isAt(mistake.fen.position);

  /// For each line, how many of its first moves the line above it in its
  /// chapter plays too: a row shows its line from where it leaves, since
  /// lines of one chapter mostly share their opening. [lines] is the list
  /// as it is shown, search and all.
  static Map<LineKey, int> _departures(List<TrainingLine> lines) {
    final shared = <LineKey, int>{};
    for (var i = 1; i < lines.length; i++) {
      final (above, line) = (lines[i - 1], lines[i]);
      if (above.key.source != line.key.source) continue;
      final n = line.sharedWith(above);
      shared[line.key] = n == line.moves.length ? 0 : n;
    }
    return shared;
  }

  static String _searchText(TrainingLine line) =>
      '${line.name} ${line.chapter} '
              '${[for (final m in line.moves) m.san].join(' ')}'
          .toLowerCase();
}

class _Muted extends StatelessWidget {
  const _Muted(this.words);

  final String words;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: Space.m),
    child: Text(words, style: Theme.of(context).textTheme.bodySmall),
  );
}

/// [child] at the height it is given, or at [height] in a scroll view when
/// it is given less.
class _AtLeast extends StatelessWidget {
  const _AtLeast({required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => constraints.maxHeight >= height
        ? child
        : SingleChildScrollView(
            child: SizedBox(height: height, child: child),
          ),
  );
}
