import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/fen.dart';
import '../../chess/pgn/game_text.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/study.dart';
import '../../ui/dialog_content.dart';
import '../../ui/file_names.dart';
import '../../ui/form_dialog.dart';
import '../../ui/segments.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../../workspace/board/board_editor.dart';
import 'new_game_fields.dart';
import 'study_import_source.dart';

/// What the user asked for: a name, where the chapter starts, and which way
/// its board faces; or, in place of those, the [games] typed or pasted in.
typedef NewChapter = ({
  String name,
  Fen root,
  Side? orientation,
  List<ChapterDraft> games,
});

/// What the study a chapter goes into already says about its games.
final class GamesInStudy {
  const GamesInStudy({
    this.mostly = false,
    this.event = '',
    this.player,
    this.sideOf,
  });

  /// Most of its chapters are games, so the next one probably is.
  final bool mostly;

  /// Where the last of them was played.
  final String event;

  /// The study's own player as it spells them; null when it is nobody's.
  final String? player;

  /// The side the study's own player has in a game with these tags; null
  /// when it is nobody's collection, or they are not in that game.
  final Side? Function(List<PgnHeader> tags)? sideOf;
}

/// Asks for a new chapter, or answers null when the user backed out.
///
/// The starting position and the orientation are asked for here because both
/// are written into the chapter as it is created: a chapter set up from a
/// position has no moves to work either of them out from later. `Position`
/// opens the board editor in the dialog, its FEN field the same position as
/// text; `Create` waits until a game could start from it.
///
/// `Game` asks who played, where and when, for a game to be entered on the
/// board, and `PGN`, where there is a [readPgn], takes whole games as text.
/// Both are called by their players, so neither asks for a name.
Future<NewChapter?> showNewChapterDialog(
  BuildContext context, {
  GamesInStudy games = const GamesInStudy(),
  Future<StudyImportRead> Function(String text)? readPgn,
}) => showDialog<NewChapter>(
  context: context,
  builder: (_) => _NewChapterDialog(games: games, readPgn: readPgn),
);

enum _Start { initial, position, game, pgn }

enum _Facing {
  automatic(null),
  white(Side.white),
  black(Side.black);

  const _Facing(this.side);

  /// Null means the chapter takes the side to move in its starting position,
  /// which is what a problem set up by hand wants.
  final Side? side;
}

class _NewChapterDialog extends StatefulWidget {
  const _NewChapterDialog({required this.games, required this.readPgn});

  final GamesInStudy games;
  final Future<StudyImportRead> Function(String text)? readPgn;

  @override
  State<_NewChapterDialog> createState() => _NewChapterDialogState();
}

class _NewChapterDialogState extends State<_NewChapterDialog> {
  final _name = TextEditingController();
  String? _nameProblem;
  var _start = _Start.initial;
  late final _game = NewGameTags(event: widget.games.event);
  final _pgn = TextEditingController();

  /// What was wrong with the game or the PGN, and whether one is being read.
  String? _problem;
  bool _reading = false;
  var _facing = _Facing.automatic;

  /// The position the editor holds, kept while `Initial` is chosen so it
  /// comes back with the editor; null while no game could start from it.
  Fen? _position = Fen.initial;

  /// Where the editor starts: what it last held, so switching away and
  /// back keeps the user's work.
  Fen _edited = Fen.initial;

