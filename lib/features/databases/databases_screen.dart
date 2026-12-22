import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../chess/game_filter.dart';
import '../../storage/disk_usage.dart';
import '../../storage/master_corpus.dart';
import '../../ui/app_icons.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/list_message.dart';
import '../../ui/problem_line.dart';
import '../../ui/progress_line.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import '../../ui/tool_button.dart';
import '../../workspace/explorer/filter_rules.dart';
import 'database_library.dart';
import 'twic_download_dialog.dart';

class DatabasesScreen extends StatelessWidget {
  const DatabasesScreen({
    super.key,
    required this.library,
    required this.onOpen,
  });
  final DatabaseLibrary library;
  final ValueChanged<CorpusGame> onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) => Padding(
      padding: const EdgeInsets.all(Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heading(context),
          const SizedBox(height: Space.m),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_summary(library.size)),
                const SizedBox(height: Space.xs),
                Text(
                  databaseAbout,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.m),
          ProgressLine(
            active:
                library.activity != DatabaseActivity.idle || library.indexing,
          ),
          _status(context),
          const Divider(),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final filters = _CorpusFilters(library: library);
                final games = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _games(context)),
                    _pages(),
                  ],
                );
                // Rules beside the games they narrow, so adding a rule
                // never moves the list; a narrow window stacks them.
                if (constraints.maxWidth < databaseColumnsWidth) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: constraints.maxHeight / 2,
                        ),
                        child: filters,
                      ),
                      const Divider(),
                      Expanded(child: games),
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: databaseFiltersWidth, child: filters),
                    const VerticalDivider(width: Space.xl),
                    Expanded(child: games),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );

  /// The page's actions. The top bar already names the mode, so the page
  /// carries no title of its own.
  Widget _heading(BuildContext context) => Wrap(
    spacing: Space.s,
    runSpacing: Space.s,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      if (library.offersDownload)
        Tooltip(
          message:
              'Download weekly issues of The Week in Chess into the '
              'master games',
          child: FilledButton.icon(
            icon: const Icon(AppIcons.download, size: IconSize.action),
            onPressed: library.activity == DatabaseActivity.importing
                ? null
                : () => unawaited(showTwicDownload(context, library)),
            label: const Text('Download TWIC…'),
          ),
        ),
      Tooltip(
        message: 'Add a PGN file’s games to the master games',
        child: OutlinedButton.icon(
          icon: const Icon(AppIcons.open, size: IconSize.action),
          onPressed:
              library.activity == DatabaseActivity.idle &&
                  !library.busy &&
                  library.path != null
              ? () => unawaited(library.importFile())
              : null,
          label: const Text('Import PGN…'),
        ),
      ),
      if (library.places != null) _StorageButton(library: library),
      ToolButton(
        icon: AppIcons.refresh,
        tooltip: 'Refresh',
        onPressed: () {
          unawaited(library.refresh());
          unawaited(library.measure());
        },
      ),
    ],
  );

  Widget _status(BuildContext context) {
    final problem = library.problem;
    final message = switch (library.activity) {
      DatabaseActivity.importing => 'Importing games…',
      _ when library.indexing =>
        'Indexing games · ${_count(library.size.unindexed)} left',
      DatabaseActivity.reading => 'Reading games…',
      DatabaseActivity.idle => '',
    };
    final said =
        library.slow &&
            !library.indexing &&
            library.activity != DatabaseActivity.importing
        ? 'This search is taking long. Change or clear the rules to stop it.'
        : library.indexing
        ? message
        : library.message ?? message;
    if (problem != null) return ProblemLine(problem);
    return SizedBox(
      height: problemLineHeight,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(said, maxLines: 2, overflow: TextOverflow.ellipsis),
      ),
    );
  }

  Widget _games(BuildContext context) {
    final games = library.page.games;
    if (games.isEmpty) {
      return ListMessage(
        library.size.games == 0
            ? library.offersDownload
                  ? 'Download TWIC or import a PGN to browse games.'
                  : 'Import a PGN to add your own games here.'
            : 'No games match these filters.',
        inset: 0,
      );
    }
    return ListView.builder(
      itemCount: games.length,
      itemBuilder: (context, index) {
        final game = games[index];
        final ratings =
            '${game.whiteElo == 0 ? '—' : game.whiteElo} / '
            '${game.blackElo == 0 ? '—' : game.blackElo}';
        return ListTile(
          key: ValueKey('corpus-game-${game.id}'),
          title: Text(
            '${game.white} — ${game.black}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            [
              for (final fact in [game.date, game.event, game.eco])
                if (fact.isNotEmpty) fact,
              ratings,
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Text(library.opening == game.id ? 'Opening…' : game.result),
          onTap:
              library.opening != null ||
                  library.activity != DatabaseActivity.idle
              ? null
              : () => onOpen(game),
        );
      },
    );
  }

  Widget _pages() => Row(
    children: [
      Text(_page()),
      const Spacer(),
      TextButton(
        onPressed:
            library.filter.offset == 0 ||
                library.activity != DatabaseActivity.idle
            ? null
            : () => _turn(-corpusPageGames),
        child: const Text('Previous'),
      ),
      TextButton(
        onPressed:
            !library.page.more || library.activity != DatabaseActivity.idle
            ? null
            : () => _turn(corpusPageGames),
        child: const Text('Next'),
      ),
    ],
  );

  /// `Page 2 of 13` once the games are counted, `Page 2` until then.
  String _page() {
    final page = library.filter.offset ~/ corpusPageGames + 1;
    final total = library.total;
    if (total == null || total == 0) return 'Page $page';
    final pages = (total + corpusPageGames - 1) ~/ corpusPageGames;
    return 'Page $page of ${_count(pages)}';
  }

  void _turn(int by) => unawaited(
    library.search(library.filter.copyWith(offset: library.filter.offset + by)),
  );
}

