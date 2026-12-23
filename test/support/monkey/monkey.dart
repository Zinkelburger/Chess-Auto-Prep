import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/generation/legal_moves.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart' show writeChapter;
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show positionOf;
import 'package:chess_auto_prep/diagnostics/log.dart';
import 'package:chess_auto_prep/storage/document_text.dart';
import 'package:chess_auto_prep/ui/app_keys.dart';
import 'package:chess_auto_prep/ui/progress_line.dart';
import 'package:chess_auto_prep/ui/screen_keys.dart' show typingInText;
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chess_auto_prep/workspace/document/document_projection.dart'
    show fileOf;
import 'package:chess_auto_prep/workspace/reading/edit_switch.dart';
import 'package:dartchess/dartchess.dart' show Side, Square;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../props.dart' show Rand;
import 'memory_disk.dart' show diskFull;
import 'monkey_acts.dart';
import 'monkey_players.dart';
import 'monkey_sides.dart';
import 'monkey_window.dart';

/// Something the pointer can be put on.
typedef Control = ({String label, Offset at, bool field, bool board});

/// Plays a [Sitting] on the whole window and checks, after every act, what a
/// player may always count on: nothing threw, nothing overflowed, and no
/// file changed that nobody touched. At the end the window has to come to
/// rest, let go of its dialogs, answer the mode menu, close, and open again
/// on the same files.
final class Monkey {
  Monkey(this.tester, this.sitting, this._scratch, {this.trace = false});

  /// Says what is on the screen after every act, for finding a cause.
  final bool trace;

  final WidgetTester tester;
  final Sitting sitting;
  final Directory _scratch;

  final _start = DateTime.utc(2026, 9, 25, 9);
  late final Zone _outer;
  late final DateTime _began;

  /// The app's own timers that have not fired or been cancelled.
  final _timers = <_AppTimer>{};
  final _errors = <String>[];
  late MonkeyProfile _profile;
  late MonkeyWindow _window;

  MonkeyWindow get window => _window;

  Future<void> _later(int milliseconds) => _outer.run(
    () => Future<void>.delayed(Duration(milliseconds: milliseconds)),
  );

