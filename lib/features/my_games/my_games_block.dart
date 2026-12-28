import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../chess/tactics/game_ids.dart';
import '../../storage/my_accounts.dart';
import '../../ui/app_action.dart';
import '../../ui/app_icons.dart';
import '../../ui/form_dialog.dart';
import '../../ui/list_fold.dart';
import '../../ui/list_sizes.dart';
import '../../ui/longest_fit.dart';
import '../../ui/menu_entry.dart';
import '../../ui/pane_header.dart';
import '../../ui/problem_line.dart';
import '../../ui/row_actions.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import '../../ui/tool_button.dart';
import 'add_pgn.dart';
import 'my_games.dart';
import 'my_games_words.dart';

/// The top of the My games column: its name with the button that fetches and
/// reviews the games, its `⋯` with whose games these are, the way in for a PGN
/// and the opening book they are read against, and the [action] at the end;
/// then, once there is something to say, where the fetching stands. With no
/// username yet it is only the way to add one.
class MyGamesBlock extends StatelessWidget {
  const MyGamesBlock({
    super.key,
    required this.games,
    this.primary = true,
    this.tools = const [],
    this.action,
  });

  final MyGames games;

  /// Whether saying whose games these are is the thing to do in the column:
  /// it is not where there are puzzles to play.
  final bool primary;

  /// Rows for the end of the `⋯`: what to do with the opening book.
  final List<Widget> tools;

  /// The one thing to do with all of it, a [ColumnAction]; null for nothing.
  final Widget? action;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: games,
    builder: (context, _) {
      final setUp = games.accounts.isNotEmpty;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, room) => PaneHeader(
              'My games',
              actions: [
                if (setUp) ...[
                  _Transport(games: games),
                  RowActions(
                    tooltip: 'More actions',
                    extent: const Size(rowMenuWidth, columnButtonSize),
                    children: [
                      ...menuEntries([
                        if (games.files != null) _addPgn(context),
                        _accounts(context),
                      ]),
                      ...tools,
                    ],
                  ),
                ],
              ],
              trailing: switch (action) {
                // What the buttons before it leave, so that its label is the
                // short one before anything is cut.
                final action? => ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth:
                        room.maxWidth -
                        (setUp ? _buttons : _edges) -
                        ListFold.widthOf(context),
                  ),
                  child: action,
                ),
                null => null,
              },
            ),
          ),
          if (games.accountProblem case final problem?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.m),
              child: ProblemLine(problem),
            ),
          if (setUp) _Standing(games.status) else _setUp(context),
        ],
      );
    },
  );

  /// The room around the name and the action, and the buttons between them.
  static const _edges = Space.m + 2 * Space.xs;
  static const _buttons = _edges + Space.xs + columnButtonSize + rowMenuWidth;

  AppAction _addPgn(BuildContext context) => AppAction(
    'Add PGN',
    games.running || games.savingAccounts
        ? null
        : () => unawaited(addPgnGames(context, games)),
  );

  AppAction _accounts(BuildContext context) => AppAction(
    'My accounts',
    games.running || games.savingAccounts
        ? null
        : () => unawaited(editAccounts(context, games)),
  );

  Widget _setUp(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
    child: Column(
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
              label: 'Add accounts',
            ),
            if (games.files != null) _AddPgn(games: games),
          ],
        ),
      ],
    ),
  );
}

/// Where the download and the review stand; no room taken while there is
/// nothing to say. While they run it is one line, so that nothing under it
/// moves as they count; what they came to is all there on hover, and what
/// went wrong on screen.
class _Standing extends StatelessWidget {
  const _Standing(this.status);

  final MyGamesStatus status;

  @override
  Widget build(BuildContext context) {
    final words = myGamesLine(status);
    if (words.isEmpty) return const SizedBox.shrink();
    final style = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xs),
      child: switch (status) {
        MyGamesFailed() || MyGamesNotDownloaded() => Text(
          words,
          style: style?.copyWith(color: Theme.of(context).colorScheme.error),
        ),
        MyGamesDownloading() || MyGamesReviewing() => Tooltip(
          message: words,
          child: LongestFit(
            choices: [words, ?myGamesShortLine(status)],
            style: style,
          ),
        ),
        _ => Tooltip(
          message: words,
          child: Text(
            words,
            style: style,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      },
    );
  }
}

/// The time controls of the games reviewed and checked against the book.
/// At least one stays on, and none changes while a review runs.
class TimeControls extends StatelessWidget {
  const TimeControls({super.key, required this.games});

  final MyGames games;

  @override
  Widget build(BuildContext context) {
    final speeds = games.speeds;
    return Padding(
      // To the column's edge: the four just fit on a line.
      padding: const EdgeInsets.only(left: Space.m, bottom: Space.xs),
      child: Wrap(
        spacing: Space.xs,
        runSpacing: Space.xs,
        children: [
          for (final speed in GameSpeed.values)
            ToggleChip(
              label: speed.label,
              selected: speeds.contains(speed),
              onSelected:
                  games.running ||
                      (speeds.length == 1 && speeds.contains(speed))
                  ? null
                  : (on) => games.setSpeeds(
                      on ? {...speeds, speed} : ({...speeds}..remove(speed)),
                    ),
            ),
        ],
      ),
    );
  }
}

/// Get games, Pause while it runs, Resume after a pause: one symbol in one
/// place, so that nothing moves and the keyboard stays on it as it changes.
class _Transport extends StatelessWidget {
  const _Transport({required this.games});

  final MyGames games;

  @override
  Widget build(BuildContext context) {
    final (:label, :tip, :icon, :run) = _transport(games);
    return ToolButton(
      icon: icon,
      tooltip: '$label\n$tip',
      extent: const Size.square(columnButtonSize),
      onPressed: run,
    );
  }
}

/// The same button in words, for a list with nothing in it; no room taken
/// while the games are on their way.
class GetGamesButton extends StatelessWidget {
  const GetGamesButton({super.key, required this.games});

  final MyGames games;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: games,
    builder: (context, _) {
      if (games.running) return const SizedBox.shrink();
      final (:label, :tip, icon: _, :run) = _transport(games);
      return Tooltip(
        message: tip,
        child: OutlinedButton(onPressed: run, child: Text(label)),
      );
    },
  );
}

({String label, String tip, IconData icon, VoidCallback? run}) _transport(
  MyGames games,
) {
  final pausing = switch (games.status) {
    MyGamesDownloading(:final pausing) => pausing,
    MyGamesReviewing(:final pausing) => pausing,
    _ => false,
  };
  if (games.running) {
    return (
      label: 'Pause',
      tip: 'Stop after the game being looked at; press again to carry on',
      icon: AppIcons.pause,
      run: pausing ? null : games.pause,
    );
  }
  final start = games.savingAccounts ? null : () => unawaited(games.start());
  if (games.queued > 0) {
    return (
      label: 'Resume',
      tip: games.queued == 1
          ? 'Carry on with the 1 game still to look at'
          : 'Carry on with the ${games.queued} games still to look at',
      icon: AppIcons.run,
      run: start,
    );
  }
  return (
    label: 'Get games',
    tip:
        'Get the games you played since the last time and turn your '
        'mistakes in them into puzzles',
    icon: AppIcons.download,
    run: start,
  );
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
      label: 'Add PGN',
    ),
  );
}

/// The set-up's button: filled where it is the thing to do, outlined where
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
