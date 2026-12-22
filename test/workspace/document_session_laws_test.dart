import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:chess_auto_prep/chess/pgn/board_shapes.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_sections.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show positionOf;
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart'
    show IoFailure, Opened;
import 'package:chess_auto_prep/workspace/board/move_shapes.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/document/document_projection.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:dartchess/dartchess.dart' show Side, Square;
import 'package:flutter_test/flutter_test.dart';

import '../support/document_agreement.dart';
import '../support/gen/edit_gen.dart';
import '../support/gen/session_gen.dart';
import '../support/props.dart';
import '../support/scripted_store.dart';

/// The laws of a document being worked on: whatever is done to it, and
/// whatever the disk does meanwhile, the file and the screen agree or the
/// screen says why not, and nothing is lost that was not taken back.
void main() {
  forAllAsync(
    'a document and its file agree through any commands',
    docCases,
    // A command that never answers is a failure like any other.
    (c) => _Run(c).run().timeout(const Duration(seconds: 30)),
    runs: 300,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

const _main = '/repertoires/Course/Laws.pgn';
const _moved = '/repertoires/Course/Moved.pgn';
final _other = ChapterRef.at('/repertoires/Course/Other.pgn');
const _otherText = '[Event "Other"]\n\n1. c4 *\n';

/// One case: the real session and saver over the scripted store, and what a
/// model of them expects.
final class _Run {
  _Run(this.c) : store = ScriptedDocumentStore(), onDisk = c.file.text {
    store.documents[ChapterRef.at(_main)] = Opened(
      onDisk,
      scriptedRevision(onDisk),
    );
    store.documents[_other] = Opened(_otherText, scriptedRevision(_otherText));
    saver = DocumentSaver(store, delay: Duration.zero);
    session = DocumentSession(store, saver);
  }

  final DocCase c;
  final ScriptedDocumentStore store;
  late final DocumentSaver saver;
  late final DocumentSession session;
  String path = _main;

  /// What the file held when it was last looked at.
  String onDisk;

  /// What another writer put in the file, until the session reads it.
  ({String text, int reads})? outside;
  int _outsides = 0;
  int _checked = 0;

  /// Whether a save was made to fail, so a step may be refused.
  bool faulty = false;

  Future<void> run() async {
    final errors = <Object>[];
    // A failure is handed out as a value: one thrown would not cross the
    // zone that listens for errors nobody awaited.
    final failure = await runZonedGuarded(() async {
      try {
        await _all();
        return null;
      } on Object catch (error, stack) {
        return error is TestFailure ? error : TestFailure('$error\n$stack');
      } finally {
        session.dispose();
        saver.dispose();
      }
    }, (error, stack) => errors.add('$error\n$stack'));
    if (failure != null) throw failure;
    expect(errors, isEmpty);
  }

  Future<void> _all() async {
    final file = wholeFile(onDisk);
    final sections = chapterSections(file.lines);
    final opened = switch (c.focus) {
      Focus.game when file.lines.isNotEmpty => await session.open(
        ChapterRef.at(_main),
        game: c.pick % file.lines.length,
      ),
      _ => await session.open(
        ChapterRef.at(_main, section: sections[c.pick % sections.length]),
      ),
    };
    if (opened is! DocumentOpened) return;
    _parts.add(session.source!.section);
    for (final (index, step) in c.steps.indexed) {
      try {
        await _step(step);
        if (step.waits) await pumpEventQueue();
        _always();
        _stepped();
      } on TestFailure catch (failure) {
        throw TestFailure('after step $index, $step:\n${failure.message}');
      }
    }
    await _atRest();
  }

  /// The words of the whole file as the screen has them.
  String get words => writeChapter(fileOf(session.shown!));

  String get _held => switch (store.documents[ChapterRef.at(path)]) {
    Opened(:final text) => text,
    _ => '',
  };

  // -------------------------------------------------------------------------
  // What holds after every command
  // -------------------------------------------------------------------------

  void _always() {
    expectDocumentAgrees(session);
    _parts.add(session.source!.section);
    _screenReadsBack();
    _savesNamedWhatTheyChanged();
    final now = _held;
    if (outside case (:final text, :final reads)) {
      if (store.opens > reads) {
        outside = null;
      } else {
        expect(now, text, reason: 'an outside edit was written over');
      }
    }
    onDisk = now;
  }

  /// What is on the board is what reading its words back would show.
  void _screenReadsBack() {
    final shown = session.shown!;
    final chapter = shown.chapter;
    final again = shownPart(
      wholeFile(words),
      game: chapter.game,
      section: shown.view?.section,
    );
    expect(writeChapter(fileOf(again)), words);
    expect(_moves(again.chapter.tree), _moves(chapter.tree));
    expect(again.chapter.side, chapter.side);
  }

  /// Every save says which games it writes: the rest keep their bytes.
  void _savesNamedWhatTheyChanged() {
    final saves = store.requestedSaves;
    for (; _checked < saves.length; _checked++) {
      final save = saves[_checked];
      final before = _versions[save.expected.contentHash];
      if (before == null) continue;
      expect(
        changeOutsideScope(
          previous: utf8.encode(before),
          next: utf8.encode(save.text),
          scope: save.scope,
        ),
        isNull,
      );
    }
    for (final text in [_held, words, onDisk]) {
      _versions[scriptedRevision(text).contentHash] = text;
    }
    for (final save in saves) {
      _versions[scriptedRevision(save.text).contentHash] = save.text;
    }
  }

  final _versions = <String, String>{};

  /// With every save let through, the file holds what the screen shows, or
  /// what it showed before the edits still held; or the state says why not.
  void _agree() {
    if (!saver.settled) {
      expect(
        saver.state,
        anyOf(isA<SaveFailed>(), isA<SaveConflict>(), isA<SaveStopped>()),
      );
      return;
    }
    if (outside != null) return;
    final held = session.retainedDraft?.held;
    expect(
      _held,
      held == null ? words : writeChapter(fileOf(held.original)),
      reason: 'the file and the screen',
    );
    expect(session.savedChapter, held == null ? same(session.chapter) : any);
  }

  static const any = TypeMatcher<Object?>();

  /// The end: nothing in the way any more, everything reaches the file.
  Future<void> _atRest() async {
    while (session.copyingOut) {
      session.copiedOut();
    }
    store
      ..saves.clear()
      ..throwOnSave = null;
    if (session.hasHeldEdits && saver.takesWords) session.keepHeld();
    await session.retrySave();
    await saver.flush();
    await pumpEventQueue();
    if (!saver.settled) {
      expect(saver.state, isA<SaveConflict>());
      expect(outside, isNotNull, reason: 'a conflict with nobody');
      await session.reloadFromDisk();
      expect(saver.settled, isTrue);
    }
    if (outside != null) await session.reloadFromDisk();
    _always();
    _agree();
  }

  // -------------------------------------------------------------------------
  // The commands
  // -------------------------------------------------------------------------

  Future<void> _step(DocStep step) async {
    switch (step.command) {
      case DocCommand.navigate ||
          DocCommand.flip ||
          DocCommand.showGame ||
          DocCommand.openPart:
        await _reads(step);
      case DocCommand.undo:
        await _undo();
      case DocCommand.redo:
        await _redo();
      case DocCommand.undoRedo:
        await _thereAndBack(1 + step.n % 4);
      case DocCommand.undoElsewhere:
        await _undoElsewhere(step);
      case DocCommand.redoThenRetry:
        await _redoThenRetry(step);
      case DocCommand.retryElsewhere:
        await _retryElsewhere(step);
      case DocCommand.refusedNote:
        _refusedNote(step);
      case DocCommand.offTheBoard:
        await _offTheBoard(step);
      case DocCommand.visitAnother:
        await _visitAnother(step);
      case DocCommand.read:
        session.holdsEdits = true;
      case DocCommand.edit:
        final before = words;
        if (session.hasHeldEdits) session.keepHeld();
        if (!session.hasHeldEdits) {
          session.holdsEdits = false;
          _made.clear();
        }
        expect(words, before);
      case DocCommand.keep:
        final before = words;
        session.keepHeld();
        if (!session.hasHeldEdits) _made.clear();
        expect(words, before);
      case DocCommand.discard:
        final original = session.retainedDraft?.held.original;
        session.discardHeld();
        if (original != null) {
          _forgetPlaces();
          expect(words, writeChapter(fileOf(original)));
        }
      case DocCommand.relocate:
        await _relocate();
      case DocCommand.outsideEdit:
        _outsideEdit();
      case DocCommand.failSave:
        faulty = true;
        store.saves.add(const IoFailure('The disk is full'));
      case DocCommand.loseSave:
        faulty = true;
        store.throwOnSave = StateError('no lock');
      case DocCommand.copyOut:
        session.copyOut();
      case DocCommand.copiedOut:
        if (session.copyingOut) session.copiedOut();
      case DocCommand.settle:
        await _settle();
      case DocCommand.retry:
        final before = words;
        final held = session.hasHeldEdits;
        await session.retrySave();
        if (held) expect(words, before, reason: 'a retry is not an undo');
      case DocCommand.reload:
        await session.reloadFromDisk();
        _forgetPlaces();
        await _settle();
      case _:
        _editFrom(step);
    }
  }

  // -------------------------------------------------------------------------
  // Where held edits were made
  // -------------------------------------------------------------------------

  /// The chapters that were up at some time, as a window has tabs of them.
  final _parts = <String?>{};

  /// Where each edit still held was made and what it left up, and the same
  /// of the ones taken back, the last one last.
  final _made = <_Places>[];
  final _unmade = <_Places>[];

  void _forgetPlaces() {
    _made.clear();
    _unmade.clear();
  }

  _Place get _place => (section: session.source!.section, game: session.game);

  void _editFrom(DocStep step) {
    final from = _place;
    final shown = session.shown;
    final drafts = saver.drafts;
    _edit(step);
    if (saver.drafts != drafts) return _forgetPlaces();
    final now = session.retainedDraft?.held.current;
    if (now == null || session.shown == shown || now != session.shown) return;
    _made.add((before: from, after: _place));
    _unmade.clear();
  }

  /// Undo shows the chapter the edit was made in, and redo the one it left
  /// up, whichever of the file's chapters was up; one game at a time, the
  /// board goes on showing games.
  void _wentTo(_Place edit, _Place from) {
    if (from.game != null || edit.game != null) {
      // With no game left there is none to show.
      final none = fileOf(session.shown!).lines.isEmpty;
      expect(session.game != null, from.game != null && !none);
      return;
    }
    expect(_place, edit, reason: 'where the edit was made');
  }

  Future<void> _redo() async {
    final before = words;
    final from = _place;
    final ofFile = !session.hasHeldEdits && saver.canRedo;
    if (await session.redo() is! Restored) return expect(words, before);
    if (ofFile) return _stepped();
    final step = _unmade.removeLast();
    _wentTo(step.after, from);
    _made.add(step);
  }

  Future<void> _settle() async {
    await saver.flush();
    await pumpEventQueue();
    _agree();
  }

  /// Looking at the document changes no word of it.
  Future<void> _reads(DocStep step) async {
    final before = words;
    final file = fileOf(session.shown!);
    switch (step.command) {
      case DocCommand.navigate:
        session.cursor.goTo(_path(step.a) ?? const NodePath.root());
      case DocCommand.flip:
        final side = session.orientation;
        session.flip();
        expect(session.orientation, side.opposite);
      case DocCommand.showGame:
        if (session.gameCount case final count? when count > 0) {
          session.showGame(step.n % count);
        }
      case _:
        final held = session.hasHeldEdits;
        final sections = chapterSections(file.lines);
        if (outside != null || saver.state is! Saved) return;
        await saver.flush();
        if (!saver.settled) return;
        final lines = file.lines.length;
        final opened = step.n.isEven || lines == 0
            ? await session.open(
                ChapterRef.at(
                  path,
                  section: sections[step.n ~/ 2 % sections.length],
                ),
              )
            : await session.open(
                ChapterRef.at(path),
                game: step.n ~/ 2 % lines,
              );
        expect(opened, isA<DocumentOpened>());
        expect(session.hasHeldEdits, held);
    }
    expect(words, before, reason: 'reading changed the document');
  }

  /// Undo restores exactly the words before the last change, held or saved.
  Future<void> _undo() async {
    final held = session.retainedDraft?.held;
    if (held != null) {
      final before = words;
      final from = _place;
      final result = await session.undo();
      if (result is! Restored) return expect(words, before);
      expect(words, isNot(before));
      final step = _made.removeLast();
      _wentTo(step.before, from);
      _unmade.add(step);
      return;
    }
    await saver.flush();
    final before = words;
    final receipt = saver.lastReceipt;
    final settled = saver.settled && outside == null;
    final could = session.canUndo;
    final result = await session.undo();
    _stepped();
    if (result is Restored) {
      if (settled &&
          receipt != null &&
          !_steps.contains(receipt) &&
          // One that changed nothing is no step to take back.
          receipt.committed != receipt.beforeRevision &&
          receipt.committed == scriptedRevision(before)) {
        expect(words, receipt.before, reason: 'the version before the save');
      }
      expect(saver.settled, isTrue);
    } else {
      expect(words, before);
      if (could && settled && !faulty && !session.copyingOut) {
        fail('undo was refused with nothing in its way');
      }
    }
  }

  /// The receipts of undos and redos: the one before them is not the last
  /// edit's.
  final _steps = <Object>{};

  void _stepped() {
    if (saver.lastReceipt case final receipt?
        when store.requestedSaves.lastOrNull?.scope is RestoredVersion) {
      _steps.add(receipt);
    }
  }

  /// Some undos and as many redos go through the same words both ways.
  Future<void> _thereAndBack(int count) async {
    await saver.flush();
    await pumpEventQueue();
    if (!saver.settled || outside != null || session.copyingOut) return;
    if (store.saves.isNotEmpty || store.throwOnSave != null) return;
    final reading = session.holdsEdits;
    final versions = [words];
    while (versions.length <= count && session.canUndo) {
      await _undo();
      expect(words, isNot(versions.last));
      versions.add(words);
    }
    for (final version in versions.reversed.skip(1)) {
      if (!session.canRedo && !reading) break;
      await _redo();
      expect(words, version);
    }
    _agree();
  }

  /// An edit held in one chapter, taken back and made again with another one
  /// up: both show the chapter it was made in.
  Future<void> _undoElsewhere(DocStep step) async {
    if (!await _holds(step)) return;
    await _reads(DocStep(DocCommand.openPart, n: step.n));
    await _undo();
    if (session.canRedo) await _redo();
  }

  /// A held edit taken back, a save whose undo the disk refuses, and the
  /// edit put back: Retry then leaves it alone.
  Future<void> _redoThenRetry(DocStep step) async {
    await saver.flush();
    await pumpEventQueue();
    if (!saver.settled || outside != null || session.copyingOut) return;
    if (session.hasHeldEdits || !session.canUndo) return;
    if (!await _holds(step)) return;
    await _undo();
    if (session.hasHeldEdits || !saver.canUndo) return;
    faulty = true;
    store.saves.add(const IoFailure('The disk is full'));
    await session.undo();
    await _redo();
    final redone = words;
    final held = session.hasHeldEdits;
    await session.retrySave();
    if (held) expect(words, redone, reason: 'a retry is not an undo');
  }

  /// An undo or a redo the disk refuses, tried again where the file is only
  /// followed: it was asked for before, so it goes through.
  Future<void> _retryElsewhere(DocStep step) async {
    await saver.flush();
    await pumpEventQueue();
    if (!saver.settled || outside != null || session.copyingOut) return;
    if (session.hasHeldEdits || !session.canUndo) return;
    if (store.saves.isNotEmpty || store.throwOnSave != null) return;
    final redo = step.n.isOdd;
    final latest = words;
    if (redo && await session.undo() is! Restored) return;
    final before = words;
    faulty = true;
    store.saves.add(const IoFailure('The disk is full'));
    await (redo ? session.redo() : session.undo());
    expect(words, before);
    if (saver.settled) return;
    final mode = session.handEdits;
    session.handEdits = HandEdits.none;
    await session.retrySave();
    _stepped();
    expect(saver.settled, isTrue, reason: 'a step asked for before');
    expect(words, redo ? latest : isNot(before));
    session.handEdits = mode;
  }

  /// While the board shows something else, or a part of the game, no edit
  /// made by hand changes the document, and under a lesson nothing moves its
  /// cursor. What it could take back before it can after.
  Future<void> _offTheBoard(DocStep step) async {
    final at = _path(step.a) ?? const NodePath.root();
    final shown = session.shown;
    final draft = session.retainedDraft?.held;
    final settled = saver.settled;
    final (undoes, redoes) = (session.canUndo, session.canRedo);
    final cursor = session.cursor.value;
    final side = session.orientation;
    final part = step.n % 3 == 0 && session.shownTo == null;
    if (part) {
      session.showOnlyTo(cursor);
    } else {
      session.boardHold = step.n % 3 == 1 ? BoardHold.lesson : BoardHold.aside;
    }
    final stays = session.cursorStays;
    expect(session.canUndo || session.canRedo, isFalse);
    if (stays) {
      session
        ..flip()
        ..cursor.goTo(at)
        ..cursor.toStart();
      expect(session.cursor.value, cursor);
      expect(session.orientation, side);
    }
    session
      ..setComment(at, 'Unseen')
      ..forgetRefusedNote(at)
      ..setGlyph(at, 1)
      ..setMarker(at, '[%tqu]', on: true);
    drawIntoComment(
      session,
      const BoardShape(Square.e2, Square.e4, ShapeColour.green),
    );
    removeShapes(session, at);
    if (!at.isRoot) {
      deleteFrom(session, at);
      promoteVariation(session, at);
      makeMainLine(session, at);
    }
    setSide(session, session.chapter!.side.opposite);
    final moves = legalMovesOf(positionOf(session.cursor.fen)!);
    for (final move in moves.take(3)) {
      session.playMove(move.uci);
    }
    expect(await session.undo(), isA<UndoRefused>());
    expect(await session.redo(), isA<UndoRefused>());
    expect(session.shown, shown);
    expect(session.retainedDraft?.held, draft);
    if (part) {
      session.showOnlyTo(null);
    } else {
      session.boardHold = BoardHold.none;
    }
    // A save under way may have landed meanwhile.
    if (settled) expect((session.canUndo, session.canRedo), (undoes, redoes));
  }

  /// Words no file can hold change nothing and wait on their move, for the
  /// reason they were refused for.
  void _refusedNote(DocStep step) {
    final at = _path(step.a) ?? const NodePath.root();
    final before = words;
    const note = 'a } b';
    expect(session.setComment(at, note), isFalse);
    final refused = session.refusedNoteAt(at);
    expect(refused?.text, note);
    final mode = session.handEdits;
    session.handEdits = HandEdits.none;
    expect(session.setComment(at, note), isFalse);
    expect(session.refusedNoteAt(at), refused);
    session
      ..handEdits = mode
      ..forgetRefusedNote(at);
    expect(session.refusedNoteAt(at), isNull);
    expect(words, before);
  }

  /// Plays a move that is held, and answers whether one was.
  Future<bool> _holds(DocStep step) async {
    session.holdsEdits = true;
    final before = words;
    _editFrom(DocStep(DocCommand.play, a: step.a, b: step.b, n: step.n));
    return session.hasHeldEdits && words != before;
  }

  /// Another file, and back by the tab of any chapter that was up: with the
  /// edits held put back, every word is as it was. A chapter those edits left
  /// no line of does not come up as another one.
  Future<void> _visitAnother(DocStep step) async {
    await saver.flush();
    await pumpEventQueue();
    if (!saver.settled || outside != null || session.copyingOut) return;
    final before = words;
    final source = session.source!;
    final game = session.game;
    final draft = session.retainedDraft;
    final undoes = session.canUndo;
    session.access.parkedIn = (at) => at == path ? draft : null;
    expect(await session.open(_other), isA<DocumentOpened>());
    final undo = session.takeSetAsideUndo();
    expect(session.savedChapter, same(session.chapter));
    // A game only in the held edits is not in the file to be read.
    final last = wholeFile(_held).lines.length - 1;
    final read = game == null || last < 0 ? null : min(game, last);
    final wanted = read != null
        ? source
        : ChapterRef.at(
            path,
            section: _parts.elementAt(step.n % _parts.length),
          );
    final gone =
        noPartOf(wholeFile(before), wanted, read) ??
        noPartOf(wholeFile(_held), wanted, read);
    var back = await session.open(wanted, game: read);
    if (gone != null) {
      expect(back, isA<OpenFailed>());
      expect(session.source, _other);
      back = await session.open(source, game: read);
    }
    expect(back, isA<DocumentOpened>(), reason: 'the edits have a way back');
    session.access.parkedIn = (_) => null;
    expect(words, _held);
    if (undo != null) session.restoreUndo(undo);
    if (draft != null) session.restoreDraft(draft);
    if (draft == null) _unmade.clear();
    expect(words, before);
    expect(session.canUndo, undoes);
  }

  Future<void> _relocate() async {
    if (outside != null) return;
    final to = path == _main ? _moved : _main;
    final before = words;
    await saver.holdStill<void>((revision) async {
      final file = store.documents.remove(ChapterRef.at(path))!;
      store.documents[ChapterRef.at(to)] = file;
      session.relocated(ChapterRef.at(to));
    });
    path = session.source!.path;
    expect(words, before);
  }

  void _outsideEdit() {
    final text = '$_held\n\n[Event "Outside ${++_outsides}"]\n\n1. a3 *\n';
    store.documents[ChapterRef.at(path)] = Opened(text, scriptedRevision(text));
    outside = (text: text, reads: store.opens);
  }

  /// An edit of the document, and what it may not touch.
  void _edit(DocStep step) {
    final before = words;
    final chapter = session.chapter!;
    final file = fileOf(session.shown!);
    final tree = chapter.tree;
    final at = _path(step.a) ?? const NodePath.root();
    var touches = <NodePath>{};
    switch (step.command) {
      case DocCommand.play:
        return _play(step, at, before);
      case DocCommand.comment:
        session.setComment(at, noteOf(EditSpec(EditKind.comment, n: step.n)));
        touches = {at};
      case DocCommand.glyph:
        if (at.isRoot) return;
        session.setGlyph(at, const [1, 2, 5, null][step.n % 4]);
        touches = {at};
      case DocCommand.marker:
        if (at.isRoot) return;
        session.setMarker(at, '[%tqu]', on: step.n.isEven);
        touches = {at};
      case DocCommand.draw:
        session.cursor.goTo(at);
        final shape = BoardShape(
          Square(step.n % 64),
          Square(step.n ~/ 64 % 64),
          ShapeColour.green,
        );
        final drawn = withShapeDrawn(shapesIn(session.commentAt(at)), shape);
        drawIntoComment(session, shape);
        if (session.refusedEdit == null && !session.copyingOut) {
          expect(
            shapesIn(session.commentAt(at)),
            unorderedEquals(drawn),
            reason: 'what was drawn is on the board',
          );
        }
        touches = {at};
      case DocCommand.eraseShapes:
        removeShapes(session, at);
        touches = {at};
      case DocCommand.deleteFrom:
        if (!at.isRoot) deleteFrom(session, at);
        return;
      case DocCommand.promote:
        if (!at.isRoot) promoteVariation(session, at);
        return;
      case DocCommand.mainLine:
        if (!at.isRoot) makeMainLine(session, at);
        return;
      case DocCommand.renameLine:
        if (chapter.lines.isEmpty) return;
        renameLine(session, step.n % chapter.lines.length, 'Line ${step.n}');
      case DocCommand.deleteLine:
        // The outline's: a study's games go by its own commands.
        if (chapter.lines.isEmpty || chapter.game != null) return;
        deleteLine(session, step.n % chapter.lines.length);
        return;
      case DocCommand.setSide:
        // A repertoire chapter's: a study's games have sides of their own.
        if (chapter.game != null) return;
        setSide(session, step.n.isEven ? Side.white : Side.black);
      case _:
        return _fileEdit(step, file);
    }
    // What the command did not name is as it was.
    final after = _notes(session.chapter!.tree);
    for (final MapEntry(:key, :value) in _notes(tree).entries) {
      if (!touches.contains(key)) expect(after[key], value, reason: '$key');
    }
  }

  void _play(DocStep step, NodePath at, String before) {
    session.cursor.goTo(at);
    final position = positionOf(session.cursor.fen);
    if (position == null) return;
    final moves = legalMovesOf(position);
    if (moves.isEmpty) return;
    final move = moves[(step.b * moves.length).floor()];
    final notes = _notes(session.chapter!.tree);
    session.playMove(move.uci);
    if (session.copyingOut) return expect(words, before);
    if (session.refusedEdit != null) return expect(words, before);
    expect(session.cursor.value.parent, at);
    expect(session.cursor.currentMove?.uci, move.uci);
    final after = _notes(session.chapter!.tree);
    for (final MapEntry(:key, :value) in notes.entries) {
      expect(after[key], value, reason: 'playing a move left $key alone');
    }
  }

  void _fileEdit(DocStep step, Chapter file) {
    final sections = chapterSections(file.lines);
    final from = sections[(step.a * sections.length).floor()];
    final before = words;
    final held = session.hasHeldEdits;
    final reason = switch (step.command) {
      DocCommand.renameSection => session.applyToFile(
        (file) => sectionRenamed(file, from, 'Renamed ${step.n % 3}'),
      ),
      DocCommand.removeSection when sections.length > 1 => session.applyToFile(
        (file) => sectionRemoved(file, from),
      ),
      DocCommand.moveToSection when file.lines.isNotEmpty =>
        session.applyToFile(
          (file) =>
              linesNamed(file, {(step.b * file.lines.length).floor()}, from),
        ),
      _ => '',
    };
    if (reason != null) expect(words, before);
    if (held) expect(reason, isNotNull);
  }

  NodePath? _path(double ratio) {
    final paths = nodePaths(session.chapter!.tree);
    final at = (ratio * (paths.length + 1)).floor() - 1;
    return at < 0 ? null : paths[at];
  }
}

typedef _Place = ({String? section, int? game});
typedef _Places = ({_Place before, _Place after});

/// Every move of [tree] with what is written on it.
List<String> _moves(GameTree tree) => [
  '${tree.rootFen} ${tree.rootComment}',
  for (final at in nodePaths(tree)) '$at ${_note(tree.nodeAt(at)!)}',
];

/// What is written on each move of [tree], and before the first.
Map<NodePath, String> _notes(GameTree tree) => {
  const NodePath.root(): '${tree.rootComment}',
  for (final at in nodePaths(tree)) at: _note(tree.nodeAt(at)!),
};

String _note(MoveNode node) =>
    '${node.san} ${node.nags} {${node.startingComment}} {${node.comment}}';
