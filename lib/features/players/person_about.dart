import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../chess/players/player.dart';
import '../../chess/tactics/game_ids.dart';
import '../../ui/app_icons.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/listening_state.dart';
import '../../ui/name_dialog.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'person_actions.dart';
import 'person_row.dart' show PreparedTick;
import 'player_analysis.dart';
import 'player_lookup.dart';
import 'players.dart';

/// `Lichess alexk, alex2 · Chess.com akim · US Chess 12345678`: where a
/// person plays, a site once with every username there.
String accountsLine(Player player) {
  String names(GameSite site) => player.accounts
      .where((a) => a.site == site)
      .map((a) => a.username)
      .join(', ');
  return [
    if (player.accounts.isEmpty) 'No online accounts',
    for (final site in GameSite.online)
      if (names(site) case final names when names.isNotEmpty)
        '${site.label} $names',
    if (player.text('uscf_id').isNotEmpty) 'US Chess ${player.text('uscf_id')}',
  ].join(' · ');
}

/// The About tab: the notes on the person open, which save themselves, then
/// their accounts and the ones suggested for them, the groups they are in,
/// the studies and PGN files linked to them, and the names they have there.
class PersonAbout extends StatelessWidget {
  const PersonAbout({
    super.key,
    required this.analysis,
    required this.person,
    required this.onImport,
  });

  final PlayerAnalysis analysis;
  final PersonActions person;

  /// Asks for a PGN file and links it.
  final VoidCallback onImport;

  Players get _players => person.players;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([analysis, _players]),
    builder: (context, _) {
      final player = _players.withId(analysis.player?.id);
      if (player == null) return const ListMessage('Nobody is open.');
      return ListView(
        // Each person's from the top.
        key: PageStorageKey(player.id),
        padding: const EdgeInsets.all(Space.l),
        children: [
          _Section('Notes', [
            const SizedBox(height: Space.xs),
            NotesBox(
              key: ValueKey(player.id),
              player: player,
              players: _players,
            ),
          ]),
          _Section('Accounts', _accounts(player)),
          if (_players.groups.isNotEmpty)
            _Section(
              'Groups',
              [
                for (final group in _players.groups)
                  if (group.contains(player.id)) _group(context, player, group),
              ],
              action: person.otherGroups(player).isEmpty
                  ? null
                  : (
                      label: 'Add to group',
                      run: _players.busy
                          ? null
                          : () => unawaited(person.addToGroup(context, player)),
                    ),
            ),
          _Section(
            'Studies',
            _studies(player),
            action: (label: 'Link study', run: () => person.onLink(player)),
          ),
          _Section(
            'PGN files',
            [
              for (final file in player.files)
                _Row(
                  p.basename(file),
                  tooltip: file,
                  remove: 'Unlink ${p.basename(file)}',
                  onRemove: _save(
                    player,
                    () => player.withoutStrings('pgn_files', [file]),
                  ),
                ),
            ],
            action: (label: 'Add PGN', run: analysis.busy ? null : onImport),
          ),
          if (player.files.isNotEmpty || player.strings('aliases').isNotEmpty)
            _Section(
              'Names in PGN files',
              [
                for (final name in player.strings('aliases'))
                  _Row(
                    name,
                    remove: 'Remove $name',
                    onRemove: _save(
                      player,
                      () => player.withoutStrings('aliases', [name]),
                    ),
                  ),
              ],
              action: (
                label: 'Add name',
                run: _players.busy
                    ? null
                    : () => unawaited(_addName(context, player)),
              ),
            ),
        ],
      );
    },
  );

  /// What saves [player] as [edited]; off while another save is going.
  VoidCallback? _save(Player player, Player Function() edited) => _players.busy
      ? null
      : () => unawaited(_players.save(edited(), expected: player));

  /// Another name the games in their files are under.
  Future<void> _addName(BuildContext context, Player player) async {
    final name = await showNameDialog(
      context,
      title: 'Add name',
      label: 'Name in PGN files',
      confirm: 'Add name',
      validator: (name) => name.trim().isEmpty ? 'Enter a name.' : null,
    );
    final now = _players.withId(player.id);
    if (name == null || now == null) return;
    await _players.save(
      now.withStrings('aliases', [name.trim()]),
      expected: now,
    );
  }

  List<Widget> _accounts(Player player) {
    String known(String key) => player.text(key);
    return [
      for (final account in player.accounts)
        _Fact(account.site.label, account.username),
      if (known('uscf_id').isNotEmpty) _Fact('US Chess', known('uscf_id')),
      if (known('fide_id').isNotEmpty) _Fact('FIDE', known('fide_id')),
      PlayerLookup(player: player, owner: _players),
    ];
  }

  /// A group they are in: a click steps through it from here.
  Widget _group(BuildContext context, Player player, PlayerGroup group) => _Row(
    group.name,
    tooltip: 'Step through ${group.name}',
    onTap: () => _players.showGroup(group.id),
    trailing: PreparedTick(player: player, group: group, person: person),
    remove: 'Remove from ${group.name}',
    onRemove: _players.busy
        ? null
        : () => unawaited(person.removeFromGroup(context, player, group)),
  );

  List<Widget> _studies(Player player) => [
    _Row(
      'Prep study',
      tooltip: 'Open your study on this player',
      onTap: () => person.onStudy(player),
      remove: PersonActions.hasPrep(player) ? 'Unlink prep study' : null,
      onRemove: _players.busy
          ? null
          : () => unawaited(_players.unlinkPrep(player)),
    ),
    for (final link in player.studies)
      _Row(
        [p.basenameWithoutExtension(link.path), ?link.chapter].join(' · '),
        tooltip: link.path,
        onTap: () => person.onLinkedStudy(link.path, link.chapter),
        remove: 'Unlink study',
        onRemove: _save(player, () => player.withoutStudy(link)),
      ),
  ];
}