/// Which games the list shows: how many the rules keep, the rules, the
/// order, and the way to index the games a material or castling rule
/// cannot read yet.
class _CorpusFilters extends StatelessWidget {
  const _CorpusFilters({required this.library});
  final DatabaseLibrary library;

  @override
  Widget build(BuildContext context) {
    final filter = library.filter;
    final theme = Theme.of(context);
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: filterCountHeight,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _kept(),
                    key: const ValueKey('corpus-count'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                if (!filter.rules.isEmpty || filter.strongestFirst)
                  TextButton(
                    onPressed: () =>
                        unawaited(library.search(const CorpusFilter())),
                    child: const Text('Clear filters'),
                  ),
              ],
            ),
          ),
          FilterRules(
            filter: filter.rules,
            fields: [
              for (final MapEntry(:key, :value) in filterFields.entries)
                if (!_unkept.contains(key)) value,
            ],
            valuesOf: (_) => const [],
            onEdit: library.editRules,
            onApply: (rules) => unawaited(library.applyRules(rules)),
            between: [
              ToggleChip(
                label: 'Strongest first',
                selected: filter.strongestFirst,
                onSelected: (value) => unawaited(
                  library.search(
                    filter.copyWith(strongestFirst: value, offset: 0),
                  ),
                ),
              ),
            ],
          ),
          if (_indexable) _IndexPrompt(library: library),
        ],
      ),
    );
  }

  /// The headers the database does not keep.
  static const _unkept = {'Opening'};

  /// Whether a rule reads shapes some games do not have yet.
  bool get _indexable =>
      library.size.unindexed > 0 &&
      (library.indexing || library.filter.rules.readsShape);

  /// `1,204 of 1,944,320 games`, or all of them when no rule narrows.
  String _kept() {
    final games = library.size.games;
    final all = games == 1 ? '1 game' : '${_count(games)} games';
    if (library.filter.rules.isEmpty) return all;
    final total = library.total;
    return total == null ? 'Counting games…' : '${_count(total)} of $all';
  }
}

/// Says how many games a material or castling rule cannot read yet, with
/// the button that indexes them, or stops the indexing under way.
class _IndexPrompt extends StatelessWidget {
  const _IndexPrompt({required this.library});
  final DatabaseLibrary library;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: Space.m),
      Text(
        library.size.unindexed == 1
            ? '1 game is not indexed for the material and castling rules, '
                  'which skip it.'
            : '${_count(library.size.unindexed)} games are not indexed for '
                  'the material and castling rules, which skip them.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: Space.xs),
      Align(
        alignment: Alignment.centerLeft,
        child: library.indexing
            ? OutlinedButton.icon(
                icon: const Icon(AppIcons.stop, size: IconSize.action),
                onPressed: library.stoppingIndex ? null : library.stopIndexing,
                label: const Text('Stop'),
              )
            : OutlinedButton.icon(
                icon: const Icon(AppIcons.run, size: IconSize.action),
                onPressed: library.busy
                    ? null
                    : () => unawaited(library.indexGames()),
                label: const Text('Index games'),
              ),
      ),
    ],
  );
}

