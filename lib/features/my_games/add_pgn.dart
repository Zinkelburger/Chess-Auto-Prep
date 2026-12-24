import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../chess/tactics/own_games.dart' show likelyOwner;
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
  final (:players, games: count, :problem) = await files.look(path);
  if (problem != null) return say('Could not read $file: $problem');
  if (players.isEmpty) return say('No games in $file.');
  var names = games.namesIn(players.keys);
  if (names == null) {
    if (!context.mounted) return;
    final name = await _whichPlayer(context, file, players, count);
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
  int games,
) => showDialog<String>(
  context: context,
  builder: (_) => _WhichPlayer(
    file: file,
    players: players,
    likely: likelyOwner(players, games),
  ),
);

/// Which of a file's players the user is. [likely], the one who can only be
/// them, is filled in ([likelyOwner]); where two could be, the user says.
class _WhichPlayer extends StatefulWidget {
  const _WhichPlayer({
    required this.file,
    required this.players,
    required this.likely,
  });

  final String file;
  final Map<String, int> players;
  final String? likely;

  @override
  State<_WhichPlayer> createState() => _WhichPlayerState();
}

class _WhichPlayerState extends State<_WhichPlayer> {
  late final _initial = widget.likely ?? '';
  String? _changed;
  String get _typed => _changed ?? _initial;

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
            onChanged: (typed) => setState(() => _changed = typed),
            onSubmitted: (typed) => setState(() => _changed = typed),
          ),
        ],
      ),
    );
  }
}
