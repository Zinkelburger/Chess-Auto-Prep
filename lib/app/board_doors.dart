import 'dart:async';

import 'package:flutter/material.dart';

import '../chess/lichess_game_link.dart';
import '../chess/pgn/analysis_board.dart' show analysisBoard;
import '../chess/pgn/tree_edit.dart' show pathOfSans;
import '../features/library/library.dart';
import '../storage/chapter_files.dart';
import '../storage/finds_store.dart';
import '../ui/app_action.dart';
import '../ui/app_keys.dart';
import '../ui/choice_dialog.dart';
import '../ui/name_dialog.dart';
import '../workspace/board/board_editor.dart';
import '../workspace/document/study_drafts.dart';
import '../workspace/workspace.dart';
import 'mode.dart';
import 'workspace_requests.dart';

/// The ways a position comes onto an analysis board from outside a file:
/// the clipboard and the board editor. While the Analysis tab is up they
/// fill that tab's scratch game and leave the file beside it alone;
/// otherwise each is a new analysis board ([WorkspaceRequests.paste]). A
/// find from the Positions comes the same way, unless the open chapter
/// already plays its line ([openFind]).
final class BoardDoors {
  BoardDoors({
    required this.requests,
    required this.workspace,
    required this.inspecting,
  });

  final WorkspaceRequests requests;
  final Workspace workspace;

  /// Whether the Analysis tab is the board on screen.
  final bool Function() inspecting;

  /// Ctrl+V, or Actions ▸ Paste FEN for [positionOnly].
  Future<void> paste({bool positionOnly = false}) async {
    final inspection = workspace.inspection;
    if (inspection == null || !inspecting()) {
      await (positionOnly
          ? requests.analysis.pasteFen()
          : requests.analysis.paste());
      return;
    }
    final session = workspace.session;
    final source = session.source ?? session.analysisPage;
    final game = session.game;
    bool left() =>
        !inspecting() ||
        source != (session.source ?? session.analysisPage) ||
        game != session.game;
    final text = await requests.input.clipboard() ?? '';
    if (left()) return;
    final link = positionOnly ? null : LichessGameLink.of(text);
    if (link == null) {
      requests.say(await inspection.paste(text, positionOnly: positionOnly));
      return;
    }
    final linked = await requests.analysis.linkedGame(link);
    if (linked == null || left()) return;
    requests.say(await inspection.paste(linked, link: link));
  }

  /// [screen], a mode's own, with Ctrl+V answered there too — it says why
  /// such a mode cannot take what the clipboard holds, or takes it to the
  /// Repertoires — unless a text field has the caret, whose paste it is then.
  Widget? onScreen(Widget? screen) => screen == null
      ? null
      : Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (_, event) {
            if (_typing || !AppKey.paste.accepts(event)) {
              return KeyEventResult.ignored;
            }
            unawaited(paste());
            return KeyEventResult.handled;
          },
          child: screen,
        );

  static bool get _typing =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;

  /// The board editor on the position on the board, seen as it is seen;
  /// the position set up comes back as an analysis board, the same way up.
  Future<void> setUp(BuildContext context) async {
    final inspection = workspace.inspection;
    final inspected = inspection != null && inspecting();
    final session = inspected ? inspection.session : workspace.session;
    final side = session.orientation;
    final fen = await showBoardEditor(
      context,
      initial: session.cursor.boardFen,
      orientation: side,
    );
    if (fen == null) return;
    if (inspected && inspecting()) {
      return inspection.put(analysisBoard(side: side, root: fen));
    }
    await requests.analysis.openPosition(fen, side: side);
  }

  /// A find's position in the open chapter when the chapter plays its line
  /// that far, else its line on an analysis board at its position. [before]
  /// stops a move earlier, where the move the find is about is to be played.
  void openFind(KeptFind kept, {bool before = false}) {
    final ply = before ? kept.find.keyPly : kept.find.ply;
    workspace.finds.select(kept.id);
    final session = workspace.session;
    final tree = session.tree;
    if (!inspecting() &&
        session.source != null &&
        tree != null &&
        tree.rootFen.position == kept.rootFen.position) {
      final path = pathOfSans(tree, kept.find.sans.take(ply).toList());
      if (path != null) {
        session.cursor.goTo(path);
        return;
      }
    }
    unawaited(
      requests.analysis.openLine(
        root: kept.rootFen,
        sans: kept.find.sans,
        ply: ply,
        side: kept.side,
      ),
    );
  }

  /// Paste and Set up, for the Actions menu. [paste] is false where Ctrl+V
  /// makes a repertoire of a PGN: the entry is then the FEN-only paste.
  List<AppAction> entries(BuildContext context, {bool paste = true}) => [
    paste
        ? AppAction(
            AppKey.paste.action,
            () => unawaited(this.paste()),
            shortcut: AppKey.paste.label,
            group: 'Board',
          )
        : AppAction(
            'Paste FEN',
            () => unawaited(this.paste(positionOnly: true)),
            group: 'Board',
          ),
    AppAction(
      'Edit position…',
      () => unawaited(setUp(context)),
      group: 'Board',
    ),
  ];
}