/// `Master games · 1,944,320 games · 2.0 GB · Sep 2020 – Sep 2026 · TWIC
/// issues 1340–1612 · 2 PGN files imported`, or what is missing.
String _summary(CorpusSize size) {
  if (size.games == 0) return 'Master games · empty';
  return [
    'Master games',
    size.games == 1 ? '1 game' : '${_count(size.games)} games',
    _bytes(size.bytes),
    ?_span(size),
    if (size.firstIssue > 0)
      size.firstIssue == size.lastIssue
          ? 'TWIC issue ${size.firstIssue}'
          : 'TWIC issues ${size.firstIssue}–${size.lastIssue}',
    if (size.imports > 0)
      size.imports == 1
          ? '1 PGN file imported'
          : '${size.imports} PGN files imported',
  ].join(' · ');
}

String _count(int n) => NumberFormat.decimalPattern().format(n);

String _bytes(int bytes) => bytes >= 1 << 30
    ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB'
    : '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';

/// `Sep 2020 – Sep 2026` from PGN dates; null when neither is readable.
String? _span(CorpusSize size) {
  final first = _month(size.firstDate);
  final last = _month(size.lastDate);
  if (first == null && last == null) return null;
  if (first == null || last == null || first == last) return first ?? last;
  return '$first – $last';
}

String? _month(String pgnDate) {
  final parts = pgnDate.split('.');
  final year = int.tryParse(parts.first);
  if (year == null) return null;
  final month = parts.length > 1 ? int.tryParse(parts[1]) : null;
  if (month == null || month < 1 || month > 12) return '$year';
  return DateFormat.yMMM().format(DateTime(year, month));
}

/// What the app keeps on disk, measured: a button in the heading that opens
/// the list. It is for the day the disk fills up, not for every visit.
class _StorageButton extends StatelessWidget {
  const _StorageButton({required this.library});
  final DatabaseLibrary library;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    key: const ValueKey('storage'),
    icon: const Icon(AppIcons.storage, size: IconSize.action),
    onPressed: () => unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => _StorageDialog(library: library),
      ),
    ),
    label: Text(
      library.measuring && library.storage.isEmpty
          ? 'Storage · measuring…'
          : 'Storage · ${formatBytes(_total(library.storage))}',
    ),
  );
}

int _total(List<StoreUsage> stores) =>
    stores.fold(0, (sum, store) => sum + store.bytes);

class _StorageDialog extends StatelessWidget {
  const _StorageDialog({required this.library});
  final DatabaseLibrary library;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      final muted = Theme.of(context).colorScheme.onSurfaceVariant;
      return AlertDialog(
        title: Text('Storage · ${formatBytes(_total(library.storage))}'),
        content: SizedBox(
          width: dialogMedium,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final store in library.storage)
                if (store.bytes > 0)
                  ListTile(
                    key: ValueKey('store-${store.name}'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Tooltip(
                      message: store.path,
                      child: Text(store.name),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          formatBytes(store.bytes),
                          style: TextStyle(color: muted),
                        ),
                        if (store.removable)
                          ToolButton(
                            icon: AppIcons.delete,
                            tooltip: 'Delete ${store.name}…',
                            onPressed: library.removing != null
                                ? null
                                : () => unawaited(_remove(context, store)),
                          ),
                      ],
                    ),
                  ),
              if (library.problem case final problem?) ProblemLine(problem),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );

  Future<void> _remove(BuildContext context, StoreUsage store) async {
    final sure = await confirmAction(
      context,
      title: 'Delete “${store.name}”?',
      message: store.name.startsWith('Leftover')
          ? 'A copy left beside a database the app rebuilds. '
                'Deleting it frees ${formatBytes(store.bytes)}.'
          : 'Frees ${formatBytes(store.bytes)}. Download TWIC and import '
                'the PGN files again to get the games back; the PGN files '
                'themselves are not touched.',
      confirm: 'Delete',
    );
    if (sure) await library.remove(store);
  }
}
