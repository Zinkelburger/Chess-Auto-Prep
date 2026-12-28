// Debug-only service extensions that let an external process drive the
// running app: list what is on screen, tap it, type into it, scroll it, and
// save a screenshot. This is how agents (and headless scripts) exercise the
// real app instead of guessing from source.
//
// Compiled in only for debug and profile builds started with
//   --dart-define=AGENT_DRIVER=true
// and reached over the VM service — see
// .claude/skills/run-chess-auto-prep/driver.py, which wraps
// `flutter run --machine` and turns `driver.py tap text=Play` into an
// `ext.chessprep.tap` call. Release builds tree-shake the whole file.
//
// Everything here lives in lib/debug/ and imports only Flutter and the window
// plugin: no app widgets, no services, so the layering rules stay intact.
import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

/// True when the app was launched with `--dart-define=AGENT_DRIVER=true`.
const bool agentDriverEnabled = bool.fromEnvironment('AGENT_DRIVER');

/// Registers the `ext.chessprep.*` extensions. Safe to call unconditionally;
/// it is a no-op in release builds or without the dart-define.
void installAgentDriver() {
  if (kReleaseMode || !agentDriverEnabled) return;
  _register('dump', _dump);
  _register('tap', _tap);
  _register('type', _type);
  _register('scroll', _scroll);
  _register('show', _show);
  _register('drag', _drag);
  _register('press', _press);
  _register('resize', _resize);
  _register('screenshot', _screenshot);
  _register('settle', _settleExt);
  _register('wait', _wait);
  _register('stalls', _stalls);
  _register('ping', (method, params) async => _ok({'ok': true}));
  debugPrint('agent driver: ext.chessprep.* registered');
}

/// Registers [handler] so that anything it throws — including a framework
/// assertion — comes back to the caller as an error instead of a hung call.
void _register(String name, developer.ServiceExtensionHandler handler) {
  developer.registerExtension('ext.chessprep.$name', (method, params) async {
    try {
      return await handler(method, params);
    } catch (e, st) {
      debugPrint('agent driver: $name failed: $e\n$st');
      return _err('$e');
    }
  });
}

// ---------------------------------------------------------------------------
// Element inventory
// ---------------------------------------------------------------------------

class _Item {
  _Item(this.kind, this.value, this.rect, this.element);
  final String kind;
  final String value;
  final Rect rect;
  final Element element;

  Map<String, Object> toJson() => {
    'kind': kind,
    'value': value,
    'rect': [
      rect.left.round(),
      rect.top.round(),
      rect.width.round(),
      rect.height.round(),
    ],
  };
}

Size _viewSize() {
  final view = RendererBinding.instance.renderViews.first;
  return view.size;
}

/// The part of [element]'s box that shows, in window coordinates, or null if it
/// is not laid out, offstage, outside the window or scrolled out of sight.
/// With [hidden] the last two do not matter.
Rect? _visibleRect(Element element, {bool hidden = false}) {
  final ro = element.renderObject;
  if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
  // Anything under an Offstage (Navigator keeps hidden routes this way) is
  // laid out but never painted — leave it out of the inventory.
  for (RenderObject? p = ro; p != null; p = p.parent) {
    if (p is RenderOffstage && p.offstage) return null;
    if (p is RenderOpacity && p.opacity == 0) return null;
  }
  final topLeft = ro.localToGlobal(Offset.zero);
  var rect = topLeft & ro.size;
  // A sliver child that is laid out but parked off the viewport can report a
  // non-finite origin. `round()` on that throws and takes the whole dump down,
  // so drop the item instead — it is not on screen anyway.
  if (!rect.isFinite) return null;
  if (hidden) return rect;
  final bounds = Offset.zero & _viewSize();
  if (rect.isEmpty || !rect.overlaps(bounds)) return null;
  for (RenderObject child = ro; child.parent != null; child = child.parent!) {
    final clip = child.parent!.describeApproximatePaintClip(child);
    if (clip == null || !clip.isFinite) continue;
    rect = rect.intersect(
      MatrixUtils.transformRect(child.parent!.getTransformTo(null), clip),
    );
    // A sliver of a row is not something to click.
    if (rect.width < 4 || rect.height < 4) return null;
  }
  return rect;
}

