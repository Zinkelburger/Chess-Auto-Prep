import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../chess/players/player.dart';
import '../../diagnostics/log.dart';
import '../../ui/attempting.dart';
import '../../ui/dialog_content.dart';
import '../../ui/form_dialog.dart';
import '../../ui/list_row.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import 'players.dart';
import 'saved_games.dart';

/// What removing a person from the directory takes with it.
enum Removal { keepGames, withGames }

/// Asks before [player] leaves the directory, offering to delete their
/// downloaded games too when some would go ([saved], null while they are
/// being counted). With the user's own accounts unreadable nothing can be
/// said to be safe to delete, so that is not offered. Null is Cancel.
Future<Removal?> removePlayer(
  BuildContext context,
  Player player, {
  required GamesSummary? saved,
}) {
  final deleted = saved?.deletable ?? 0;
  return showDialog<Removal>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Remove “${player.name}”?'),
      content: DialogContent(
        child: Text(
          deleted == 0
              ? [
                  'Saved games and studies stay on disk.',
                  if (saved != null && !saved.keptKnown)
                    'Downloads can’t be deleted while your accounts can’t be '
                        'read.',
                ].join(' ')
              : [
                  'Linked studies stay on disk. Their $deleted downloaded '
                      '${deleted == 1 ? 'game' : 'games'} can go to the '
                      'recovery folder too.',
                  if (saved!.kept.isNotEmpty) keptLine(saved.kept),
                ].join(' '),
        ),
      ),
      // Cancel starts focused: Enter and Escape both keep the person.
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (deleted > 0)
          TextButton(
            onPressed: () => Navigator.pop(context, Removal.withGames),
            child: const Text('Remove and delete games'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context, Removal.keepGames),
          child: Text(deleted == 0 ? 'Remove' : 'Remove, keep games'),
        ),
      ],
    ),
  );
}

/// The downloads a delete leaves, in one sentence:
/// `Keeps Lichess alex (your account) and Chess.com bob (also Carol’s).`
String keptLine(List<KeptDownload> kept) {
  final named = [
    for (final k in kept)
      '${k.site.label} ${k.username} '
          '(${k.otherPerson == null ? 'your account' : 'also ${k.otherPerson}’s'})',
  ];
  final list = named.length == 1
      ? named.single
      : '${named.take(named.length - 1).join(', ')} and ${named.last}';
  return 'Keeps $list.';
}

Future<Player?> editPlayer(
  BuildContext context,
  Players players, {
  Player? player,
}) => showDialog<Player>(
  context: context,
  builder: (_) => _PlayerDialog(players: players, player: player),
);

class _PlayerDialog extends StatefulWidget {
  const _PlayerDialog({required this.players, this.player});
  final Players players;
  final Player? player;
  @override
  State<_PlayerDialog> createState() => _PlayerDialogState();
}