  /// The form and the editor keep their state — the name field's focus, a
  /// position half set up, the tool in hand — when the window's width
  /// moves the editor from beside the form to under it, or back.
  final _formKey = GlobalKey();
  final _editorKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.games.mostly) _start = _Start.game;
  }

  @override
  void dispose() {
    _name.dispose();
    _game.dispose();
    _pgn.dispose();
    super.dispose();
  }

  void _change(VoidCallback change) {
    if (mounted) setState(change);
  }

  /// The name is what the field holds without the spaces around it, which
  /// is what is checked and what is answered.
  void _create() {
    if (!mounted) return;
    if (_start == _Start.game) return _createGame();
    if (_start == _Start.pgn) return unawaited(_createFromPgn());
    final name = _name.text.trim();
    final problem = chapterNameProblem(name);
    if (problem != null) return _change(() => _nameProblem = problem);
    final root = _start == _Start.initial ? Fen.initial : _position;
    if (root == null) return;
    Navigator.of(context).pop<NewChapter>((
      name: name,
      root: root,
      orientation: _facing.side,
      games: const [],
    ));
  }

  void _answer(List<ChapterDraft> games) =>
      Navigator.of(context).pop<NewChapter>((
        name: '',
        root: Fen.initial,
        orientation: null,
        games: games,
      ));

  void _createGame() {
    if (_game.problem case final problem?) {
      return _change(() => _problem = problem);
    }
    final theirs = widget.games.sideOf?.call(_game.tags);
    // `Andrew Bernal` is who the study has as `Bernal, Andrew`: one spelling
    // keeps the games one player's.
    if (widget.games.player case final player? when theirs != null) {
      (theirs == Side.white ? _game.white : _game.black).text = player;
    }
    _answer([
      ChapterDraft(
        name: _game.name,
        orientation: _facing.side ?? theirs ?? Side.white,
        moves: const GameTree(rootFen: Fen.initial),
        tags: _game.tags,
        result: _game.result,
      ),
    ]);
  }

  Future<void> _createFromPgn() async {
    final read = widget.readPgn;
    if (read == null || _reading || _pgn.text.trim().isEmpty) return;
    _change(() {
      _reading = true;
      _problem = null;
    });
    final data = await read(_pgn.text);
    if (!mounted) return;
    setState(() => _reading = false);
    switch (data) {
      case StudyImportProblem(:final message):
        setState(() => _problem = message);
      case StudyImportData(complete: false):
        setState(
          () => _problem =
              'Part of this PGN could not be read. Correct it, or keep it as '
              'it is in a new study with File ▸ Import chapters.',
        );
      case StudyImportData():
        _answer(importedChapters(data, sideOf: widget.games.sideOf));
    }
  }

  Widget _pgnField() => TextField(
    controller: _pgn,
    autofocus: true,
    enabled: !_reading,
    minLines: 6,
    maxLines: 12,
    decoration: const InputDecoration(labelText: 'PGN of one or more games'),
    onChanged: (_) => _change(() => _problem = null),
  );

  Widget _nameField() => TextField(
    controller: _name,
    autofocus: true,
    decoration: InputDecoration(
      labelText: 'Chapter name',
      errorText: _nameProblem,
    ),
    onChanged: (_) {
      if (_nameProblem != null) _change(() => _nameProblem = null);
    },
    onSubmitted: (_) => _create(),
  );

  /// The name, the start and the orientation, in the width of a name
  /// dialog.
  Widget _form(BuildContext context) {
    final label = Theme.of(context).textTheme.labelSmall;
    return DialogContent(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Start from', style: label),
          const SizedBox(height: Space.xs),
          Segments<_Start>(
            segments: [
              const ButtonSegment(
                value: _Start.initial,
                label: Text('Initial'),
              ),
              const ButtonSegment(
                value: _Start.position,
                label: Text('Position'),
              ),
              const ButtonSegment(value: _Start.game, label: Text('Game')),
              if (widget.readPgn != null)
                const ButtonSegment(value: _Start.pgn, label: Text('PGN')),
            ],
            selected: _start,
            onChanged: _reading
                ? null
                : (chosen) => _change(() {
                    _start = chosen;
                    _problem = null;
                  }),
          ),
          const SizedBox(height: Space.l),
          switch (_start) {
            _Start.initial || _Start.position => _nameField(),
            _Start.game => NewGameFields(
              _game,
              onChanged: () => _change(() => _problem = null),
            ),
            _Start.pgn => _pgnField(),
          },
          if (_start != _Start.pgn) ..._facingChoice(label),
        ],
      ),
    );
  }

  List<Widget> _facingChoice(TextStyle? label) => [
    const SizedBox(height: Space.l),
    Text('Orientation', style: label),
    const SizedBox(height: Space.xs),
    Segments<_Facing>(
      segments: const [
        ButtonSegment(value: _Facing.automatic, label: Text('Automatic')),
        ButtonSegment(value: _Facing.white, label: Text('White')),
        ButtonSegment(value: _Facing.black, label: Text('Black')),
      ],
      selected: _facing,
      onChanged: (chosen) => _change(() => _facing = chosen),
    ),
  ];

  /// `Position` opens the editor beside the form, where the window has the
  /// width for both, and under it where it has not.
  @override
  Widget build(BuildContext context) {
    final editing = _start == _Start.position;
    final editor = BoardEditor(
      key: _editorKey,
      initial: _edited,
      onChanged: (fen) => _change(() {
        _position = fen;
        if (fen != null) _edited = fen;
      }),
    );
    final beside =
        MediaQuery.sizeOf(context).width >=
        dialogNarrow * textScaleOf(context) +
            Space.xl +
            BoardEditor.widthIn(context) +
            dialogRoom;
    return FormDialog(
      title: 'New chapter',
      // The editor has its own width; what was wrong wraps in the form's.
      width: editing ? null : dialogNarrow,
      confirm: 'Create',
      busy: _reading,
      canFail: _start == _Start.game || _start == _Start.pgn,
      problem: _problem,
      onConfirm:
          (editing && _position == null) ||
              (_start == _Start.pgn && _pgn.text.trim().isEmpty)
          ? null
          : _create,
      body: DialogFields(
        child: !editing
            ? _form(context)
            : beside
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _form(context),
                  const SizedBox(width: Space.xl),
                  editor,
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _form(context),
                  const SizedBox(height: Space.l),
                  editor,
                ],
              ),
      ),
    );
  }
}
