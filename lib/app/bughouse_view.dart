import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../chess/bughouse/bpgn_moves.dart' show BpgnGames;
import '../diagnostics/log.dart';
import '../features/bughouse/bughouse_screen.dart';
import '../storage/pgn_file_import.dart';
import '../storage/pgn_file_picker.dart';
import '../ui/app_action.dart';
import '../ui/app_keys.dart';
import '../workspace/workspace.dart';
import '../workspace/workspace_tabs.dart';
import 'mode.dart';
import 'mode_view.dart';
import 'window_input.dart';

/// The Bughouse mode: its own screen, one board or two and what Hivemind
/// makes of them, with nothing of the workspace but the window around it.
/// The engine searches only while it is on screen.
final class BughouseView extends ModeView {
  BughouseView(Workspace workspace, this._labs, this._input)
    : super(workspace, readingTabs());

  final LabModes _labs;
  final WindowInput _input;

  @override
  Widget list(Widget toggle) => const SizedBox.shrink();

  @override
  Widget screen(Map<ShortcutActivator, VoidCallback> windowKeys) =>
      BughouseScreen(
        lab: _labs.lab,
        engine: _labs.engine,
        windowKeys: windowKeys,
      );

  @override
  Listenable get changes => Listenable.merge([_labs.lab, _labs.engine]);

  @override
  void entered() {
    // Stockfish would follow a board nobody sees, on the cores Hivemind
    // is using.
    workspace.analysis.pause(this, _pauseReason);
    _labs.engine.open();
  }

  @override
  void left() {
    _labs.engine.close();
    workspace.analysis.resume(this);
  }

  static const _pauseReason = 'Paused while Bughouse is open';

  @override
  bool get onPage => true;

  @override
  List<TopMenu> get menus => const [TopMenu.file, TopMenu.board, TopMenu.view];

  /// The engine has its switch on the page.
  @override
  List<AppAction> actions(ModeMenu menu) {
    final lab = _labs.lab;
    return [
      AppAction('New game', lab.newGame, menu: TopMenu.file),
      AppAction('Open BPGN…', () => unawaited(_open()), menu: TopMenu.file),
      AppAction(
        lab.single ? 'Flip board' : 'Flip boards',
        lab.flip,
        shortcut: AppKey.flipBoards.label,
        menu: TopMenu.board,
      ),
      AppAction(
        'Play best move',
        _labs.engine.rowsOn(lab.focus).isEmpty
            ? null
            : () => _labs.engine.playBest(lab.focus),
        menu: TopMenu.board,
      ),
      AppAction(
        'Paste FEN or dual FEN',
        () => unawaited(_paste(lab.loadDualFen)),
        menu: TopMenu.board,
      ),
      AppAction(
        'Paste moves',
        () => unawaited(_paste(lab.pasteMoves)),
        menu: TopMenu.board,
      ),
      AppAction(
        'Copy dual FEN',
        () => unawaited(
          Clipboard.setData(ClipboardData(text: lab.position.lichessDualFen)),
        ),
        menu: TopMenu.board,
      ),
      AppAction(
        'Copy moves',
        lab.line.isEmpty
            ? null
            : () => unawaited(
                Clipboard.setData(ClipboardData(text: lab.movesText)),
              ),
        menu: TopMenu.board,
      ),
    ];
  }

  /// The desktop's file dialog, then the chosen file's moves on the boards,
  /// as Paste moves would put them. The file is read where it is and not
  /// kept; its games are found off the UI isolate. A file opened, or moves
  /// pasted, while an earlier file was still being read is what is shown.
  /// A read that fails outside its answers, finding the games off the UI
  /// isolate among them, is logged and said as a file that could not be
  /// read; the boards stay as they are.
  Future<void> _open() async {
    final path = await _labs.picker.pickPgn(extensions: bpgnExtensions);
    if (path == null) return;
    final opening = ++_opening;
    final revision = _labs.lab.gameRevision;
    bool current() => _current(opening) && _labs.lab.gameRevision == revision;
    final name = p.basename(path);
    try {
      switch (await _labs.files.read(path)) {
        case PickedText(:final text):
          if (!current()) return;
          final games = await BpgnGames.index(text);
          if (current()) _labs.lab.openGames(games, file: name);
        case PickedUnread():
          if (current()) _labs.lab.fileUnread(name);
      }
    } on Object catch (error) {
      log.w('open the bughouse file $path', error);
      if (current()) _labs.lab.fileUnread(name);
    }
  }

  /// Counts the files opened and the pastes, so only the latest is shown.
  int _opening = 0;

  bool _current(int opening) => opening == _opening && !_labs.disposed;

  Future<void> _paste(void Function(String text) into) async {
    final opening = ++_opening;
    final text = await _input.clipboard();
    if (!_current(opening) || text == null || text.trim().isEmpty) return;
    into(text);
  }
}
