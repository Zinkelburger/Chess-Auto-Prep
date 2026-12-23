import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' show Opened;
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:chess_auto_prep/workspace/reading/comment_field.dart';
import 'package:chess_auto_prep/workspace/reading/edit_strip.dart';
import 'package:chess_auto_prep/workspace/reading/edit_switch.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:chess_auto_prep/workspace/workspace_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/gen/edit_gen.dart' show nodePaths;
import '../support/props.dart';
import '../support/scripted_store.dart';
import '../support/window_fixture.dart';

/// The law of the board: an edit made by hand only ever changes the move the
/// board shows. Whatever has the board in the document's place — a lesson, the
/// explorer Book's free board, the Analysis tab — the document behind it takes
/// none, undo and redo included, and under a lesson its cursor stays put. On
/// Train nothing a hand does changes the document, lesson or not, and the card
/// turned to either side of it keeps the document as it was.
void main() {
  const name = 'an edit by hand only ever changes the move the board shows';
  testWidgets(
    name,
    (tester) => checkProperty(
      name,
      _cases,
      (steps) => _Run(tester, steps).run(),
      runs: 8,
    ),
    timeout: const Timeout(Duration(minutes: 60)),
  );
}

enum _Do {
  learn(6),
  leave(3),
  answer(3),
  book(4),
  bookMove(4),
  unwatch(1),
  analysis(3),
  moves(3),
  mode(2),
  goTo(4),
  turn(7),
  // What a hand does.
  key(6),
  undo(4),
  redo(3),
  glyph(7),
  note(5),
  draw(4);

  const _Do(this.weight);
  final int weight;

  bool get byHand => index >= key.index;
}

typedef _Step = (_Do what, int n);

final _whats = frequency([
  for (final what in _Do.values) (what.weight, Generator((_) => what)),
]);

final Generator<List<_Step>> _cases = Generator(
  (r) => [
    for (var i = r.between(6, 24); i > 0; i--)
      (_whats.sample(r), r.nextInt(1 << 12)),
  ],
  shrinker: (steps) sync* {
    for (var size = steps.length ~/ 2; size > 0; size ~/= 2) {
      for (var at = 0; at + size <= steps.length; at += size) {
        yield [...steps.take(at), ...steps.skip(at + size)];
      }
    }
  },
);

const _file = '''
// Color: White

[Event "King's pawn"]

1. e4 {Best} e5 (1... c5 2. Nf3) 2. Nf3 Nc6 *

[Event "Queen's pawn"]

1. d4 {The other one} d5 2. c4 *
''';

final class _Run {
  _Run(this.tester, this.steps);

  final WidgetTester tester;
  final List<_Step> steps;
  final w = WindowFixture();

  /// The positions a note was typed at: it is written to its move once the
  /// field is left, by whatever comes next.
  final _typedAt = <Fen>{};

  WorkspaceView get _view => tester.widget(find.byType(WorkspaceView));
  Fen get _onBoard => tester.widget<BoardView>(find.byType(BoardView)).fen;
  String get _saved => switch (w.store.documents[kidMain]) {
    Opened(:final text) => text,
    _ => '',
  };

  Future<void> run() async {
    w.store.documents[kidMain] = Opened(_file, scriptedRevision(_file));
    try {
      await w.pumpShell(tester);
      await w.requests.open(kidMain);
      await tester.pumpAndSettle();
      for (final (index, step) in steps.indexed) {
        try {
          await _law(step);
        } on TestFailure catch (failure) {
          throw TestFailure('after step $index, $step:\n${failure.message}');
        }
      }
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      w.dispose();
      await tester.pump(const Duration(seconds: 5));
    }
  }

  Future<void> _law(_Step step) async {
    final session = w.session;
    final hold = session.boardHold;
    final lesson = w.lineTrainer.lesson;
    final before = session.chapter!;
    final saved = _saved;
    final cursor = session.cursor.value;
    final shown = _onBoard;
    final strip = tester.getSize(find.byType(EditStrip)).height;
    final quiet = session.refusedEdit == null;
    final training = w.requests.training;
    await _step(step);
    await tester.pumpAndSettle();
    await w.saver.flush();

    if (hold != BoardHold.none) {
      expect(
        writeChapter(session.chapter!),
        writeChapter(before),
        reason: 'the document behind the board',
      );
      final keeping = step.$1 == _Do.turn;
      if (!keeping) expect(_saved, saved, reason: 'its file');
    } else if (step.$1 != _Do.undo && step.$1 != _Do.redo) {
      final now = _notes(session.chapter!.tree);
      for (final MapEntry(key: at, :value) in _notes(before.tree).entries) {
        if (now[at] == value) continue;
        expect(
          {shown, ..._typedAt},
          contains(before.tree.fenAt(at)),
          reason: 'the move at $at was not on the board',
        );
      }
    }
    if (training && step.$1.byHand && !session.isScratch) {
      expect(
        writeChapter(session.chapter!),
        writeChapter(before),
        reason: 'the document on Train',
      );
      expect(_saved, saved, reason: 'its file');
    }
    // The Analysis tab's own board is read or edited, never trained on.
    if (step.$1 == _Do.turn && !w.parts.workspace.inspection!.active) {
      expect(
        w.requests.training,
        w.requests.mode == Mode.repertoires && _side(step.$2) == 'Train',
      );
    }
    final now = session.boardHold;
    if (hold == BoardHold.lesson && now == hold) {
      if (identical(w.lineTrainer.lesson, lesson)) {
        expect(session.cursor.value, cursor, reason: 'under a lesson');
      }
    }
    if (hold != now && quiet && session.refusedEdit == null) {
      if (step.$1 case _Do.learn || _Do.leave || _Do.answer || _Do.bookMove) {
        expect(
          tester.getSize(find.byType(EditStrip)).height,
          strip,
          reason: 'the room of the edit strip',
        );
      }
    }
    final held =
        w.lineTrainer.board.value != null ||
        w.parts.workspace.tree.board.value != null ||
        w.parts.workspace.inspection!.active;
    expect(now != BoardHold.none, held, reason: 'what the document is told');
    if (!held) expect(_onBoard, session.cursor.boardFen);
  }

