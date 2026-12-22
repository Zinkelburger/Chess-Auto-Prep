import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/generation/legal_moves.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show positionOf;
import 'package:chess_auto_prep/diagnostics/log.dart';
import 'package:chess_auto_prep/storage/document_text.dart';
import 'package:chess_auto_prep/ui/progress_line.dart';
import 'package:chess_auto_prep/ui/screen_keys.dart' show typingInText;
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:dartchess/dartchess.dart' show Side, Square;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../props.dart' show Rand;
import 'monkey_acts.dart';
import 'monkey_window.dart';

/// Loads the app's own fonts, so what fits here is what fits in the app: the
/// test font draws every letter as wide as it is tall.
Future<void> loadAppFonts() async {
  final families =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final family in families.cast<Map<String, Object?>>()) {
    final loader = FontLoader(family['family']! as String);
    for (final font in (family['fonts']! as List).cast<Map<String, Object?>>()) {
      loader.addFont(rootBundle.load(font['asset']! as String));
    }
    await loader.load();
  }
}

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
      if (entry.level == LogLevel.error) _errors.add('logged: ${entry.line}');
    }

    log.install(logged);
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
    await _send(_mouse.addPointer(location: Offset.zero));
    await _open();
    await tester.pump(const Duration(milliseconds: 50));
    _always('opening the app');
    for (final (index, act) in sitting.acts.indexed) {
      final what = 'act $index, $act';
      try {
        await _perform(act);
        await tester.pump();
      } on TestFailure catch (failure) {
        throw TestFailure('in $what:\n${failure.message}');
      }
      if (trace) {
        stdout.writeln('-- $what\n   ${_onTop()}');
      }
      _always('$what${act.became == null ? '' : ' as ${act.became}'}');
    }
    await _comesToRest();
    await _dialogsLetGo();
    await _answers();
    await _closes();
    await _open();
    await _comesToRest();
    _always('opening the app again');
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

  /// Everything scripted has answered and every timer has had its time: a
  /// progress line still running would run for ever.
  Future<void> _comesToRest() async {
    for (var tries = 0; tries < 12; tries++) {
      await _pass(const Duration(milliseconds: 1500));
      if (_busy() == null) return;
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

  String _onTop() =>
      [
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
    if (entry.evaluate().isEmpty) fail('the mode menu did not open');
    await tester.ensureVisible(entry.first);
    await tester.pump();
    await _click(tester.getCenter(entry.first));
    await _pass(const Duration(milliseconds: 600));
    if (requests.mode != to) {
      fail('the mode menu did not go to ${to.label}: ${_onTop()}');
    }
  }

  /// Closes the window as its close button does. A question about unsaved
  /// words is answered once by staying and then by going without them.
  Future<void> _closes() async {
    for (final answer in ['Keep the window open', 'lose', 'without']) {
      if (await _asksToClose()) {
        final pending = await _window.parts.env.pendingWrites.settle().timeout(
          Duration.zero,
          onTimeout: () => 'writes were still on their way',
        );
        expect(pending, isNull, reason: 'the window closed with work owed');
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
        return;
      }
      if (_question case final said?) _questions.add('$answer: $said');
    }
    fail('the window would not close: $_questions; ${_onTop()}');
  }

  final _questions = <String>[];
  String? _question;

  /// Whether the window closed. A question that came up is answered by
  /// Escape the first time and by its way out after that.
  Future<bool> _asksToClose() async {
    AppExitResponse? response;
    unawaited(_window.exit.leave().then((value) => response = value));
    for (var i = 0; i < 40 && response == null; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      if (i.isEven) await _realTurn();
      final out = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            const {
              'Close and lose the words',
              'Close without saving',
            }.contains(widget.data),
      );
      if (response != null || out.evaluate().isEmpty) continue;
      _question = _onTop();
      if (_questions.isEmpty) {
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
          !node.isPartOfNodeMerging &&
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
      case Go(:final mode):
        // The mode menu is behind an open dialog.
        if (_window.routes.over.isEmpty) _window.parts.requests.switchTo(mode);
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

  /// A bound key, which belongs to what has the focus: under an open dialog
  /// the window stays as it was, and a letter or an arrow in a text field is
  /// the field's.
  Future<void> _pressed(SingleActivator key) async {
    final over = [..._window.routes.over];
    final typing =
        typingInText() &&
        !key.control &&
        !key.meta &&
        !key.alt &&
        _writes.contains(key.trigger);
    final before = _underneath();
    await _key(key);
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
    return '${parts.requests.mode} ${parts.session.source} '
        '${parts.session.cursor.value} ${parts.session.flipped} '
        '${_window.routes.over.length}';
  }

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
        final all = controls();
        // Moves have acts of their own; a square is seldom worth a click.
        final some = rand.chance(90)
            ? [
                for (final control in all)
                  if (!control.board) control,
              ]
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
      case Outside.engineDies:
        if (_window.engines.isNotEmpty) await _window.engines.last.die();
      case Outside.networkFlips:
        _window.explorer.down = !_window.explorer.down;
      case Outside.fileEdited:
        final path = _window.parts.session.source?.path;
        final bytes = _profile.disk.files[path];
        if (path == null || bytes == null) return;
        if (readDocumentText(bytes) case PlainText(:final text)) {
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
    '${details.exception}'.contains("editable.dart") &&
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