/// The analysis board's doors in the Actions menu: back to it, a new one
/// from the position on the board, the clipboard and the board editor, and
/// — while it is up — the two ways to keep it. Each way to keep it asks two
/// questions, one dialog each: where, then what to call it.
List<AppAction> boardActions(
  BuildContext context, {
  required BoardDoors doors,
  required Library library,
  required VoidCallback? onAnalyze,
}) {
  final requests = doors.requests;
  final session = doors.workspace.session;
  final scratch = session.isScratch;
  final inLibrary = requests.mode == Mode.repertoires;
  return [
    if (onAnalyze != null)
      AppAction(
        AppKey.analysisBoard.action,
        onAnalyze,
        shortcut: AppKey.analysisBoard.label,
        group: 'Board',
      ),
    // In Repertoires Ctrl+V makes a repertoire of a PGN, which the file entry offers; the board takes a FEN.
    ...doors.entries(context, paste: scratch || !inLibrary),
    if (scratch && requests.mode == Mode.repertoires)
      AppAction(
        'Save to repertoire…',
        () => unawaited(saveBoardToRepertoire(context, doors, library)),
        group: 'Document',
      ),
    if (scratch && requests.mode == Mode.study)
      AppAction(
        'Add game to study…',
        () => unawaited(requests.studies.add([?gameDraft(session)])),
        group: 'Document',
      ),
  ];
}

/// Saves the analysis board as a chapter of a repertoire the user picks or
/// names, and opens it at the move the board was on.
Future<void> saveBoardToRepertoire(
  BuildContext context,
  BoardDoors doors,
  Library library,
) async {
  final session = doors.workspace.session;
  if (!session.isScratch) return;
  final board = session.snapshot();
  final at = session.cursor.value;
  final line = [
    if (board != null)
      for (final move in board.tree.lineTo(at)) move.san,
  ];
  final into = await showChoiceDialog<_SaveInto>(
    context,
    title: 'Save to repertoire',
    // A new repertoire first: the one choice there always is.
    options: [
      const _NewRepertoire(),
      for (final folder in library.repertoires) _Existing(folder),
    ],
    label: (target) => switch (target) {
      _NewRepertoire(name: null) => 'New repertoire…',
      _NewRepertoire(:final name?) => 'New repertoire “$name”',
      _Existing(:final folder) => folder.name,
    },
    hint: 'Type a repertoire',
    empty: 'No repertoire by that name',
    // A name no repertoire has is a new repertoire by that name.
    typed: _NewRepertoire.new,
  );
  if (into == null || !context.mounted) return;
  final name = await switch (into) {
    _NewRepertoire(:final name?) => Future.value(name),
    _NewRepertoire() => showNameDialog(
      context,
      title: 'Create repertoire',
      label: 'Repertoire name',
      confirm: 'Create',
    ),
    _Existing(:final folder) => _chapterName(context, folder.name),
  };
  if (name == null || !context.mounted) return;
  final requests = doors.requests;
  if (!session.isScratch || !identical(board, session.chapter)) {
    requests.say('Could not save to repertoire because the board changed.');
    return;
  }
  final saved = await switch (into) {
    _NewRepertoire() => requests.analysis.saveBoardAsRepertoire(name),
    _Existing(:final folder) => requests.analysis.saveBoardToRepertoire(
      folder,
      name,
    ),
  };
  // The chapter opens at its start; the board was somewhere in it.
  final tree = session.tree;
  if (saved is! RequestDone || session.isScratch || tree == null) return;
  final now = [for (final move in tree.lineTo(at)) move.san];
  if (now.length == line.length &&
      Iterable<int>.generate(line.length).every((i) => now[i] == line[i])) {
    session.cursor.goTo(at);
  }
}

/// Where the analysis board is saved: a repertoire there is, or a new one.
sealed class _SaveInto {
  const _SaveInto();
}

final class _NewRepertoire extends _SaveInto {
  const _NewRepertoire([this.name]);

  /// What it is to be called, when typed into the list; else asked for.
  final String? name;
}

final class _Existing extends _SaveInto {
  const _Existing(this.folder);

  final RepertoireFolder folder;
}

Future<String?> _chapterName(BuildContext context, String into) =>
    showNameDialog(
      context,
      title: 'New chapter in $into',
      label: 'Chapter name',
      confirm: 'Save',
    );
