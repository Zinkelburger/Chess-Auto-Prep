import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/training/line_order.dart';
import '../../chess/training/schedule.dart';
import '../../chess/training/sitting.dart';
import '../../chess/training/training_line.dart';
import '../../storage/chapter_files.dart';
import '../../storage/training_progress.dart';
import '../../ui/app_icons.dart';
import '../../ui/problem_line.dart';
import '../../ui/row_actions.dart';
import '../../ui/search_field.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import 'progress.dart';
import 'study_training_controls.dart';
import 'trainer.dart';
import 'trainer_state.dart';
import 'trainer_words.dart';
import 'training_marks.dart';
import 'training_queues.dart';
import 'training_rows.dart';
import 'training_selection.dart';

/// Training between sittings: the scope, where its lines stand, Review and
/// Learn, and what the scope holds — its chapters, its lines, the wrong
/// answers given in them — searchable. The same in Repertoires and in
/// Study, whose scope is its own.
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

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Trainer get _trainer => widget.trainer;
  TrainerReady get _ready => widget.ready;

  /// A repertoire or a book is chapters first; a chapter is lines, and so is
  /// a scope whose lines are being chosen.
  bool get _hasChapters =>
      _trainer.selection.active &&
      _trainer.selection.scope != TrainScope.chapter;
  _Showing get _showing =>
      _picked == _Showing.chapters &&
          (!_hasChapters || _trainer.selection.choosing)
      ? _Showing.lines
      : _picked;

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
              _Header(
                trainer: _trainer,
                ready: _ready,
                bookChip: widget.bookChip,
                onSettings: widget.onSettings,
              ),
              ..._problems(progress),
              const SizedBox(height: Space.m),
              _toolbar(progress),
              if (_showing == _Showing.lines && _orders.length > 1) ...[
                const SizedBox(height: Space.s),
                _orderPicker(),
              ],
              const SizedBox(height: Space.s),
              Expanded(
                child: switch (_showing) {
                  _Showing.chapters => _chapters(),
                  _Showing.lines => _lines(progress),
                  _Showing.mistakes => _mistakes(progress),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The height the header, the toolbar and a few rows need.
  static const _shortest = 440.0;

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

  /// The search goes under the switch when the card is too narrow for both.
  Widget _toolbar(TrainingProgress progress) => LayoutBuilder(
    builder: (context, constraints) {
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
      if (_hasChapters)
        const ButtonSegment(value: _Showing.chapters, label: Text('Chapters')),
      const ButtonSegment(value: _Showing.lines, label: Text('Lines')),
      ButtonSegment(
        value: _Showing.mistakes,
        label: Text('Mistakes · ${progress.mistakes.length}'),
      ),
    ],
    selected: _showing,
    onChanged: (showing) {
      if (!mounted) return;
      if (showing != _Showing.lines && _trainer.selection.choosing) {
        _trainer.selection.chooseLines(false);
      }
      setState(() => _picked = showing);
    },
  );

  /// The orders the lines can be put in: the likeliest first only when the
  /// file says how likely they are.
  List<LineOrder> get _orders => [
    for (final order in LineOrder.values)
      if (canOrder(_ready.lines, order)) order,
  ];

  Widget _orderPicker() => Align(
    alignment: Alignment.centerLeft,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Segments<LineOrder>(
        segments: [
          for (final order in _orders)
            ButtonSegment(value: order, label: Text(orderName(order))),
        ],
        selected: _orders.contains(_trainer.order)
            ? _trainer.order
            : LineOrder.training,
        onChanged: (order) => _trainer.order = order,
      ),
    ),
  );

  Widget _nothing(String empty) => _Muted(
    _query.isEmpty ? empty : 'Nothing matches "${_search.text.trim()}".',
  );

  Widget _chapters() {
    final chapters = [
      for (final chapter in _ready.chapters)
        if (chapter.ref.name.toLowerCase().contains(_query)) chapter,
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
        if (_query.isEmpty || _searchText(line).contains(_query)) line,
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
        if (_query.isEmpty ||
            '${_ready.lineOf(m.key)?.name ?? ''} ${m.played} ${m.expected}'
                .toLowerCase()
                .contains(_query))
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
          onShow: line == null || mistake.ply > line.moves.length
              ? null
              : () => widget.onRead(
                  _ready.toRead(line, ReadIn.board, ply: mistake.ply),
                ),
        );
      },
    );
  }

  /// For each line, how many of its first moves the line above it in its
  /// chapter plays too: a row shows its line from where it leaves, since
  /// lines of one chapter mostly share their opening. [lines] is the list
  /// as it is shown, search and all.
  static Map<LineKey, int> _departures(List<TrainingLine> lines) {
    final shared = <LineKey, int>{};
    for (var i = 1; i < lines.length; i++) {
      final (above, line) = (lines[i - 1], lines[i]);
      if (above.key.source != line.key.source) continue;
      var n = 0;
      while (n < above.moves.length &&
          n < line.moves.length &&
          above.moves[n].san == line.moves[n].san) {
        n++;
      }
      shared[line.key] = n == line.moves.length ? 0 : n;
    }
    return shared;
  }

  static String _searchText(TrainingLine line) =>
      '${line.name} ${line.chapter} '
              '${[for (final m in line.moves) m.san].join(' ')}'
          .toLowerCase();
}

