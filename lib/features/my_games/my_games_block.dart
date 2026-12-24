import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../chess/tactics/game_ids.dart';
import '../../storage/my_accounts.dart';
import '../../ui/form_dialog.dart';
import '../../ui/problem_line.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import 'add_pgn.dart';
import 'my_games.dart';
import 'my_games_words.dart';

/// The top of the My games column: whose games these are, the one button
/// that fetches and reviews them, and one line saying where that stands.
/// With no username yet it is only the way to add one.
class MyGamesBlock extends StatelessWidget {
  const MyGamesBlock({super.key, required this.games, this.primary = true});

  final MyGames games;

  /// Whether getting the games is the thing to do in the column. Where
  /// there are puzzles to play it is not, and its button steps back so
  /// Play is the one filled button.
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: games,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (games.accountProblem case final problem?) ProblemLine(problem),
            games.accounts.isEmpty ? _setUp(context) : _ready(context),
          ],
        ),
      ),
    );
  }

  Widget _setUp(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Add your Lichess or Chess.com username, or a PGN of your games, to '
        'see where they left your book and to turn your mistakes into '
        'puzzles.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: Space.s),
      // As wide as their words, as every list's one button is.
      Wrap(
        spacing: Space.s,
        runSpacing: Space.s,
        children: [
          _action(
            primary: primary,
            onPressed: games.savingAccounts
                ? null
                : () => unawaited(editAccounts(context, games)),
            label: 'Add accounts…',
          ),
          if (games.files != null) _AddPgn(games: games),
        ],
      ),
      const SizedBox(height: Space.s),
      const Divider(height: 1),
    ],
  );

  Widget _ready(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final line = myGamesLine(games.status);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Usernames(games: games),
        // Games from a PGN say nothing of their speed.
        if (GameSite.online.any(games.accounts.containsKey)) ...[
          _Speeds(games: games),
          const SizedBox(height: Space.xs),
        ],
        Wrap(
          spacing: Space.s,
          runSpacing: Space.s,
          children: [
            _Transport(games: games, primary: primary),
            if (games.files != null) _AddPgn(games: games),
          ],
        ),
        if (line.isNotEmpty) ...[
          const SizedBox(height: Space.xs),
          Text(
            line,
            style: switch (games.status) {
              MyGamesFailed() ||
              MyGamesNotDownloaded() => text.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
              _ => text.bodySmall,
            },
          ),
        ],
        const SizedBox(height: Space.s),
        const Divider(height: 1),
      ],
    );
  }
}

/// Each username on its own line, and the way to change them.
class _Usernames extends StatelessWidget {
  const _Usernames({required this.games});

  final MyGames games;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final MapEntry(key: site, value: account)
                  in games.accounts.entries)
                Tooltip(
                  message: site == GameSite.pgn
                      ? 'Your name in PGN files'
                      : '${site.label} username',
                  child: Text(
                    account.username,
                    style: text.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ),
        TextButton(
          onPressed: games.running || games.savingAccounts
              ? null
              : () => unawaited(editAccounts(context, games)),
          child: const Text('Change'),
        ),
      ],
    );
  }
}

/// The time controls of the games reviewed and checked against the book.
/// At least one stays on, and none changes while a review runs.
class _Speeds extends StatelessWidget {
  const _Speeds({required this.games});

  final MyGames games;

  @override
  Widget build(BuildContext context) {
    final speeds = games.speeds;
    return Wrap(
      spacing: Space.xs,
      runSpacing: Space.xs,
      children: [
        for (final speed in GameSpeed.values)
          ToggleChip(
            label: speed.label,
            selected: speeds.contains(speed),
            onSelected:
                games.running || (speeds.length == 1 && speeds.contains(speed))
                ? null
                : (on) => games.setSpeeds(
                    on ? {...speeds, speed} : ({...speeds}..remove(speed)),
                  ),
          ),
      ],
    );
  }
}

/// Get games, Pause while it runs, Resume after a pause.
class _Transport extends StatelessWidget {
  const _Transport({required this.games, required this.primary});