/// What is on screen, and with [hidden] what is scrolled out of sight too.
List<_Item> _inventory({bool hidden = false}) {
  final items = <_Item>[];
  final seen = <String>{};
  void add(String kind, String value, Element el) {
    final rect = _visibleRect(el, hidden: hidden);
    if (rect == null) return;
    final key = '$kind|$value|${rect.left.round()},${rect.top.round()}';
    if (!seen.add(key)) return;
    items.add(_Item(kind, value, rect, el));
  }

  void visit(Element el) {
    final w = el.widget;
    final k = w.key;
    if (k is ValueKey) add('key', '${k.value}', el);
    if (w is RichText) {
      final t = w.text.toPlainText().trim();
      if (t.isNotEmpty) add('text', t, el);
    } else if (w is Tooltip) {
      final m = w.message ?? w.richMessage?.toPlainText();
      if (m != null && m.isNotEmpty) add('tooltip', m, el);
    } else if (w is EditableText) {
      add('field', w.controller.text, el);
    } else if (w is Checkbox) {
      add('checkbox', '${w.value}', el);
    } else if (w is Switch) {
      add('switch', '${w.value}', el);
    }
    // Not the pages kept behind the one that shows.
    el.debugVisitOnstageChildren(visit);
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root != null) visit(root);
  items.sort((a, b) {
    final dy = a.rect.top.compareTo(b.rect.top);
    return dy != 0 ? dy : a.rect.left.compareTo(b.rect.left);
  });
  return items;
}

