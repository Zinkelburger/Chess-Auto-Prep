import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/players/player.dart';
import '../../storage/master_players.dart';
import '../../ui/check_row.dart';
import '../../ui/dialog_content.dart';
import '../../ui/form_dialog.dart';
import '../../ui/list_message.dart';
import '../../ui/theme.dart';
import 'master_player_games.dart';

/// Asks which people of the master games are [player] and adds their games:
/// every name found, with how many games it has, so nothing is added under
/// a name somebody else shares. Answers whether games were added.
Future<bool> showMasterGames(
  BuildContext context,
  Player player, {
  required MasterPlayerGames games,
  required Future<String?> Function(List<MasterPerson> chosen) onAdd,
  required VoidCallback onDatabases,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _MasterGamesDialog(player, games, onAdd, onDatabases),
    ) ??
    false;

class _MasterGamesDialog extends StatefulWidget {
  const _MasterGamesDialog(
    this.player,
    this.games,
    this.onAdd,
    this.onDatabases,
  );

  final Player player;
  final MasterPlayerGames games;

  /// Adds the chosen people's games; answers what went wrong, or null.
  final Future<String?> Function(List<MasterPerson> chosen) onAdd;

  /// Shows the Databases mode, where master games come from.
  final VoidCallback onDatabases;

  @override
  State<_MasterGamesDialog> createState() => _MasterGamesDialogState();
}

class _MasterGamesDialogState extends State<_MasterGamesDialog> {
  MasterSearch? _search;
  final _chosen = <MasterPerson>{};
  bool _adding = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  Future<void> _find() async {
    final found = await widget.games.find(widget.player);
    if (!mounted) return;
    setState(() {
      _search = found;
      if (found is MasterFound) _chosen.addAll(found.chosen);
    });
  }

  Future<void> _add() async {
    setState(() {
      _adding = true;
      _problem = null;
    });
    final problem = await widget.onAdd(_chosen.toList());
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context, true);
    setState(() {
      _adding = false;
      _problem = problem;
    });
  }

  int get _count => _chosen.fold(0, (sum, person) => sum + person.games);

  @override
  Widget build(BuildContext context) => switch (_search) {
    MasterNotFound(:final sentence, :final noDatabase) => _nothing(
      sentence,
      noDatabase,
    ),
    _ => _form(context),
  };

  /// Nobody to choose: what is missing, and the way to it.
  Widget _nothing(String sentence, bool noDatabase) => AlertDialog(
    title: const Text('Add master games'),
    content: DialogContent(child: Text(sentence)),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      if (noDatabase)
        FilledButton(
          onPressed: () {
            Navigator.pop(context);
            widget.onDatabases();
          },
          child: const Text('Open Databases'),
        ),
    ],
  );

  Widget _form(BuildContext context) => FormDialog(
    title: 'Add master games',
    width: dialogWide,
    confirm: _chosen.isEmpty ? 'Add games' : 'Add ${_games(_count)}',
    onConfirm: _chosen.isEmpty ? null : () => unawaited(_add()),
    busy: _adding,
    working: _search == null,
    canFail: true,
    problem: _problem,
    body: SizedBox(height: _listHeight, child: _body(context)),
  );

  static const _listHeight = 240.0;

  Widget _body(BuildContext context) => switch (_search) {
    null || MasterNotFound() => const ListMessage.loading(
      'Searching the master games…',
      inset: 0,
    ),
    MasterFound(:final people) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Tick the names that are ${widget.player.name}.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: Space.s),
        Expanded(
          child: ListView.separated(
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemCount: people.length,
            itemBuilder: (context, i) => _person(people[i]),
          ),
        ),
      ],
    ),
  };

  Widget _person(MasterPerson person) {
    // Every way the games write one person, on one line; all on hover.
    final names = person.names.join(' / ');
    final facts = _facts(person).join(' · ');
    return CheckRow(
      label: names,
      detail: facts,
      tooltip: '$names\n$facts',
      value: _chosen.contains(person),
      onChanged: _adding
          ? null
          : (on) => setState(
              () => on ? _chosen.add(person) : _chosen.remove(person),
            ),
    );
  }

  static List<String> _facts(MasterPerson person) => [
    _games(person.games),
    if (person.firstYear case final first?)
      first == person.lastYear ? '$first' : '$first–${person.lastYear}',
    if (person.bestRating case final rating?) 'up to $rating',
    if (person.fide case final fide?) 'FIDE $fide',
  ];

  static String _games(int n) => n == 1 ? '1 game' : '$n games';
}