  final MyGames games;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final pausing = switch (games.status) {
      MyGamesDownloading(:final pausing) => pausing,
      MyGamesReviewing(:final pausing) => pausing,
      _ => false,
    };
    final (label, tip) = games.running
        ? (
            'Pause',
            'Stop after the game being looked at; press again to carry on',
          )
        : games.queued > 0
        ? (
            'Resume',
            games.queued == 1
                ? 'Carry on with the 1 game still to look at'
                : 'Carry on with the ${games.queued} games still to look at',
          )
        : (
            'Get games',
            'Get the games you played since the last time and turn your '
                'mistakes in them into puzzles',
          );
    return Tooltip(
      message: tip,
      child: _action(
        primary: primary,
        onPressed: pausing
            ? null
            : games.running
            ? games.pause
            : games.savingAccounts
            ? null
            : () => unawaited(games.start()),
        label: label,
      ),
    );
  }
}

/// The way in for games no site has: over the board, above all.
class _AddPgn extends StatelessWidget {
  const _AddPgn({required this.games});

  final MyGames games;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Add your games from a PGN file, such as a tournament’s',
    child: _action(
      primary: false,
      onPressed: games.running || games.savingAccounts
          ? null
          : () => unawaited(addPgnGames(context, games)),
      label: 'Add PGN…',
    ),
  );
}

/// The block's button: filled where it is the thing to do, outlined where
/// something else in the column is. Two fit beside each other in the column.
Widget _action({
  required bool primary,
  required VoidCallback? onPressed,
  required String label,
}) {
  const style = ButtonStyle(
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: Space.l)),
  );
  final words = Text(label);
  return primary
      ? FilledButton(onPressed: onPressed, style: style, child: words)
      : OutlinedButton(onPressed: onPressed, style: style, child: words);
}

/// Opens the usernames and keeps what was typed. Nothing downloads.
Future<void> editAccounts(BuildContext context, MyGames games) async {
  final files = await games.files?.paths() ?? const [];
  if (!context.mounted) return;
  final chosen = await showDialog<_Chosen>(
    context: context,
    builder: (_) => _AccountsDialog(accounts: games.accounts, files: files),
  );
  if (chosen == null) return;
  await games.saveUsernames(
    lichess: chosen.lichess,
    chesscom: chosen.chesscom,
    names: chosen.names,
  );
  await games.removeFiles(chosen.removed);
}

/// What to keep: a blank username for none, and the files to take away.
typedef _Chosen = ({
  String lichess,
  String chesscom,
  String names,
  Set<String> removed,
});

/// The usernames, typed in: no password, no login; and with PGN files added,
/// the names used in them and the way to take a file away. Nothing is
/// downloaded from here.
class _AccountsDialog extends StatefulWidget {
  const _AccountsDialog({required this.accounts, required this.files});

  final Map<GameSite, Account> accounts;

  /// The user's PGN files, by path.
  final List<String> files;

  @override
  State<_AccountsDialog> createState() => _AccountsDialogState();
}

class _AccountsDialogState extends State<_AccountsDialog> {
  late final _lichess = TextEditingController(
    text: widget.accounts[GameSite.lichess]?.username ?? '',
  );
  late final _chesscom = TextEditingController(
    text: widget.accounts[GameSite.chesscom]?.username ?? '',
  );
  late final _names = TextEditingController(
    text: widget.accounts[GameSite.pgn]?.username ?? '',
  );
  final _removed = <String>{};

  @override
  void dispose() {
    _lichess.dispose();
    _chesscom.dispose();
    _names.dispose();
    super.dispose();
  }

  void _save() => Navigator.of(context).pop((
    lichess: usernameIn(_lichess.text),
    chesscom: usernameIn(_chesscom.text),
    names: namesIn(_names.text).join('; '),
    removed: _removed,
  ));

  Widget _field(TextEditingController controller, String label, bool first) =>
      TextField(
        controller: controller,
        autofocus: first,
        decoration: InputDecoration(labelText: label),
        onSubmitted: (_) => _save(),
      );

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      title: 'My accounts',
      confirm: 'Save',
      onConfirm: _save,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _field(_lichess, 'Lichess username', true),
          const SizedBox(height: Space.m),
          _field(_chesscom, 'Chess.com username', false),
          const SizedBox(height: Space.m),
          Text(
            'Only your username: your games are public. Leave one blank if '
            'you do not play there.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (widget.files.isNotEmpty) ...[
            const SizedBox(height: Space.l),
            _field(_names, 'Names used in PGN files', false),
            const SizedBox(height: Space.s),
            Wrap(
              spacing: Space.s,
              runSpacing: Space.xs,
              children: [
                for (final file in widget.files)
                  if (!_removed.contains(file))
                    InputChip(
                      label: Text(p.basename(file)),
                      tooltip: file,
                      onDeleted: () => setState(() => _removed.add(file)),
                    ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