/// The lists on screen that scroll up and down.
List<ScrollableState> _lists() {
  final lists = <ScrollableState>[];
  void visit(Element el) {
    if (el is StatefulElement && el.state is ScrollableState) {
      final state = el.state as ScrollableState;
      if (axisDirectionToAxis(state.axisDirection) == Axis.vertical &&
          _visibleRect(el) != null) {
        lists.add(state);
      }
    }
    el.debugVisitOnstageChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  return lists;
}

/// Resolves a target from params: `text=`, `tooltip=`, `key=`, `field=`,
/// each matched exactly first and then as a substring, with optional
/// `index=` to pick the nth match; or `x=`/`y=` for a raw point.
({Offset? point, _Item? item, String? error}) _resolve(
  Map<String, String> params, {
  bool hidden = false,
}) {
  final x = params['x'];
  final y = params['y'];
  if (x != null && y != null) {
    return (
      point: Offset(double.parse(x), double.parse(y)),
      item: null,
      error: null,
    );
  }
  String? kind;
  String? needle;
  for (final k in const ['text', 'tooltip', 'key', 'field']) {
    if (params.containsKey(k)) {
      kind = k;
      needle = params[k];
      break;
    }
  }
  if (kind == null || needle == null) {
    return (
      point: null,
      item: null,
      error: 'no target (text=/tooltip=/key=/field= or x=,y=)',
    );
  }
  final all = _inventory(hidden: hidden).where((i) => i.kind == kind).toList();
  var matches = all.where((i) => i.value == needle).toList();
  if (matches.isEmpty) {
    matches = all
        .where((i) => i.value.toLowerCase().contains(needle!.toLowerCase()))
        .toList();
  }
  if (matches.isEmpty) {
    return (
      point: null,
      item: null,
      error: 'no visible $kind matching "$needle"',
    );
  }
  final index = int.tryParse(params['index'] ?? '0') ?? 0;
  if (index >= matches.length) {
    return (
      point: null,
      item: null,
      error: 'only ${matches.length} match(es) for $kind "$needle"',
    );
  }
  final item = matches[index];
  return (point: item.rect.center, item: item, error: null);
}

// ---------------------------------------------------------------------------
// Waiting for the UI to settle
// ---------------------------------------------------------------------------

/// Waits until no frame has been scheduled for [quiet] ms, or [timeout].
Future<int> _settle({int quiet = 120, int timeout = 5000}) async {
  final sw = Stopwatch()..start();
  var frames = 0;
  while (sw.elapsedMilliseconds < timeout) {
    if (SchedulerBinding.instance.hasScheduledFrame) {
      // Bounded: if the embedder stops delivering frames (window hidden or
      // minimised) this must not hang the whole extension call.
      await SchedulerBinding.instance.endOfFrame.timeout(
        const Duration(milliseconds: 750),
        onTimeout: () {},
      );
      frames++;
      continue;
    }
    await Future<void>.delayed(Duration(milliseconds: quiet));
    if (!SchedulerBinding.instance.hasScheduledFrame) return frames;
  }
  return frames;
}

// ---------------------------------------------------------------------------
// Extensions
// ---------------------------------------------------------------------------

developer.ServiceExtensionResponse _ok(Map<String, Object?> body) =>
    developer.ServiceExtensionResponse.result(jsonEncode(body));

developer.ServiceExtensionResponse _err(String message) =>
    developer.ServiceExtensionResponse.error(
      developer.ServiceExtensionResponse.extensionError,
      message,
    );

/// What currently owns the keyboard, for `dump`. Typing that "goes nowhere"
/// is nearly always this: the primary focus is a scope (nothing focusable
/// holds it) so key events never reach the panel handler that would route
/// them. Reported as the focused node's debug label, else the widget type of
/// the element it is attached to.
String _focusDescription() {
  final node = FocusManager.instance.primaryFocus;
  if (node == null) return 'none';
  final label = node.debugLabel;
  if (label != null && label.isNotEmpty) return label;
  final ctx = node.context;
  final widget = ctx?.widget;
  final kind = node is FocusScopeNode ? 'scope' : 'node';
  return '$kind ${widget?.runtimeType ?? node.runtimeType}';
}

Future<developer.ServiceExtensionResponse> _dump(
  String method,
  Map<String, String> params,
) async {
  await _settle(timeout: 1000);
  final size = _viewSize();
  final items = _inventory();
  final kinds = params['kinds']?.split(',');
  return _ok({
    'size': [size.width.round(), size.height.round()],
    'focus': _focusDescription(),
    'items': [
      for (final i in items)
        if (kinds == null || kinds.contains(i.kind)) i.toJson(),
    ],
  });
}

Future<developer.ServiceExtensionResponse> _settleExt(
  String method,
  Map<String, String> params,
) async {
  final frames = await _settle(
    timeout: int.tryParse(params['timeout'] ?? '') ?? 5000,
  );
  return _ok({'frames': frames});
}

/// Runs from the last tap or typed text, so `wait` can say how long after it
/// something came on screen.
final _sinceInput = Stopwatch()..start();

/// Waits for a target to come on screen (or, with `gone=true`, to leave it)
/// and answers how many milliseconds after the last tap or typing that was.
/// `tap … settle=false` returns at the click, which leaves the wait to this.
Future<developer.ServiceExtensionResponse> _wait(
  String method,
  Map<String, String> params,
) async {
  final timeout = int.tryParse(params['timeout'] ?? '') ?? 30000;
  final gone = params['gone'] == 'true';
  final sw = Stopwatch()..start();
  while (sw.elapsedMilliseconds < timeout) {
    if ((_resolve(params).error == null) != gone) {
      return _ok({'ms': _sinceInput.elapsedMilliseconds});
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
  return _err('still waiting after $timeout ms');
}

/// The times the app stopped answering since the last call, in milliseconds:
/// a timer due every 4 ms measures how late it runs, so work of any kind on
/// the main isolate shows, drawn or not. The first call starts the timer.
/// Run the driver with `--profile` for numbers a user would see.
Future<developer.ServiceExtensionResponse> _stalls(
  String method,
  Map<String, String> params,
) async {
  final over = int.tryParse(params['over'] ?? '') ?? 50;
  final late = [
    for (final ms in _late)
      if (ms >= over) ms,
  ]..sort((a, b) => b.compareTo(a));
  _late.clear();
  _tick ??= Timer.periodic(const Duration(milliseconds: 4), (_) {
    final ms = _sinceTick.elapsedMilliseconds;
    _sinceTick.reset();
    if (ms > 16) _late.add(ms);
  });
  _sinceTick
    ..reset()
    ..start();
  return _ok({
    'worst': late.firstOrNull ?? 0,
    'stalls': late.take(20).toList(),
    'rssMiB': ProcessInfo.currentRss >> 20,
  });
}

Timer? _tick;
final _sinceTick = Stopwatch();
final _late = <int>[];

int _pointerId = 100;

/// A device id the embedder never uses, so the synthetic mouse never shares
/// MouseTracker state with the real one. Never send a PointerAddedEvent for
/// it: MouseTracker asserts if a device is "added" twice, and a hover event
/// on an unknown device creates its state anyway.
const int _syntheticMouse = 4242;

Future<void> _pointerTap(Offset at, {bool secondary = false}) async {
  final binding = GestureBinding.instance;
  final pointer = _pointerId++;
  final buttons = secondary ? kSecondaryMouseButton : kPrimaryMouseButton;
  binding.handlePointerEvent(
    PointerHoverEvent(
      position: at,
      kind: PointerDeviceKind.mouse,
      device: _syntheticMouse,
    ),
  );
  await _settle(quiet: 30, timeout: 500);
  binding.handlePointerEvent(
    PointerDownEvent(
      position: at,
      kind: PointerDeviceKind.mouse,
      device: _syntheticMouse,
      pointer: pointer,
      buttons: buttons,
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 60));
  _sinceInput.reset();
  binding.handlePointerEvent(
    PointerUpEvent(
      position: at,
      kind: PointerDeviceKind.mouse,
      device: _syntheticMouse,
      pointer: pointer,
    ),
  );
}

Future<developer.ServiceExtensionResponse> _tap(
  String method,
  Map<String, String> params,
) async {
  final r = _resolve(params);
  if (r.error != null) return _err(r.error!);
  final at = r.point!;
  final taps = int.tryParse(params['count'] ?? '1') ?? 1;
  for (var i = 0; i < taps; i++) {
    await _pointerTap(at, secondary: params['button'] == 'secondary');
    if (taps > 1) {
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
  }
  final frames = params['settle'] == 'false' ? 0 : await _settle();
  return _ok({
    'tapped': r.item?.toJson() ?? {'x': at.dx, 'y': at.dy},
    'frames': frames,
  });
}

/// Scrolls the lists around a target until it is in sight, as a player would
/// with the wheel. A row that is not built yet is looked for down each list.
Future<developer.ServiceExtensionResponse> _show(
  String method,
  Map<String, String> params,
) async {
  Element? find() => _resolve(params, hidden: true).item?.element;
  var element = find();
  final lists = [
    if (element == null)
      for (final list in _lists())
        if (list.position.hasContentDimensions) list.position,
  ];
  for (final list in lists) {
    final from = list.pixels;
    // Far enough for a long game or a side panel, not for a whole database.
    for (var page = 0; page < 40 && element == null; page++) {
      final at = page * list.viewportDimension;
      list.jumpTo(math.min(at, list.maxScrollExtent));
      await _settle(quiet: 20);
      element = find();
      if (at >= list.maxScrollExtent) break;
    }
    if (element != null) break;
    list.jumpTo(from);
  }
  if (element == null || !element.mounted) return _err('nothing like that');
  await Scrollable.ensureVisible(element, alignment: 0.5);
  await _settle();
  final r = _resolve(params);
  return r.error == null ? _ok({'shown': r.item?.toJson()}) : _err(r.error!);
}

Future<developer.ServiceExtensionResponse> _scroll(
  String method,
  Map<String, String> params,
) async {
  final r = _resolve(params);
  if (r.error != null) return _err(r.error!);
  final at = r.point!;
  final dx = double.tryParse(params['dx'] ?? '0') ?? 0;
  final dy = double.tryParse(params['dy'] ?? '300') ?? 300;
  // Mouse-wheel semantics: desktop ScrollBehavior ignores mouse drags, so a
  // PointerScrollEvent is the input a scrollable will actually honour.
  GestureBinding.instance.handlePointerEvent(
    PointerHoverEvent(
      position: at,
      kind: PointerDeviceKind.mouse,
      device: _syntheticMouse,
    ),
  );
  GestureBinding.instance.handlePointerEvent(
    PointerScrollEvent(
      position: at,
      scrollDelta: Offset(dx, dy),
      device: _syntheticMouse,
    ),
  );
  final frames = await _settle();
  return _ok({
    'scrolled': [dx, dy],
    'frames': frames,
  });
}

/// Presses the primary button at the resolved point, moves it by `dx`,`dy`
/// in a few steps and lets go: what a pane divider or a dragged piece needs,
/// which a wheel event cannot give.
Future<developer.ServiceExtensionResponse> _drag(
  String method,
  Map<String, String> params,
) async {
  final r = _resolve(params);
  if (r.error != null) return _err(r.error!);
  final from = r.point!;
  final dx = double.tryParse(params['dx'] ?? '0') ?? 0;
  final dy = double.tryParse(params['dy'] ?? '0') ?? 0;
  final buttons = params['button'] == 'secondary'
      ? kSecondaryMouseButton
      : kPrimaryMouseButton;
  final binding = GestureBinding.instance;
  final pointer = _pointerId++;
  binding.handlePointerEvent(
    PointerHoverEvent(
      position: from,
      kind: PointerDeviceKind.mouse,
      device: _syntheticMouse,
    ),
  );
  await _settle(quiet: 30, timeout: 500);
  binding.handlePointerEvent(
    PointerDownEvent(
      position: from,
      kind: PointerDeviceKind.mouse,
      device: _syntheticMouse,
      pointer: pointer,
      buttons: buttons,
    ),
  );
  const steps = 8;
  var at = from;
  for (var i = 1; i <= steps; i++) {
    final next = from + Offset(dx * i / steps, dy * i / steps);
    binding.handlePointerEvent(
      PointerMoveEvent(
        position: next,
        delta: next - at,
        kind: PointerDeviceKind.mouse,
        device: _syntheticMouse,
        pointer: pointer,
        buttons: buttons,
      ),
    );
    at = next;
    await Future<void>.delayed(const Duration(milliseconds: 16));
  }
  binding.handlePointerEvent(
    PointerUpEvent(
      position: at,
      kind: PointerDeviceKind.mouse,
      device: _syntheticMouse,
      pointer: pointer,
    ),
  );
  final frames = await _settle();
  return _ok({
    'dragged': {
      'from': [from.dx, from.dy],
      'to': [at.dx, at.dy],
    },
    'frames': frames,
  });
}

const _keys = {
  'Escape': (PhysicalKeyboardKey.escape, LogicalKeyboardKey.escape),
  'Enter': (PhysicalKeyboardKey.enter, LogicalKeyboardKey.enter),
  'Space': (PhysicalKeyboardKey.space, LogicalKeyboardKey.space),
  'Tab': (PhysicalKeyboardKey.tab, LogicalKeyboardKey.tab),
  'Up': (PhysicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowUp),
  'Down': (PhysicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown),
  'Left': (PhysicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowLeft),
  'Right': (PhysicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight),
  'Home': (PhysicalKeyboardKey.home, LogicalKeyboardKey.home),
  'End': (PhysicalKeyboardKey.end, LogicalKeyboardKey.end),
};

/// The key of one [character], as a keyboard would have typed it.
(PhysicalKeyboardKey, LogicalKeyboardKey) _keyOf(String character) => (
  PhysicalKeyboardKey(character.codeUnitAt(0)),
  LogicalKeyboardKey(character.toLowerCase().codeUnitAt(0)),
);

/// Presses and releases one of [_keys], or the key of one character, where
/// the keyboard's focus is.
Future<developer.ServiceExtensionResponse> _press(
  String method,
  Map<String, String> params,
) async {
  final name = params['name'] ?? '';
  final character = name.length == 1 ? name : null;
  final keys = character == null ? _keys[name] : _keyOf(character);
  if (keys == null) {
    return _err('name= is one character or one of ${_keys.keys.join(', ')}');
  }
  final (physical, logical) = keys;
  final at = Duration(
    milliseconds: DateTime.now().millisecondsSinceEpoch % (1 << 31),
  );
  _sinceInput.reset();
  for (final event in [
    KeyDownEvent(
      physicalKey: physical,
      logicalKey: logical,
      character: character,
      timeStamp: at,
    ),
    KeyUpEvent(physicalKey: physical, logicalKey: logical, timeStamp: at),
  ]) {
    HardwareKeyboard.instance.handleKeyEvent(event);
    // The focused widget hears of keys through this handler, which has no
    // replacement a program can call.
    // ignore: deprecated_member_use
    final focus = ServicesBinding.instance.keyEventManager.keyMessageHandler;
    // ignore: deprecated_member_use
    focus?.call(KeyMessage([event], null));
  }
  final frames = params['settle'] == 'false' ? 0 : await _settle();
  return _ok({'pressed': name, 'frames': frames});
}

/// Asks for a window of `width` by `height` and waits until it has it.
Future<developer.ServiceExtensionResponse> _resize(
  String method,
  Map<String, String> params,
) async {
  final width = double.tryParse(params['width'] ?? '');
  final height = double.tryParse(params['height'] ?? '');
  if (width == null || height == null) return _err('width= and height=');
  final size = Size(width, height);
  await windowManager.setSize(size);
  final sw = Stopwatch()..start();
  while (_viewSize() != size) {
    if (sw.elapsedMilliseconds > 5000) {
      return _err('the window stayed at ${_viewSize()}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }
  final frames = await _settle();
  return _ok({'width': width, 'height': height, 'frames': frames});
}

EditableTextState? _editableUnder(Element el) {
  EditableTextState? found;
  void visit(Element e) {
    if (found != null) return;
    if (e is StatefulElement && e.state is EditableTextState) {
      found = e.state as EditableTextState;
      return;
    }
    e.visitChildren(visit);
  }

  visit(el);
  return found;
}

Future<developer.ServiceExtensionResponse> _type(
  String method,
  Map<String, String> params,
) async {
  final text = params['text'];
  if (text == null) return _err('text= is required');
  EditableTextState? state;
  if (params.keys.any(
    (k) => const ['text_target', 'key', 'field', 'tooltip'].contains(k),
  )) {
    // `text=` is the payload, so the target text (if any) comes as
    // text_target= to avoid the clash.
    final targetParams = Map<String, String>.from(params)..remove('text');
    if (targetParams.containsKey('text_target')) {
      targetParams['text'] = targetParams.remove('text_target')!;
    }
    final r = _resolve(targetParams);
    if (r.error != null) return _err(r.error!);
    state = _editableUnder(r.item!.element);
    if (state == null) return _err('target has no text field under it');
  } else {
    // Focused field, else the first visible one.
    final fields = _inventory().where((i) => i.kind == 'field').toList();
    for (final f in fields) {
      final s = _editableUnder(f.element);
      if (s != null && s.widget.focusNode.hasFocus) {
        state = s;
        break;
      }
    }
    state ??= fields.isEmpty ? null : _editableUnder(fields.first.element);
    if (state == null) return _err('no text field on screen');
  }
  if (!state.widget.focusNode.hasFocus) {
    state.widget.focusNode.requestFocus();
    await _settle(timeout: 1000);
  }
  final value = params['append'] == 'true'
      ? '${state.textEditingValue.text}$text'
      : text;
  _sinceInput.reset();
  state.updateEditingValue(
    TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    ),
  );
  if (params['submit'] == 'true') {
    await _settle(timeout: 500);
    state.performAction(TextInputAction.done);
  }
  final frames = params['settle'] == 'false' ? 0 : await _settle();
  return _ok({'text': value, 'frames': frames});
}

Future<developer.ServiceExtensionResponse> _screenshot(
  String method,
  Map<String, String> params,
) async {
  final path = params['path'];
  if (path == null) return _err('path= is required');
  await _settle(timeout: 2000);
  final view = RendererBinding.instance.renderViews.first;
  final layer = view.debugLayer;
  if (layer is! OffsetLayer) {
    return _err('no root layer yet (nothing painted?)');
  }
  final dpr = view.flutterView.devicePixelRatio;
  // The root TransformLayer already scales by the device pixel ratio, so
  // ask for bounds in physical pixels at pixelRatio 1.
  final bounds =
      Offset.zero & Size(view.size.width * dpr, view.size.height * dpr);
  final image = await layer.toImage(bounds);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  final width = image.width;
  final height = image.height;
  image.dispose();
  if (bytes == null) return _err('PNG encode failed');
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(bytes.buffer.asUint8List());
  return _ok({'path': path, 'width': width, 'height': height});
}