/// The notes on [player] as a plain box: what is typed is the owner's from
/// the first letter, and saved once the typing rests.
class NotesBox extends StatefulWidget {
  const NotesBox({super.key, required this.player, required this.players});

  final Player player;
  final Players players;

  @override
  State<NotesBox> createState() => _NotesBoxState();
}

class _NotesBoxState extends State<NotesBox> with ListeningState<NotesBox> {
  late final _text = TextEditingController(text: _kept);

  String get _kept => widget.players.notes.of(
    widget.players.withId(widget.player.id) ?? widget.player,
  );

  @override
  Listenable listenableOf(NotesBox widget) => widget.players;

  /// Notes that came from elsewhere show; what is typed here is the owner's
  /// already.
  @override
  void changed() {
    if (_text.text != _kept) _text.text = _kept;
  }

  @override
  void dispose() {
    unawaited(widget.players.notes.save());
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Notes',
    child: TextField(
      controller: _text,
      minLines: 6,
      maxLines: null,
      keyboardType: TextInputType.multiline,
      style: Theme.of(context).textTheme.bodyMedium,
      onChanged: (words) => widget.players.notes.type(widget.player, words),
    ),
  );
}

/// [rows] with a hairline over each, under their [name] and the way to one
/// more at the end of its line.
class _Section extends StatelessWidget {
  const _Section(this.name, this.rows, {this.action});

  final String name;
  final List<Widget> rows;
  final ({String label, VoidCallback? run})? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Space.l),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: rowExtent(context, listRowHeight),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (action case (:final label, :final run))
                TextButton(onPressed: run, child: Text(label)),
            ],
          ),
        ),
        ...rows,
      ],
    ),
  );
}

/// One thing linked to the person: a click opens it, × takes it off them.
class _Row extends StatelessWidget {
  const _Row(
    this.name, {
    this.tooltip,
    this.onTap,
    this.trailing,
    this.remove,
    this.onRemove,
  });

  final String name;
  final String? tooltip;
  final VoidCallback? onTap;
  final Widget? trailing;

  /// What × does; none when there is nothing to take off.
  final String? remove;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final words = Text(
      name,
      style: bodySmallInk(Theme.of(context)),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return Column(
      children: [
        const Divider(height: 1),
        ListRow(
          onTap: onTap,
          padding: EdgeInsets.zero,
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: switch (tooltip) {
                    final tip? => Tooltip(message: tip, child: words),
                    null => words,
                  },
                ),
              ),
              ?trailing,
              if (remove case final remove?)
                ToolButton(
                  icon: AppIcons.remove,
                  tooltip: remove,
                  size: IconSize.menu,
                  onPressed: onRemove,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// `US Chess   12345678`: the number or name can be selected and copied.
class _Fact extends StatelessWidget {
  const _Fact(this.name, this.value);

  final String name;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const Divider(height: 1),
      ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: rowExtent(context, listRowHeight),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(name, style: Theme.of(context).textTheme.bodySmall),
            ),
            Expanded(
              flex: 3,
              child: SelectableText(
                value,
                maxLines: 1,
                style: bodySmallInk(Theme.of(context)),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}
