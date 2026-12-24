import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../ui/choice_field.dart';
import '../../ui/form_dialog.dart';
import '../../ui/status_bar.dart';
import '../../ui/theme.dart';
import 'my_games.dart';

/// Adds a PGN file with games of the user's: over-the-board ones, or any
/// that no site downloads. Asks which player they are only where no name
/// they are known by is in the file.
Future<void> addPgnGames(BuildContext context, MyGames games) async {
  final files = games.files;
  if (files == null || games.running || games.savingAccounts) return;
  final say = StatusScope.of(context);
  final path = await files.pick();
  if (path == null) return;
  final file = p.basename(path);
  final (:players, :problem) = await files.look(path);
  if (problem != null) return say('Could not read $file: $problem');
  if (players.isEmpty) return say('No games in $file.');
  var names = games.namesIn(players.keys);
  if (names == null) {
    if (!context.mounted) return;
    final name = await _whichPlayer(context, file, players);
    if (name == null) return;
    names = games.namesWith(name);
  }
  if (!await games.addFile(path, names: names)) {
    say('Could not add $file. Try again.');
  }
}

Future<String?> _whichPlayer(
  BuildContext context,
  String file,
  Map<String, int> players,
) => showDialog<String>(
  context: context,
  builder: (_) => _WhichPlayer(file: file, players: players),
);

/// Which of a file's players the user is. The one in the most games is
/// filled in: a file of one's own games has oneself in all of them.
class _WhichPlayer extends StatefulWidget {
  const _WhichPlayer({required this.file, required this.players});

  final String file;
  final Map<String, int> players;

  @override
  State<_WhichPlayer> createState() => _WhichPlayerState();
}

class _WhichPlayerState extends State<_WhichPlayer> {
  String _typed = '';

  @override
  void initState() {
    super.initState();
    _typed = widget.players.keys.first;
  }

  String? get _name {
    final typed = _typed.trim().toLowerCase();
    return widget.players.keys
        .where((name) => name.toLowerCase() == typed)
        .firstOrNull;
  }

  void _add() {
    if (_name case final name?) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.players[_name];
    return FormDialog(
      title: 'Which player are you?',
      confirm: count == null
          ? 'Add games'
          : count == 1
          ? 'Add 1 game'
          : 'Add $count games',
      onConfirm: count == null ? null : _add,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.file, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: Space.m),
          ChoiceField(
            text: _typed,
            options: widget.players.keys.toList(),
            hint: 'Your name',
            label: 'Your name',
            onChanged: (typed) => setState(() => _typed = typed),
            onSubmitted: (typed) => setState(() => _typed = typed),
          ),
        ],
      ),
    );
  }
}
