import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/pgn/chapter_heading.dart';
import '../../ui/file_names.dart';
import '../../ui/form_dialog.dart';
import '../../ui/theme.dart';
import 'chapter_start.dart';

/// What the user asked for: a name, and the moves the chapter starts after,
/// empty for a chapter that starts at the start.
typedef NewChapter = ({String name, List<String> rootMoves});

/// Asks for a new chapter, or answers null when the user backed out.
///
/// It starts at the first of [starts] unless told otherwise, which is how a
/// chapter for the King's Gambit is made: play 1. e4 e5 2. f4 and ask for one.
/// [inside] is what the chapter it goes into starts after; the name then
/// starts as the moves after those, `4. d4`, until another is typed, and a name
/// typed that is such moves starts it there.
Future<NewChapter?> showNewChapterDialog(
  BuildContext context, {
  String title = 'New chapter',
  required List<StartChoice> starts,
  List<String>? inside,
  Side side = Side.white,
}) => showDialog<NewChapter>(
  context: context,
  builder: (context) => _NewChapterDialog(
    title: title,
    starts: starts,
    inside: inside,
    side: side,
  ),
);

/// Asks where a chapter that is there already starts; null when the user
/// backed out. [refusal] says why it cannot start after some moves.
Future<List<String>?> showStartDialog(
  BuildContext context, {
  required List<String> moves,
  required List<StartChoice> starts,
  required Side side,
  required String? Function(List<String> moves) refusal,
}) => showDialog<List<String>>(
  context: context,
  builder: (context) =>
      _StartDialog(moves: moves, starts: starts, side: side, refusal: refusal),
);

class _NewChapterDialog extends StatefulWidget {
  const _NewChapterDialog({
    required this.title,
    required this.starts,
    required this.inside,
    required this.side,
  });

  final String title;
  final List<StartChoice> starts;
  final List<String>? inside;
  final Side side;

  @override
  State<_NewChapterDialog> createState() => _NewChapterDialogState();
}

class _NewChapterDialogState extends State<_NewChapterDialog> {
  List<String>? _moves;
  late final _name = TextEditingController(text: _named);

  /// Whether the name is the user's own, so that another start leaves it, and
  /// whether the start is, so that a name does.
  bool _typed = false;
  bool _placed = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _moves = widget.starts.first.moves;
  }

  /// What a chapter in another is called until the user says.
  String get _named => switch ((widget.inside, _moves)) {
    (final inside?, final moves?) => chapterNameFrom(inside, moves),
    _ => '',
  };

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _start(List<String>? moves) {
    if (!mounted) return;
    setState(() {
      _moves = moves;
      _placed = true;
      if (!_typed && moves != null) _name.text = _named;
    });
  }

  void _rename(String name) {
    if (!mounted) return;
    final inside = widget.inside;
    setState(() {
      _typed = true;
      _problem = null;
      if (inside == null || _placed) return;
      final read = readMoves([...inside, name].join(' '));
      _moves = read.stuckAt == null && read.sans.length > inside.length
          ? read.sans
          : widget.starts.first.moves;
    });
  }

  void _submit() {
    final name = _name.text.trim();
    final problem = nameProblem(name);
    if (problem != null) return setState(() => _problem = problem);
    final moves = _moves;
    if (moves == null) return;
    Navigator.of(context).pop((name: name, rootMoves: moves));
  }

  @override
  Widget build(BuildContext context) => FormDialog(
    title: widget.title,
    confirm: 'Create',
    width: dialogMedium,
    onConfirm: _moves == null ? null : _submit,
    body: SingleChildScrollView(
      // Room for the label over the first field's edge.
      padding: const EdgeInsets.only(top: Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Chapter name',
              errorText: _problem,
            ),
            onChanged: _rename,
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: Space.l),
          ChapterStart(
            moves: _moves ?? widget.starts.first.moves,
            choices: widget.starts,
            side: widget.side,
            onChanged: _start,
          ),
        ],
      ),
    ),
  );
}

/// What a chapter that starts after [moves] is called in one that starts after
/// [inside]: the moves between, `4. d4`, or the last of them where there are
/// many. Empty for the same place.
String chapterNameFrom(List<String> inside, List<String> moves) {
  final between = moves.length - inside.length;
  return between >= 0 && between <= 4
      ? spacedNumbers(movesPast(inside, moves))
      : lastMove(moves);
}

class _StartDialog extends StatefulWidget {
  const _StartDialog({
    required this.moves,
    required this.starts,
    required this.side,
    required this.refusal,
  });

  final List<String> moves;
  final List<StartChoice> starts;
  final Side side;
  final String? Function(List<String> moves) refusal;

  @override
  State<_StartDialog> createState() => _StartDialogState();
}

class _StartDialogState extends State<_StartDialog> {
  List<String>? _moves;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _moves = widget.moves;
  }

  void _submit() {
    final moves = _moves;
    if (moves == null) return;
    final problem = widget.refusal(moves);
    if (problem != null) return setState(() => _problem = problem);
    Navigator.of(context).pop(moves);
  }

  @override
  Widget build(BuildContext context) => FormDialog(
    title: 'Starting position',
    confirm: 'Start here',
    width: dialogMedium,
    canFail: true,
    problem: _problem,
    onConfirm: _moves == null ? null : _submit,
    body: SingleChildScrollView(
      padding: const EdgeInsets.only(top: Space.s),
      child: ChapterStart(
        moves: widget.moves,
        choices: widget.starts,
        side: widget.side,
        labelled: false,
        onChanged: (moves) {
          if (!mounted) return;
          setState(() {
            _moves = moves;
            _problem = null;
          });
        },
      ),
    ),
  );
}