  /// Runs the sitting in a zone of its own, so an error nobody awaited is
  /// this sitting's failure and a timer left behind is counted.
  Future<void> play() async {
    _outer = Zone.current;
    _began = tester.binding.clock.now();
    final framework = FlutterError.onError;
    FlutterError.onError = (details) {
      if (!_flutters(details)) _errors.add(_report(details));
    };
    void logged(LogEntry entry) {
      // A disk the sitting filled is no fault of the app's.
      if (entry.level != LogLevel.error || entry.line.contains(diskFull)) {
        return;
      }
      _errors.add('logged: ${entry.line}');
    }

    log.install(logged);
    // The app is a desktop's: tests run as a phone unless told otherwise.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final printed = debugPrint;
    debugPrint = (_, {wrapWidth}) {};
    try {
      final failure = await runZonedGuarded(
        () async {
          try {
            await _all();
            return null;
          } on Object catch (error, stack) {
            return error is TestFailure
                ? error
                : TestFailure('$error\n${_frames('$stack')}');
          }
        },
        (error, stack) => _errors.add('$error\n${_frames('$stack')}'),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, run) {
            late final _AppTimer timer;
            timer = _AppTimer(
              parent.createTimer(zone, duration, () {
                _timers.remove(timer);
                run();
              }),
              StackTrace.current,
              _timers,
            );
            return timer;
          },
          createPeriodicTimer: (self, parent, zone, period, run) => _AppTimer(
            parent.createPeriodicTimer(zone, period, run),
            StackTrace.current,
            _timers,
          ),
          print: (_, _, _, _) {},
        ),
      );
      if (failure != null) throw failure;
      _noErrors();
    } finally {
      log.remove(logged);
      debugPrint = printed;
      await _cleanUp();
      debugDefaultTargetPlatformOverride = null;
      FlutterError.onError = framework;
    }
  }

  /// Leaves nothing of a sitting, failed or not, for the next one.
  Future<void> _cleanUp() async {
    try {
      await _send(_mouse.removePointer());
      await tester.pumpWidget(const SizedBox());
      if (!_disposed) _window.dispose();
    } on Object {
      // The sitting has failed already.
    }
    for (final timer in [..._timers]) {
      timer.cancel();
    }
    await tester.pump(const Duration(seconds: 6));
    tester.binding.focusManager.primaryFocus?.unfocus();
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  }

  bool _disposed = true;

  Future<void> _all() async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    if (_scratch.existsSync()) _scratch.deleteSync(recursive: true);
    Directory('${_scratch.path}/games_library').createSync(recursive: true);
    _profile = MonkeyProfile(
      sitting.profile,
      now: () => _start.add(tester.binding.clock.now().difference(_began)),
      later: _later,
      scratch: _scratch.path,
    )..seed();
    _original = {
      for (final entry in _profile.disk.files.entries)
        if (readDocumentText(entry.value) is! PlainText)
          entry.key: base64.encode(entry.value),
    };
    _people = [..._profile.players.ids];
    await _send(_mouse.addPointer(location: Offset.zero));
    await _open();
    await tester.pump(const Duration(milliseconds: 50));
    _always('opening the app');
    _sameLevel();
    for (final (index, act) in sitting.acts.indexed) {
      final what = 'act $index, $act';
      try {
        await _perform(act);
        await tester.pump();
      } on TestFailure catch (failure) {
        throw TestFailure('in $what:\n${failure.message}');
      }
      if (trace) {
        final focus = tester.binding.focusManager.primaryFocus;
        stdout.writeln('-- $what\n   ${_onTop()}\n   focus: $focus');
      }
      final done = act.became ?? act;
      _touched = _touched || mayWrite(done);
      _saidDelete = _saidDelete || done is On && _deleting.hasMatch(done.label);
      _always('$what${act.became == null ? '' : ' as ${act.became}'}');
    }
    if (sitting.hurried) {
      await _closes();
      await _open();
      await _comesToRest();
      _sameLevel();
    }
    await _comesToRest();
    await _dialogsLetGo();
    await _answers();
    await _closes();
    await _open();
    await _comesToRest();
    _always('opening the app again');
    _sameFile();
    _sameLevel();
    await _closes();
  }

  Future<void> _open() async {
    _window = MonkeyWindow(_profile);
    _disposed = false;
    await tester.pumpWidget(_window.widget());
    unawaited(_window.parts.start());
  }

  // -------------------------------------------------------------------------
  // The laws
  // -------------------------------------------------------------------------

  /// The files no one can edit: not text, or in an encoding the app only
  /// reads. They hold these bytes wherever they are moved to.
  late final Map<String, String> _original;

  /// Who was saved when the monkey sat down.
  late final List<String> _people;

  void _noErrors() {
    if (_errors.isEmpty) return;
    final said = _errors.join('\n\n');
    _errors.clear();
    fail(said);
  }

  void _always(String after) {
    if (tester.takeException() case final error?) _errors.add('$error');
    if (_errors.isNotEmpty) {
      final said = _errors.join('\n\n');
      _errors.clear();
      fail('after $after:\n$said');
    }
    expect(
      _profile.disk.refused,
      isEmpty,
      reason: 'after $after: a save changed a game nobody edited',
    );
    expect(_nameless, isNull, reason: 'after $after: a control has no name');
    if (!_disposed) {
      expect(levelProblem(_window.parts), isNull, reason: 'after $after');
      expect(sideProblem(_window.parts), isNull, reason: 'after $after');
    }
    expect(
      _profile.players.problem(_people, mayRemove: _saidDelete),
      isNull,
      reason: 'after $after',
    );
    if (!_touched) {
      expect(
        _profile.disk.changes,
        isEmpty,
        reason: 'after $after: a file changed though nothing was edited',
      );
    }
    if (!_saidDelete) {
      expect(
        _profile.disk.changes.where((change) => change.what == 'delete'),
        isEmpty,
        reason: 'after $after: a file was deleted and nothing said it would be',
      );
    }
    final kept = {
      for (final bytes in _profile.disk.files.values) base64.encode(bytes),
    };
    for (final entry in _original.entries) {
      expect(
        kept.contains(entry.value),
        isTrue,
        reason: 'after $after: ${entry.key}, which can only be read, changed',
      );
    }
  }

  /// Whether anything done so far could have meant to write a file.
  bool _touched = false;

  /// Whether a control naming a deletion has been used.
  bool _saidDelete = false;
  static final _deleting = RegExp('delete|remove', caseSensitive: false);

  /// Everything scripted has answered and every timer has had its time: a
  /// progress line still running would run for ever.
  Future<void> _comesToRest() async {
    for (var tries = 0; tries < 12; tries++) {
      await _pass(const Duration(milliseconds: 1500));
      if (_busy() == null) {
        // Counting everyone's saved games, which Remove player waits for,
        // reads the disk in turns that no progress line shows.
        for (var i = 0; i < 12; i++) {
          await _realTurn();
          await tester.pump(const Duration(milliseconds: 400));
        }
        return;
      }
    }
    // A search the player started may go on for as long as they let it.
    if (_window.parts.workspace.jobs?.activeKind != null) return;
    fail('still busy after everything has answered: ${_busy()}');
  }

  /// [time] passes, with a real turn for work on another isolate.
  Future<void> _pass(Duration time) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(time ~/ 6);
    }
    await _realTurn();
    await tester.pump();
    _always('letting time pass');
  }

  Future<void> _realTurn() => tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 2)),
  );

  String? _busy() {
    for (final element in find.byType(ProgressLine).evaluate()) {
      final line = element.widget as ProgressLine;
      if (line.active) return _whereabouts(element);
    }
    final spinner = find.byType(CircularProgressIndicator).evaluate();
    return spinner.isEmpty ? null : _whereabouts(spinner.first);
  }

  static String _whereabouts(Element element) {
    final names = <String>[];
    element.visitAncestorElements((ancestor) {
      final name = '${ancestor.widget.runtimeType}';
      if (!name.startsWith('_') && name != 'Padding' && name != 'Semantics') {
        names.add(name);
      }
      return names.length < 25;
    });
    return names.join(' < ');
  }

  /// Escape takes away whatever is over the window.
  Future<void> _dialogsLetGo() async {
    for (var left = 12; _window.routes.over.isNotEmpty; left--) {
      final top = _window.routes.over.last;
      if (left == 0) fail('Escape does not close $top, ${_onTop()}');
      await _key(const SingleActivator(LogicalKeyboardKey.escape));
      await _pass(const Duration(milliseconds: 600));
    }
  }

  String _onTop() => [
    for (final control in controls())
      if (!control.board) control.label,
  ].take(trace ? 80 : 12).join(' | ');

  /// The mode menu still opens and changes the mode.
  Future<void> _answers() async {
    final requests = _window.parts.requests;
    final before = requests.mode;
    final to = before == Mode.study ? Mode.tactics : Mode.study;
    // A menu left open takes the first click to close.
    await _click(const Offset(2, 2));
    await _pass(const Duration(milliseconds: 300));
    final menu = find.widgetWithText(TextButton, before.label);
    if (menu.evaluate().isEmpty) fail('no mode menu on screen: ${_onTop()}');
    await _click(tester.getCenter(menu.first));
    await _pass(const Duration(milliseconds: 300));
    final entry = find.widgetWithText(MenuItemButton, to.label);
    if (entry.evaluate().isEmpty) {
      fail('the mode menu did not open: ${_onTop()}');
    }
    await tester.ensureVisible(entry.first);
    await tester.pump();
    await _click(tester.getCenter(entry.first));
    // The file being left is written first, by a disk that may be slow.
    for (var tries = 0; tries < 8 && requests.mode != to; tries++) {
      await _pass(const Duration(milliseconds: 600));
    }
    if (requests.mode != to) {
      fail('the mode menu did not go to ${to.label}: ${_onTop()}');
    }
  }

  /// Closes the window as its close button does. A question about unsaved
  /// words is answered once by staying and then by going without them.
  Future<void> _closes() async {
    _questions.clear();
    _wordsAtRisk = false;
    for (var tries = 0; tries < 3; tries++) {
      if (!await _asksToClose()) continue;
      _askedForAReason();
      return _gone();
    }
    fail('the window would not close: $_questions; ${_onTop()}');
  }

  /// Words are only ever at risk when a write failed or the file changed
  /// under them: with neither, being asked about them is being made to wait.
  void _askedForAReason() {
    if (!_wordsAtRisk || _profile.disk.wasFull || _editedOutside.isNotEmpty) {
      return;
    }
    fail('asked about losing words with nothing in their way: $_questions');
  }

  /// The window has said it may go: nothing is owed to the disk, and taking
  /// it down leaves nothing running.
  Future<void> _gone() async {
    String? pending = 'writes were still on their way';
    unawaited(
      _window.parts.env.pendingWrites.settle().then((said) => pending = said),
    );
    await tester.pump();
    // Someone who was asked and went anyway knows what they left behind.
    if (_questions.isEmpty) {
      expect(pending, isNull, reason: 'the window closed with work owed');
      _fileHasTheWords();
    }
    _always('closing the window');
    await tester.pumpWidget(const SizedBox());
    _window.dispose();
    _disposed = true;
    await tester.pump(const Duration(seconds: 6));
    await _realTurn();
    await tester.pump(const Duration(seconds: 6));
    _always('the window has gone');
    if (_timers.isNotEmpty) {
      fail('a timer outlives the window:\n${_timers.first}');
    }
  }

  /// What was on the board is in its file, or in the draft kept beside it.
  void _fileHasTheWords() {
    final session = _window.parts.session;
    final path = session.source?.path;
    if (path == null || _editedOutside.contains(path)) return;
    final bytes = _profile.disk.files[path];
    final onDisk = bytes == null ? null : readDocumentText(bytes);
    if (onDisk is! PlainText) return;
    final held = session.retainedDraft?.held;
    expect(
      onDisk.text,
      writeChapter(
        held == null ? fileOf(session.shown!) : fileOf(held.original),
      ),
      reason: 'the window closed on words $path does not hold',
    );
    if (held != null && session.readOnly == null) {
      expect(
        _profile.drafts.kept,
        contains(path),
        reason: 'the window closed on edits nothing keeps',
      );
    }
  }

  /// The files another program wrote while they were open here.
  final _editedOutside = <String>{};

  /// The app comes back to the file it was closed on.
  void _sameFile() {
    final path = _profile.settings.lastPlace?.path;
    final bytes = _profile.disk.files[path];
    if (path == null || bytes == null) return;
    if (readDocumentText(bytes) is! PlainText) return;
    expect(
      _window.parts.session.source?.path,
      path,
      reason: 'the app did not come back to the file it was closed on',
    );
  }

  /// Players has the person open, or the list up, as it was closed, and
  /// Repertoires is on Train if it was.
  void _sameLevel() {
    final left = _profile.settings.lastPlace;
    expect(levelLost(_window.parts, left, _profile.players.ids), isNull);
    expect(sideLost(_window.parts, left), isNull);
  }

  /// What each question on the way out offered, as it was asked.
  final _questions = <String>[];

  /// Whether one of them was about words the file does not hold.
  bool _wordsAtRisk = false;
  static const _loseWords = 'Close and lose the words';

  /// Whether the window closed. A question that came up is answered by
  /// Escape the first time and by its way out after that.
  Future<bool> _asksToClose() async {
    AppExitResponse? response;
    unawaited(_window.exit.leave().then((value) => response = value));
    for (var i = 0; i < 45 && response == null; i++) {
      // Often it can go at once, with whatever was about to happen undone.
      await tester.pump(Duration(milliseconds: i < 5 ? 1 : 500));
      if (i.isEven) await _realTurn();
      final out = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            const {_loseWords, 'Close without saving'}.contains(widget.data),
      );
      if (response != null || out.evaluate().isEmpty) continue;
      final first = _questions.isEmpty;
      _questions.add(_onTop());
      _wordsAtRisk =
          _wordsAtRisk || find.text(_loseWords).evaluate().isNotEmpty;
      if (first) {
        await _key(const SingleActivator(LogicalKeyboardKey.escape));
      } else {
        await _click(tester.getCenter(out.first));
      }
    }
    if (response == null) fail('closing never ends: ${_onTop()}');
    return response == AppExitResponse.exit;
  }

  // -------------------------------------------------------------------------
  // What is on the screen
  // -------------------------------------------------------------------------

  /// Where a control a screen reader has no words for is, once one was met.
  String? _nameless;

  String _under(Offset at) {
    final result = tester.hitTestOnBinding(at);
    for (final entry in result.path) {
      if (entry.target case RenderObject(
        debugCreator: DebugCreator(:final element),
      )) {
        return '${element.widget} < ${_whereabouts(element)}';
      }
    }
    return '$at';
  }

  static final _square = RegExp('^[a-h][1-8], ');

  /// Every control that can be used now, in reading order, found the way a
  /// screen reader finds them.
  List<Control> controls() {
    final found = <Control>[];
    final view = Offset.zero & tester.view.physicalSize;
    void visit(SemanticsNode node, Matrix4 to) {
      if (node.isInvisible) return;
      final at = node.transform == null ? to : to.multiplied(node.transform!);
      final data = node.getSemanticsData();
      final flags = data.flagsCollection;
      final field = flags.isTextField && !flags.isReadOnly;
      final usable =
          !flags.isHidden &&
          flags.isEnabled.toBoolOrNull() != false &&
          !node.isMergedIntoParent &&
          (field || data.hasAction(SemanticsAction.tap));
      if (usable) {
        final center = MatrixUtils.transformRect(at, node.rect).intersect(view);
        if (center.width > 1 && center.height > 1) {
          final label = [
            data.label,
            data.tooltip,
            data.value,
            data.hint,
          ].firstWhere((text) => text.trim().isNotEmpty, orElse: () => '');
          // What a field holds is not what it is called.
          final named = '${data.label}${data.tooltip}${data.hint}'.trim();
          _nameless ??= named.isEmpty ? _under(center.center) : null;
          found.add((
            label: label.split('\n').first,
            at: center.center,
            field: field,
            board: _square.hasMatch(label),
          ));
        }
      }
      node.visitChildren((child) {
        visit(child, at);
        return true;
      });
    }

    final root = tester
        .binding
        .renderViews
        .first
        .owner
        ?.semanticsOwner
        ?.rootSemanticsNode;
    if (root != null) visit(root, Matrix4.identity());
    return found;
  }

  // -------------------------------------------------------------------------
  // The acts
  // -------------------------------------------------------------------------

  Future<void> _perform(Act act) async {
    switch (act) {
      case Any():
        act.became = _choose(act);
        if (act.became case final chosen?) await _perform(chosen);
      case On(:final pick, :final label, :final nth):
        final named = [
          for (final control in controls())
            if (control.label == label) control,
        ];
        if (nth < named.length) await _point(pick, named[nth].at);
      case Type():
        await _type(act);
      case Move(:final uci, :final drag):
        await _move(uci, drag: drag);
      case Go() || Open() || ToPage() || Books():
        // The mode menu and the list are behind an open dialog.
        if (_window.routes.over.isEmpty) goWhere(_window.parts, act);
      case Turn(:final side):
        await _turn(side);
      case Press(:final key, :final which):
        await _pressed(key.keys[which] as SingleActivator);
      case Sweep():
        await _sweep(act);
      case Resize(:final width, :final height):
        tester.view.physicalSize = Size(width, height);
      case TextScale(:final scale):
        tester.platformDispatcher.textScaleFactorTestValue = scale;
      case Wait(:final milliseconds):
        // In steps, so work that starts work gets the time it was given.
        for (var i = 0; i < 4; i++) {
          await tester.pump(Duration(milliseconds: milliseconds ~/ 4));
        }
        if (milliseconds > 200) await _realTurn();
      case Happens(:final what):
        await _happens(what);
    }
  }

  /// The card turned with its own switch, in Repertoires.
  Future<void> _turn(CardSide side) async {
    if (_window.routes.over.isNotEmpty) return;
    _window.parts.requests.switchTo(Mode.repertoires);
    await tester.pump();
    final place = find.descendant(
      of: find.byType(EditSwitch),
      matching: find.text(sideLabel(side)),
    );
    if (place.evaluate().isEmpty) return;
    await _click(tester.getCenter(place.first));
  }

  /// A bound key, which belongs to what has the focus: under an open dialog,
  /// menu or list of suggestions the window stays as it was, and a letter or
  /// an arrow in a text field is the field's. Escape closes the menu alone.
  Future<void> _pressed(SingleActivator key) async {
    // No finger follows the click that opened a dialog within two frames.
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    final over = [..._window.routes.over];
    final typing =
        typingInText() &&
        !key.control &&
        !key.meta &&
        !key.alt &&
        _writes.contains(key.trigger);
    // Enter and Space pick the menu's row that is lit.
    final picks =
        key.trigger == LogicalKeyboardKey.enter ||
        key.trigger == LogicalKeyboardKey.numpadEnter ||
        key.trigger == LogicalKeyboardKey.space;
    final menu = over.isEmpty && !picks && _menuIsOpen;
    final fieldMenu = find
        .byType(AdaptiveTextSelectionToolbar)
        .evaluate()
        .isNotEmpty;
    final before = _underneath();
    final words = _window.parts.session.shown?.chapter;
    await _key(key);
    if (menu) {
      expect(_underneath(), before, reason: 'a key went past an open menu');
      expect(
        _window.parts.session.shown?.chapter,
        same(words),
        reason: 'a key edited the document under an open menu',
      );
      // A field's own right-click menu is above its suggestions.
      if (key.trigger == LogicalKeyboardKey.escape && !fieldMenu) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
        expect(_menuIsOpen, isFalse, reason: 'Escape did not close the menu');
      }
    }
    final dialogStayed =
        over.isNotEmpty && listEquals(over, _window.routes.over);
    if (dialogStayed || typing) {
      expect(
        _underneath(),
        before,
        reason: dialogStayed
            ? 'a key reached the window under a dialog'
            : 'a key typed into a field moved the board',
      );
    }
  }

  /// Whether a menu, or a box's list of suggestions, is open.
  bool get _menuIsOpen =>
      find.byType(MenuItemButton).evaluate().isNotEmpty ||
      find.byType(AutocompleteHighlightedOption).evaluate().isNotEmpty;

  static final _writes = {
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.keyF,
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.home,
    LogicalKeyboardKey.end,
  };

  /// Where the window is, for telling whether a key moved it.
  String _underneath() {
    final parts = _window.parts;
    return '${parts.requests.mode} ${parts.requests.training} '
        '${parts.requests.opened(Mode.players)} '
        '${parts.session.source} '
        '${parts.session.cursor.value} ${parts.session.flipped} '
        '${_window.routes.over.length}';
  }

  /// The controls there were when one was last chosen.
  var _seen = <String>{};

  /// The named act [any] is on the screen as it stands; null for none.
  Act? _choose(Any any) {
    final rand = Rand(any.n);
    switch (any.pick) {
      case Pick.move:
        final uci = _anyMove(rand);
        return uci == null ? null : Move(uci, drag: rand.chance(30));
      case Pick.type:
        final fields = controls().where((control) => control.field).length;
        return fields == 0
            ? null
            : Type(any.text, rand.nextInt(fields), rand.chance(40));
      case _:
        // A menu that is open is where a stray key does its harm.
        if (_menuIsOpen && rand.chance(30)) {
          final key = rand.pick(AppKey.values);
          return Press(key, rand.nextInt(key.keys.length));
        }
        final all = controls();
        // Moves have acts of their own; a square is seldom worth a click.
        final named = [
          for (final control in all)
            if (!control.board) control,
        ];
        // What has just appeared, a menu's rows or a dialog's fields, is
        // what a player goes for, and is gone again if nobody does.
        final fresh = [
          for (final control in named)
            if (!_seen.contains(control.label)) control,
        ];
        _seen = {for (final control in named) control.label};
        final some = fresh.isNotEmpty && rand.chance(60)
            ? fresh
            : rand.chance(90)
            ? named
            : all;
        if (some.isEmpty) return null;
        final chosen = rand.pick(some);
        final same = [
          for (final control in all)
            if (control.label == chosen.label) control,
        ];
        return On(any.pick, chosen.label, same.indexOf(chosen));
    }
  }

  /// The one mouse, which stays where it was last put, as a mouse does. Each
  /// press of it is a pointer of its own, as the engine numbers them.
  TestPointer _mouse = TestPointer(1, PointerDeviceKind.mouse);

  Future<void> _press(Offset at, {int buttons = kPrimaryButton}) async {
    _mouse = TestPointer(_mouse.pointer + 1, PointerDeviceKind.mouse);
    await _send(_mouse.hover(at));
    await _send(_mouse.down(at, buttons: buttons));
  }

  Future<void> _send(PointerEvent event) => tester.sendEventToBinding(event);

  Future<void> _click(Offset at, {int buttons = kPrimaryButton}) async {
    await _press(at, buttons: buttons);
    await _send(_mouse.up());
  }

  Future<void> _point(Pick pick, Offset at) async {
    switch (pick) {
      case Pick.doubleTap:
        await _click(at);
        await _click(at);
      case Pick.rightTap:
        await _click(at, buttons: kSecondaryButton);
      case Pick.hover:
        await _send(_mouse.hover(at));
        await tester.pump(const Duration(milliseconds: 120));
      case Pick.hold:
        await _press(at);
        await tester.pump(const Duration(milliseconds: 700));
        await _send(_mouse.up());
      case _:
        await _click(at);
    }
  }

  Future<void> _type(Type act) async {
    final fields = [
      for (final control in controls())
        if (control.field) control,
    ];
    if (act.nth >= fields.length) return;
    await _click(fields[act.nth].at);
    await tester.pump();
    final input = tester.testTextInput;
    if (!input.hasAnyClients) return;
    input.enterText(act.text);
    await tester.pump();
    if (act.enter) {
      await _key(const SingleActivator(LogicalKeyboardKey.enter));
      if (input.hasAnyClients) {
        await input.receiveAction(TextInputAction.done);
      }
    }
  }

  BoardView? get _board {
    final boards = find.byType(BoardView).hitTestable();
    return boards.evaluate().isEmpty
        ? null
        : tester.widget<BoardView>(boards.first);
  }

  String? _anyMove(Rand rand) {
    final board = _board;
    final position = board == null ? null : positionOf(board.fen);
    if (position == null || !board!.movable) return null;
    final moves = legalMovesOf(position);
    return moves.isEmpty ? null : rand.pick(moves).uci;
  }

  Future<void> _move(String uci, {required bool drag}) async {
    final board = _board;
    if (board == null) return;
    final rect = tester.getRect(find.byType(BoardView).hitTestable().first);
    Offset center(String name) {
      final square = Square.fromName(name);
      final white = board.orientation == Side.white;
      final file = white ? square.file.value : 7 - square.file.value;
      final rank = white ? 7 - square.rank.value : square.rank.value;
      return rect.topLeft + Offset(file + 0.5, rank + 0.5) * (rect.width / 8);
    }

    final from = center(uci.substring(0, 2));
    final to = center(uci.substring(2, 4));
    if (drag) {
      await _drag(from, to);
    } else {
      await _click(from);
      await tester.pump();
      await _click(to);
    }
  }

  Future<void> _drag(Offset from, Offset to) async {
    await _press(from);
    for (var i = 1; i <= 3; i++) {
      await _send(_mouse.move(Offset.lerp(from, to, i / 3)!));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await _send(_mouse.up());
  }

  Future<void> _sweep(Sweep act) async {
    final size = tester.view.physicalSize;
    final from = Offset(act.x * size.width, act.y * size.height);
    final by = Offset(act.dx * size.width, act.dy * size.height);
    if (!act.wheel) return _drag(from, from + by);
    await _send(_mouse.hover(from));
    await _send(_mouse.scroll(by));
  }

  Future<void> _key(SingleActivator key) async {
    final held = [
      if (key.control) LogicalKeyboardKey.controlLeft,
      if (key.meta) LogicalKeyboardKey.metaLeft,
      if (key.alt) LogicalKeyboardKey.altLeft,
      if (key.shift) LogicalKeyboardKey.shiftLeft,
    ];
    for (final modifier in held) {
      await tester.sendKeyDownEvent(modifier);
    }
    await tester.sendKeyEvent(key.trigger);
    for (final modifier in held.reversed) {
      await tester.sendKeyUpEvent(modifier);
    }
  }

  Future<void> _happens(Outside what) async {
    switch (what) {
      case Outside.focusLost:
        _window.parts.windowLeft();
      case Outside.diskFull:
        _profile.disk.failWrites = 1;
      case Outside.diskSlows:
        _profile.diskTakes = _profile.diskTakes == 5 ? 400 : 5;
      case Outside.engineDies:
        if (_window.engines.isNotEmpty) await _window.engines.last.die();
      case Outside.networkFlips:
        _window.explorer.down = !_window.explorer.down;
      case Outside.fileEdited:
        final path = _window.parts.session.source?.path;
        final bytes = _profile.disk.files[path];
        if (path == null || bytes == null) return;
        if (readDocumentText(bytes) case PlainText(:final text)) {
          _editedOutside.add(path);
          _profile.disk.writeOutside(
            path,
            '$text\n[Event "Added outside"]\n\n1. g3 *\n',
          );
        }
      case Outside.reopen:
        await _closes();
        await _open();
    }
  }
}