  static Map<NodePath, String> _notes(GameTree tree) => {
    const NodePath.root(): '${tree.rootComment}',
    for (final at in nodePaths(tree))
      at: '${tree.nodeAt(at)!.nags} ${tree.nodeAt(at)!.comment}',
  };

  Future<void> _step(_Step step) async {
    final (what, n) = step;
    final tree = w.parts.workspace.tree;
    switch (what) {
      case _Do.learn:
        _view.layout?.reveal(WorkspaceTab.train);
        await tester.pumpAndSettle();
        w.lineTrainer.learn();
      case _Do.leave:
        w.lineTrainer.leave();
      case _Do.answer:
        w.lineTrainer.board.value?.onMove?.call(_someMove(n));
      case _Do.book:
        if (!tree.watching) tree.watch();
      case _Do.bookMove:
        // The Book's rows and the board under them, while it is up.
        if (tree.watching && w.session.boardHold != BoardHold.lesson) {
          tree.play(_someMove(n));
        }
      case _Do.unwatch:
        tree.unwatch();
      case _Do.analysis || _Do.moves:
        final tab = what == _Do.moves
            ? WorkspaceTab.moves
            : WorkspaceTab.analysis;
        _view.layout?.reveal(tab);
      case _Do.mode:
        // Off to a mode with no lesson of its own and back, as it was left.
        w.requests.switchTo(Mode.players);
        await tester.pumpAndSettle();
        w.requests.switchTo(Mode.repertoires);
      case _Do.goTo:
        final paths = nodePaths(w.session.tree!);
        w.session.cursor.goTo(paths[n % paths.length]);
      case _Do.turn:
        await _tap(
          find.descendant(
            of: find.byType(EditSwitch),
            matching: find.text(_side(n)),
          ),
        );
      case _Do.key:
        await tester.sendKeyEvent(_keys[n % _keys.length]);
      case _Do.undo:
        await _ctrl(LogicalKeyboardKey.keyZ);
      case _Do.redo:
        await _ctrl(LogicalKeyboardKey.keyY);
      case _Do.glyph:
        await _tap(find.text(const ['!', '?', '!!', '??'][n % 4]));
      case _Do.note:
        final field = find.descendant(
          of: find.byType(CommentField),
          matching: find.byType(TextField),
        );
        if (field.hitTestable().evaluate().isEmpty) return;
        if (w.session.boardHold == BoardHold.none) _typedAt.add(_onBoard);
        await tester.enterText(field.hitTestable().first, 'Note $n');
      case _Do.draw:
        await _draw(n);
    }
  }

  static String _side(int n) => const ['Read', 'Edit', 'Train', 'Train'][n % 4];

  static final _keys = [
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.home,
    LogicalKeyboardKey.end,
    LogicalKeyboardKey.keyF,
    LogicalKeyboardKey.enter,
  ];

  String _someMove(int n) {
    final moves = legalMovesOf(positionOf(_onBoard)!);
    return moves.isEmpty ? 'a1a1' : moves[n % moves.length].uci;
  }

  Future<void> _tap(Finder finder) async {
    final there = finder.hitTestable();
    if (there.evaluate().isNotEmpty) await tester.tap(there.first);
  }

  Future<void> _ctrl(LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }

  Future<void> _draw(int n) async {
    final board = tester.getRect(find.byType(BoardView));
    final square = board.width / 8;
    Offset at(int n) =>
        board.topLeft + Offset(n % 8 + 0.5, n ~/ 8 % 8 + 0.5) * square;
    final gesture = await tester.startGesture(
      at(n),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await gesture.moveTo(at(n ~/ 7 + 9));
    await gesture.up();
  }
}
