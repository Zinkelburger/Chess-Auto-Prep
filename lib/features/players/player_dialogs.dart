import 'package:flutter/material.dart';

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
          accounts,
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