final class _AppTimer implements Timer {
  _AppTimer(this._timer, this._made, this._among) {
    _among.add(this);
  }

  final Timer _timer;
  final StackTrace _made;
  final Set<_AppTimer> _among;

  @override
  void cancel() {
    _among.remove(this);
    _timer.cancel();
  }

  @override
  bool get isActive => _timer.isActive;

  @override
  int get tick => _timer.tick;

  @override
  String toString() => _frames('$_made');
}

/// Whether an error is Flutter's own and nothing the player can meet.
///
/// Up or Down in a field whose words are centred trips an assertion of the
/// caret's: it compares line metrics by identity, and centred ones are made
/// anew each time. A release build has no assertions and moves the caret.
bool _flutters(FlutterErrorDetails details) =>
    details.exception is AssertionError &&
    '${details.exception}'.contains('editable.dart') &&
    '${details.exception}'.contains("'isValid'") &&
    '${details.stack}'.contains('VerticalCaretMovementRun');

String _report(FlutterErrorDetails details) {
  final text = details.toString().split('\n');
  final said = details.exceptionAsString().split('\n').take(4).join('\n');
  // An overflow has no frame of the app in its stack; the line naming where
  // the widget was made is what tells.
  final where = [
    for (final line in text)
      if (line.contains('.dart:') && line.contains('/lib/')) line.trim(),
  ].take(4);
  return [said, ...where, _frames('${details.stack}')].join('\n');
}

/// The app's own frames of [stack], or its top when it has none.
String _frames(String stack) {
  final lines = stack.split('\n');
  final ours = [
    for (final line in lines)
      if (line.contains('package:chess_auto_prep')) line.trim(),
  ];
  return (ours.isEmpty ? lines : ours).take(8).join('\n');
}
