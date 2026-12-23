import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/request_result.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' show Opened;
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/document/document_projection.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_agreement.dart';
import '../support/gen/edit_gen.dart' show nodePaths;
import '../support/props.dart';
import '../support/scripted_store.dart';
import '../support/window_fixture.dart';

/// The laws of the document tabs over one course file and another: wherever
/// the user goes and however they come back, the tab, the chapter shown and
/// what is trained are the same chapter, the file has one set of unsaved
/// changes, and only an edit, an undo or a redo changes a word of it. Undo and
/// redo of a held edit show the chapter it was made in; a chapter asked for
/// comes up, or what was up stays, never another one. A note the document
/// would not take is on the move it was typed for, and on no other, until it
/// takes one there. Turning the card of Repertoires to Train and back is none
/// of these: it leaves the document as it is.
void main() {
  forAllAsync(
    'a file is one document whichever of its tabs is up',
    _cases,
    (steps) => _Run(steps).run().timeout(const Duration(seconds: 30)),
    runs: 120,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

enum _Do {
  chapter(6),
  other(4),
  game(2),
  tab(7),
  close(1),
  board(1),
  back(3),
  forward(2),
  turn(4),
  mode(3),
  play(4),
  comment(3),
  refused(3),
  deleteLine(6),
  undo(6),
  redo(4),
  read(4),
  edit(1),
  keep(2),
  discard(1);

  const _Do(this.weight);
  final int weight;
}

typedef _Step = (_Do what, int n);
typedef _Place = ({ChapterRef source, int? game});

final _whats = frequency([
  for (final what in _Do.values) (what.weight, Generator((_) => what)),
]);

final Generator<List<_Step>> _cases = Generator(
  (r) => [
    for (var i = r.between(2, 22); i > 0; i--)
      (_whats.sample(r), r.nextInt(1 << 12)),
  ],
  shrinker: (steps) sync* {
    for (var size = steps.length ~/ 2; size > 0; size ~/= 2) {
      for (var at = 0; at + size <= steps.length; at += size) {
        yield [...steps.take(at), ...steps.skip(at + size)];
      }
    }
    for (final (at, (what, n)) in steps.indexed) {
      if (n > 0) yield [...steps]..[at] = (what, n ~/ 2);
    }
  },
);

const _path = '/repertoires/Course/Course.pgn';
const _course = '''
// Color: White

[Event "Ruy"]
[ChapterName "Open games"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 *

[Event "Italian"]
[ChapterName "Open games"]

1. e4 e5 2. Nf3 Nc6 3. Bc4 *

[Event "Alapin"]
[ChapterName "Sicilian"]

1. e4 c5 2. c3 *

[Event "Notes"]

1. d4 d5 *
''';
final _chapters = [
  for (final section in ['Open games', 'Sicilian', null])
    ChapterRef.at(_path, section: section),
];

final class _Run {
  _Run(this.steps);

  final List<_Step> steps;
  final w = WindowFixture();

  /// The course as the user last saw it, and as its file has it.
  String words = _course;
  String onDisk = _course;
  bool held = false;

  /// Where each edit still held was made and what it left up, and the same
  /// of the ones taken back, the last one last.
  final _made = <({_Place from, _Place to})>[];
  final _unmade = <({_Place from, _Place to})>[];

  /// The notes no document took, by the move each was typed for.
  final _refused = <Object, String>{};

  Object _moveAt(NodePath at) {
    final session = w.session;
    final chapter = session.chapter!;
    return (
      session.source ?? session.analysisPage,
      session.game == null
          ? null
          : tagValue(chapter.treeGames.single.tags, 'Event'),
      [for (final move in session.tree!.lineTo(at)) move.san].join(' '),
    );
  }

  _Place get _place => (source: w.session.source!, game: w.session.game);

  bool get up => w.session.source?.path == _path;
  String get shown => writeChapter(fileOf(w.session.shown!));

  Future<void> run() async {
    w.store.documents[ChapterRef.at(_path)] = Opened(
      _course,
      scriptedRevision(_course),
    );
    try {
      await w.requests.open(_chapters.first);
      w.session.holdsEdits = true;
      for (final (index, step) in steps.indexed) {
        try {
          await _step(step);
          await pumpEventQueue();
          _laws();
        } on TestFailure catch (failure) {
          throw TestFailure('after step $index, $step:\n${failure.message}');
        }
      }
    } finally {
      w.dispose();
    }
  }

  void _laws() {
    final session = w.session;
    final tabs = w.requests.documents.tabs;
    expectDocumentAgrees(session);
    expect(tabs.selected, session.source ?? session.analysisPage);
    if (session.source case final source?) {
      expect(tabs.tabOf(source).title, endsWith('· ${source.name}'));
    }
    for (final at in [const NodePath.root(), ...nodePaths(session.tree!)]) {
      expect(
        session.refusedNoteAt(at)?.text,
        _refused[_moveAt(at)],
        reason: 'the note refused at $at',
      );
    }
    if (up) {
      expect(shown, words, reason: 'what the user last saw of the file');
      expect(session.hasHeldEdits, held);
    } else {
      expect(session.access.unsavedIn(_path) != null, held);
    }
    final Opened(:text) = w.store.documents[ChapterRef.at(_path)]! as Opened;
    expect(text, held ? onDisk : words, reason: 'the file');
    onDisk = text;
  }

  /// Runs [change], after which the file is as it is shown.
  Future<void> _changes(Future<void> Function() change) async {
    if (!up) return;
    await change();
    await pumpEventQueue();
    if (!up) return;
    words = shown;
    held = w.session.hasHeldEdits;
    if (!held) _made.clear();
  }

  /// [edit]s the file, noting where when it is held.
  Future<void> _edits(void Function() edit) => _changes(() async {
    final before = w.session.retainedDraft?.held.current;
    final from = _place;
    edit();
    final after = w.session.retainedDraft?.held.current;
    if (after == null || after == before) return;
    _made.add((from: from, to: _place));
    _unmade.clear();
  });

  Future<void> _steps({required bool undo}) => _changes(() async {
    final session = w.session;
    final could = undo ? session.canUndo : session.canRedo;
    final saved = undo
        ? !session.hasHeldEdits
        : !session.hasHeldEdits && w.saver.canRedo;
    final from = _place;
    final result = await (undo ? session.undo() : session.redo());
    expect(result is Restored, could);
    if (!could || saved) return;
    final step = (undo ? _made : _unmade).removeLast();
    (undo ? _unmade : _made).add(step);
    final place = undo ? step.from : step.to;
    // One game at a time, the board goes on showing games.
    if (from.game == null && place.game == null) {
      expect(_place, place, reason: 'where the edit was made');
    }
  });

  /// Asks for [wanted]: it comes up, or what was up stays.
  Future<void> _asks(Object wanted, Future<void> Function() ask) async {
    final before = w.session.source ?? w.session.analysisPage;
    await ask();
    await pumpEventQueue();
    expect(
      w.session.source ?? w.session.analysisPage,
      anyOf(wanted, before),
      reason: 'what was asked for',
    );
  }

  Future<void> _step(_Step step) async {
    final (what, n) = step;
    final session = w.session;
    final documents = w.requests.documents;
    final tree = session.tree!;
    final paths = [const NodePath.root(), ...nodePaths(tree)];
    switch (what) {
      case _Do.chapter:
        final chapter = _chapters[n % _chapters.length];
        await _asks(chapter, () => w.requests.open(chapter));
      case _Do.other:
        await w.requests.open(n.isEven ? kidMain : benkoMain);
      case _Do.game:
        await w.requests.open(ChapterRef.at(_path), game: n % 4);
      case _Do.tab:
        final tabs = documents.tabs.tabs;
        final id = tabs[n % tabs.length].id;
        await _asks(id, () => documents.select(id));
      case _Do.close:
        final tabs = documents.tabs.tabs;
        final id = tabs[n % tabs.length].id;
        // The tab holding unsaved changes asks first, which is not tried.
        if (!held) await documents.close(id);
      case _Do.board:
        await w.requests.analysis.newEmptyAnalysis();
      case _Do.back || _Do.forward:
        final requests = w.requests;
        final to = what == _Do.back ? requests.backTo : requests.forwardTo;
        final went = await (what == _Do.back
            ? requests.back()
            : requests.forward());
        if (to != null && went is RequestDone) {
          expect(requests.training, to.training, reason: 'the side it was on');
        }
      case _Do.turn:
        final before = (documents.tabs.selected, session.cursor.value);
        final back = w.requests.backTo;
        w.requests.train(!w.requests.training);
        await pumpEventQueue();
        expect((documents.tabs.selected, session.cursor.value), before);
        expect(w.requests.backTo, same(back), reason: 'no step for Back');
      case _Do.mode:
        w.requests.switchTo(n.isEven ? Mode.repertoires : Mode.study);
      case _Do.play:
        await _edits(() {
          session.cursor.goTo(paths[n % paths.length]);
          final position = positionOf(session.cursor.fen);
          if (position == null) return;
          final moves = legalMovesOf(position);
          if (moves.isNotEmpty) session.playMove(moves[n % moves.length].uci);
        });
      case _Do.comment:
        final at = paths[n % paths.length];
        final move = _moveAt(at);
        await _edits(() {
          if (session.setComment(at, 'Note $n')) _refused.remove(move);
        });
      case _Do.refused:
        final at = paths[n % paths.length];
        final move = _moveAt(at);
        expect(session.setComment(at, 'a } $n'), isFalse);
        _refused[move] = 'a } $n';
      case _Do.deleteLine:
        await _edits(() {
          final lines = session.chapter!.lines.length;
          if (lines > 0 && session.game == null) deleteLine(session, n % lines);
        });
      case _Do.undo || _Do.redo:
        await _steps(undo: what == _Do.undo);
      case _Do.read || _Do.edit:
        await _changes(() async {
          if (what == _Do.edit) session.keepHeld();
          session.holdsEdits = what == _Do.read;
        });
      case _Do.keep:
        await _changes(() async => session.keepHeld());
      case _Do.discard:
        await _changes(() async => session.discardHeld());
    }
  }
}
