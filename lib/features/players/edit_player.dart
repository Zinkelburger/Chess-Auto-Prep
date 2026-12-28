import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../chess/players/found_player.dart';
import '../../chess/players/player.dart';
import '../../chess/tactics/game_ids.dart';
import '../../ui/attempting.dart';
import '../../ui/dialog_content.dart';
import '../../ui/form_dialog.dart';
import '../../ui/theme.dart';
import 'accounts_box.dart';
import 'name_box.dart';
import 'name_search.dart';
import 'players.dart';

/// Asks who a player is and saves them: somebody new, called [name] to start
/// with, or [player] as they are now. The player saved, or null.
Future<Player?> editPlayer(
  BuildContext context,
  Players players, {
  Player? player,
  String name = '',
}) => showDialog<Player>(
  context: context,
  builder: (_) => _PlayerDialog(players: players, player: player, name: name),
);

class _PlayerDialog extends StatefulWidget {
  const _PlayerDialog({required this.players, this.player, required this.name});
  final Players players;
  final Player? player;
  final String name;
  @override
  State<_PlayerDialog> createState() => _PlayerDialogState();
}

class _PlayerDialogState extends State<_PlayerDialog>
    with Attempting<_PlayerDialog> {
  static const _numbers = {
    'uscf_id': 'US Chess ID',
    'fide_id': 'FIDE ID',
    'rating': 'Rating',
  };

  final _form = GlobalKey<FormState>();
  late final _search = NameSearch(widget.players.findPlayers);
  late final _boxes = {
    for (final key in ['name', ..._numbers.keys])
      key: TextEditingController(text: _before(key)),
  };
  late final _sites = [
    for (final site in [GameSite.chesscom, GameSite.lichess])
      SiteAccounts(site, widget.player),
  ];
  late final _files = {...?widget.player?.files};

  /// The numbers of whoever was picked last: another pick takes them away
  /// where it has none itself, and leaves what was typed.
  Map<String, String> _picked = const {};

  String _before(String key) => widget.player?.text(key) ?? '';

  @override
  void initState() {
    super.initState();
    if (widget.name.isEmpty) return;
    _boxes['name']!.text = widget.name;
    _search.typed(widget.name);
  }

  @override
  void dispose() {
    _search.dispose();
    for (final box in _boxes.values) {
      box.dispose();
    }
    for (final site in _sites) {
      site.dispose();
    }
    super.dispose();
  }

  /// Fills in who [found] is. Their accounts are nowhere to be found, so
  /// the keys go to those.
  void _pick(FoundPlayer found) {
    final numbers = {
      'uscf_id': found.usChessId ?? '',
      'fide_id': '${found.fideId ?? ''}',
      'rating': '${found.rating ?? ''}',
    };
    _boxes['name']!.text = found.name;
    for (final MapEntry(:key, :value) in numbers.entries) {
      final box = _boxes[key]!;
      if (value.isNotEmpty || box.text == _picked[key]) box.text = value;
    }
    _picked = numbers;
    _sites.first.focus.requestFocus();
  }

  Player _edited() {
    final original = widget.player;
    final files = original?.fields['pgn_files'];
    return (original ?? Player.create(_boxes['name']!.text)).edited({
      if (original == null)
        'pgn_files': <String>[]
      else if (files is List<Object?> &&
          files.whereType<String>().any((file) => !_files.contains(file)))
        'pgn_files': [
          for (final file in files)
            if (file is! String || _files.contains(file)) file,
        ],
      for (final MapEntry(:key, value: box) in _boxes.entries)
        if (box.text != _before(key))
          key: switch (key) {
            'rating' || 'fide_id' => int.tryParse(box.text.trim()),
            _ => box.text.trim(),
          },
      for (final site in _sites)
        if (site.edited) site.site.name: site.text,
    });
  }

  Future<void> _save() async {
    final sites = [for (final site in _sites) site.check()];
    if (!_form.currentState!.validate() || sites.contains(false)) return;
    final player = _edited();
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

  String? _numberProblem(String key, String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    if (!RegExp(r'^\d+$').hasMatch(text)) return 'Use digits only.';
    return key != 'uscf_id' && text.length > 10
        ? 'Use 10 digits at most.'
        : null;
  }

  Widget _number(String key) => TextFormField(
    controller: _boxes[key],
    decoration: InputDecoration(labelText: _numbers[key], errorMaxLines: 2),
    validator: (value) => _numberProblem(key, value),
  );

  Widget _linkedFiles() => Wrap(
    spacing: Space.s,
    runSpacing: Space.xs,
    children: [
      for (final file in _files)
        InputChip(
          label: Text(p.basename(file)),
          tooltip: file,
          onDeleted: busy ? null : () => setState(() => _files.remove(file)),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    return FormDialog(
      title: player == null ? 'Add player' : 'Edit ${player.name}',
      width: dialogMedium,
      confirm: player == null ? 'Add' : 'Save',
      onConfirm: _save,
      busy: busy,
      canFail: true,
      problem: problem,
      body: DialogFields(
        child: Form(
          key: _form,
          autovalidateMode: AutovalidateMode.onUserInteractionIfError,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.m,
            children: [
              NameBox(
                controller: _boxes['name']!,
                search: _search,
                onPick: _pick,
                validator: (value) =>
                    (value ?? '').trim().isEmpty ? 'Enter a name.' : null,
              ),
              for (final site in _sites) AccountsBox(site),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.m,
                children: [
                  for (final key in _numbers.keys)
                    Expanded(child: _number(key)),
                ],
              ),
              if (_files.isNotEmpty) _linkedFiles(),
            ],
          ),
        ),
      ),
    );
  }
}