/// The scope, the counts, and the ways into a sitting.
class _Header extends StatelessWidget {
  const _Header({
    required this.trainer,
    required this.ready,
    required this.bookChip,
    this.onSettings,
  });

  final Trainer trainer;
  final VoidCallback? onSettings;
  final Widget? bookChip;
  final TrainerReady ready;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final selection = trainer.selection;
    final progress = ready.progress;
    final (:counts, :paused) = trainer.queues.standings;
    final excluded = counts[LineStatus.excluded]!;
    // A line due is one learned before.
    final learned = counts[LineStatus.learned]! + counts[LineStatus.due]!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            // A narrow card scrolls the scope rather than cut it off.
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: TrainScopeButtons(trainer: trainer),
              ),
            ),
            _actions(context, progress),
          ],
        ),
        if (selection.active)
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(listRowHeight),
            child: Align(
              alignment: Alignment.centerLeft,
              child: selection.scope == TrainScope.book
                  ? bookChip
                  : Text(
                      _name(selection),
                      style: text.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
            ),
          )
        else
          const SizedBox(height: Space.s),
        Text(
          [
            '$learned learned',
            ?_due(trainer.queues),
            '${counts[LineStatus.untrained]} untrained',
            if (excluded > 0) '$excluded excluded',
            if (paused > 0) '$paused paused',
          ].join(' · '),
          style: text.bodySmall,
        ),
        const SizedBox(height: Space.s),
        if (selection.active && selection.scopePaused)
          _paused(selection, busy: progress.stale)
        else
          _starts(busy: progress.stale),
        if (selection.active) ...[
          const SizedBox(height: Space.s),
          _reviewChoices(),
        ],
      ],
    );
  }

  /// The lines due, or on a day without any, when the next ones are.
  static String? _due(TrainingQueues queues) => switch (queues) {
    TrainingQueues(scopeDue: 0, next: null) => null,
    TrainingQueues(scopeDue: 0, :final next?) => dueLater(next),
    _ => '${queues.scopeDue} due',
  };

  static String _name(TrainingSelection selection) =>
      (selection.scope == TrainScope.chapter
          ? selection.chapter?.name
          : selection.repertoire?.name) ??
      'Repertoire';

  Widget _paused(TrainingSelection selection, {required bool busy}) => Wrap(
    spacing: Space.m,
    runSpacing: Space.s,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      FilledButton(
        onPressed: busy ? null : () => selection.pause(false),
        child: const Text('Resume'),
      ),
      const Text('Training is paused here. Your progress is kept.'),
    ],
  );

  /// Review first while lines are due, else Learn: the filled one is what
  /// there is to do.
  Widget _starts({required bool busy}) {
    final review = trainer.queues.reviewCount;
    final learn = trainer.queues.learnCount;
    final first = trainer.queues.scopeDue > 0 || learn == 0;
    Widget button(String label, VoidCallback start, {required bool filled}) {
      final run = busy ? null : start;
      return filled
          ? FilledButton(onPressed: run, child: Text(label))
          : OutlinedButton(onPressed: run, child: Text(label));
    }

    return Wrap(
      spacing: Space.s,
      runSpacing: Space.s,
      children: [
        if (review > 0) button('Review $review', trainer.review, filled: first),
        if (learn > 0)
          button('Learn $learn', trainer.learn, filled: !first || review == 0),
        if (review == 0 && learn == 0)
          Text(
            trainer.selection.choosing
                ? 'Tick the lines to train.'
                : 'Choose a line below to practice.',
          ),
      ],
    );
  }

  /// Which lines a review takes: those due, every learned one, or lines
  /// ticked for this sitting.
  Widget _reviewChoices() {
    final selection = trainer.selection;
    void take({required bool all}) {
      selection.chooseLines(false);
      selection.update(trainer.options.copyWith(reviewAll: all));
    }

    return Wrap(
      spacing: Space.s,
      runSpacing: Space.s,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text('Review'),
        ToggleChip(
          label: 'Due',
          selected: !trainer.options.reviewAll && !selection.choosing,
          onSelected: (_) => take(all: false),
        ),
        ToggleChip(
          label: 'All learned',
          selected: trainer.options.reviewAll && !selection.choosing,
          onSelected: (_) => take(all: true),
        ),
        ToggleChip(
          label: selection.choosing
              ? '${selection.picked.length} chosen'
              : 'Choose lines',
          selected: selection.choosing,
          onSelected: selection.chooseLines,
        ),
      ],
    );
  }

  Widget _actions(BuildContext context, TrainingProgress progress) {
    final selection = trainer.selection;
    VoidCallback? mark({required bool known}) {
      final lines = progress.markable(ready.lines, known: known);
      return lines.isEmpty
          ? null
          : () => unawaited(markLines(context, trainer, known: known));
    }

    return RowActions(
      tooltip: 'Training actions',
      children: [
        if (onSettings != null)
          rowAction('Training settings…', onSettings!, icon: AppIcons.settings),
        rowAction(
          'Mark every line learned…',
          mark(known: true),
          busy: progress.stale,
        ),
        rowAction(
          'Mark every line untrained…',
          mark(known: false),
          busy: progress.stale,
        ),
        if (selection.active &&
            selection.scope != TrainScope.book &&
            !selection.scopePaused)
          rowAction(
            selection.scope == TrainScope.chapter
                ? 'Pause chapter training'
                : 'Pause repertoire training',
            () => selection.pause(true),
          ),
        rowAction('Reload progress', () => unawaited(trainer.reload())),
      ],
    );
  }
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

/// What the trainer takes in: the chapter, its repertoire or the book; in
/// Study the chapter or the whole study.
class TrainScopeButtons extends StatelessWidget {
  const TrainScopeButtons({super.key, required this.trainer});

  final Trainer trainer;

  @override
  Widget build(BuildContext context) {
    final selection = trainer.selection;
    if (selection.active) {
      return Segments<TrainScope>(
        segments: const [
          ButtonSegment(value: TrainScope.chapter, label: Text('Chapter')),
          ButtonSegment(
            value: TrainScope.repertoire,
            label: Text('Repertoire'),
          ),
          ButtonSegment(value: TrainScope.book, label: Text('Book')),
        ],
        selected: selection.scope,
        onChanged: selection.choose,
      );
    }
    return trainer.studyDocument == null
        ? const SizedBox.shrink()
        : StudyTrainingControls(trainer: trainer);
  }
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