class _PlayerDialogState extends State<_PlayerDialog>
    with Attempting<_PlayerDialog> {
  final _form = GlobalKey<FormState>();
  static const fields = {
    'name': 'Name',
    'chesscom': 'Chess.com usernames',
    'lichess': 'Lichess usernames',
    'aliases': 'Names used in PGN files',
    'uscf_id': 'US Chess ID',
    'fide_id': 'FIDE ID',
    'rating': 'Rating',
    'notes': 'Prep notes',
  };
  // An alias written as one string (hand-edited or imported) shows as it is.
  String _initialText(String key) =>
      key == 'aliases' && widget.player?.fields[key] is! String
      ? widget.player?.strings(key).join('; ') ?? ''
      : widget.player?.text(key) ?? '';

  late final _boxes = {
    for (final key in fields.keys)
      key: TextEditingController(text: _initialText(key)),
  };
  late final _files = {...?widget.player?.files};
  @override
  void dispose() {
    for (final c in _boxes.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final original = widget.player;
    final files = original?.fields['pgn_files'];
    final aliases = original?.fields['aliases'];
    final player = (original ?? Player.create(_boxes['name']!.text)).edited({
      if (original == null)
        'pgn_files': <String>[]
      else if (files is List<Object?> &&
          files.whereType<String>().any((file) => !_files.contains(file)))
        'pgn_files': [
          for (final file in files)
            if (file is! String || _files.contains(file)) file,
        ],
      for (final e in _boxes.entries)
        if (original == null || e.value.text != _initialText(e.key))
          e.key: switch (e.key) {
            'aliases' => [
              ...e.value.text
                  .split(';')
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty),
              if (aliases is List<Object?>)
                ...aliases.where((entry) => entry is! String)
              else if (aliases != null && aliases is! String)
                aliases,
            ],
            'rating' || 'fide_id' => int.tryParse(e.value.text),
            _ => e.value.text.trim(),
          },
    });
    const failed = 'Save could not complete. Retry from the player list.';
    final saved = await attempt(
      'save player',
      () => widget.players.save(player, expected: widget.player),
      failure: failed,
    );
    if (saved == null || !mounted) return;
    if (saved) {
      Navigator.of(context).pop(player);
    } else {
      setState(() => problem = widget.players.error ?? failed);
    }
  }

  /// One box of the form, with what it refuses.
  Widget _field(String key, {String? helper}) => TextFormField(
    controller: _boxes[key],
    autofocus: key == 'name',
    minLines: key == 'notes' ? 3 : 1,
    maxLines: key == 'notes' ? 6 : 1,
    decoration: InputDecoration(labelText: fields[key], helperText: helper),
    validator: (value) {
      final text = value?.trim() ?? '';
      if (key == 'name' && text.isEmpty) return 'Enter a player name.';
      if ({'uscf_id', 'fide_id', 'rating'}.contains(key) &&
          text.isNotEmpty &&
          !RegExp(r'^\d+$').hasMatch(text)) {
        return 'Use digits only.';
      }
      if ({'fide_id', 'rating'}.contains(key) && text.length > 10) {
        return 'Use 10 digits at most.';
      }
      if ({'chesscom', 'lichess'}.contains(key) &&
          text.isNotEmpty &&
          !RegExp(r'^[a-zA-Z0-9_,;\s-]+$').hasMatch(text)) {
        return 'Enter usernames, not profile URLs.';
      }
      return null;
    },
  );

  /// Who they are, where their games come from, then the numbers that
  /// identify them side by side, and the notes last.
  List<Widget> _rows() => [
    _field('name'),
    _field('chesscom', helper: 'Separate several with commas.'),
    _field('lichess', helper: 'Separate several with commas.'),
    _field('aliases', helper: 'Exact spellings, separated by semicolons.'),
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: _field('uscf_id')),
        const SizedBox(width: Space.m),
        Expanded(child: _field('fide_id')),
        const SizedBox(width: Space.m),
        Expanded(child: _field('rating')),
      ],
    ),
    _field('notes'),
  ];

  @override
  Widget build(BuildContext context) => FormDialog(
    title: widget.player == null ? 'Add player' : 'Edit ${widget.player!.name}',
    width: dialogMedium,
    confirm: busy ? 'Saving…' : 'Save player',
    onConfirm: _save,
    busy: busy,
    canFail: true,
    problem: problem,
    body: SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final row in _rows())
              Padding(
                padding: const EdgeInsets.only(bottom: Space.m),
                child: row,
              ),
            if (_files.isNotEmpty) ...[
              Text('PGN files', style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: Space.xs),
              Wrap(
                spacing: Space.s,
                children: [
                  for (final file in _files)
                    InputChip(
                      label: Text(p.basename(file)),
                      onDeleted: busy
                          ? null
                          : () => setState(() => _files.remove(file)),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

Future<void> importPlayers(BuildContext context, Players players) =>
    showDialog<void>(context: context, builder: (_) => _ImportDialog(players));

class _ImportDialog extends StatefulWidget {
  const _ImportDialog(this.players);
  final Players players;
  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog>
    with Attempting<_ImportDialog> {
  final _text = TextEditingController();
  List<Player>? _preview;
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _read() {
    try {
      final read = readPlayerList(_text.text);
      if (read.isEmpty) throw const FormatException('No players found.');
      setState(() {
        _preview = read;
        problem = null;
      });
    } on FormatException catch (e) {
      setState(() {
        _preview = null;
        problem = e.message;
      });
    } on Object catch (e) {
      log.w('read pasted players', e);
      setState(() {
        _preview = null;
        problem = 'These players could not be read.';
      });
    }
  }

  Future<void> _save() async {
    final players = _preview!;
    const failed = 'Could not add the players.';
    final saved = await attempt(
      'import players',
      () => widget.players.import(players),
      failure: failed,
    );
    if (saved == null || !mounted) return;
    if (saved) {
      Navigator.pop(context);
    } else {
      setState(() => problem = widget.players.error ?? failed);
    }
  }

  /// One person read from the pasted text: the name over the accounts.
  Widget _previewRow(Player player) {
    final text = Theme.of(context).textTheme;
    final accounts = player.accounts
        .map((a) => '${a.site.label} ${a.username}')
        .join(' · ');
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          player.name,
          style: text.bodyMedium,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          accounts.isEmpty ? 'No online accounts' : accounts,
          style: text.labelSmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => FormDialog(
    title: 'Paste players',
    width: dialogWide,
    confirm: _preview == null
        ? 'Preview players'
        : busy
        ? 'Saving…'
        : widget.players.group == null
        ? 'Add players'
        : 'Add to group',
    onConfirm: _preview == null ? _read : _save,
    busy: busy,
    canFail: true,
    problem: problem,
    body: SizedBox(
      height: dialogListHeight * textScaleOf(context),
      child: Column(
        children: [
          // All the room is for pasting into until there are players to
          // show, so that the dialog keeps its size and none of it is empty.
          Expanded(
            child: TextField(
              controller: _text,
              autofocus: true,
              expands: true,
              maxLines: null,
              textAlignVertical: TextAlignVertical.top,
              decoration: const InputDecoration(
                labelText:
                    'Table with headings (Name, Rating, Chess.com, Lichess) '
                    'or opponents JSON',
              ),
              onChanged: (_) => setState(() => _preview = null),
            ),
          ),
          if (_preview case final preview?) ...[
            const SizedBox(height: Space.m),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${preview.length} ${preview.length == 1 ? 'player' : 'players'}'
                ' · people already listed keep their notes and filled fields',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: Space.xs),
            Expanded(
              flex: 2,
              child: ListView.builder(
                itemCount: preview.length,
                itemExtent: rowExtent(context, twoLineRowHeight),
                itemBuilder: (context, i) => _previewRow(preview[i]),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}
