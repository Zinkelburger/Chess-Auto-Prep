import 'dart:async';
import 'dart:convert';

import '../storage/settings_store.dart';
import '../workspace/action_layout.dart';
import 'mode.dart';

/// Remembers deliberate layout changes for each board and document. File
/// navigation restores a snapshot without writing untouched defaults back.
/// A chapter with none of its own starts as its repertoire was last arranged,
/// so a tool opened once is there in the next chapter too.
final class LayoutMemory {
  LayoutMemory(this.settings, Iterable<ActionLayout> layouts)
    : _defaults = {for (final layout in layouts) layout: layout.snapshot()};
  final SettingsStore settings;
  final Map<ActionLayout, String> _defaults;
  String? _key;
  String? _latest;
  ActionLayout? _layout;
  bool _dirty = false;
  Timer? _timer;
  Completer<void>? _queued;

  /// [layout] as it was left on [path], under the [board]'s name in the
  /// settings ([Mode.boardName]); else as it was left under [before], the
  /// name of a mode since joined to it, else as the files of [among], its
  /// repertoire's folder, were last arranged.
  void select(
    String board,
    String? path,
    ActionLayout layout, {
    String? before,
    String? among,
  }) {
    final key = jsonEncode([board, path]);
    if (key == _key) return;
    flush();
    _layout?.removeListener(_changed);
    _key = key;
    _latest = among == null ? null : jsonEncode([board, among]);
    _layout = layout;
    // Not listened to yet, so restoring it is no change of the user's.
    final layouts = settings.value.workspaceLayouts;
    final saved =
        layouts[key] ?? layouts[jsonEncode([before, path])] ?? layouts[_latest];
    if (saved == null || !layout.restore(saved)) {
      layout.restore(_defaults[layout]!);
    }
    layout.addListener(_changed);
  }

  void reset() {
    final layout = _layout;
    if (layout == null) return;
    layout.restore(_defaults[layout]!);
  }

  /// The layout says nothing while it restores, so whatever it says is a
  /// change of the user's, a reset included.
  void _changed() {
    _dirty = true;
    if (_queued == null) {
      _queued = Completer<void>();
      settings.pendingWrites?.watch(this, _queued!.future);
    }
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 250), flush);
  }

  void flush() {
    _timer?.cancel();
    if (!_dirty || _key == null) return;
    _dirty = false;
    final value = settings.value;
    final now = _layout!.snapshot();
    final layouts = {...value.workspaceLayouts, _key!: now, ?_latest: now};
    final queued = _queued;
    _queued = null;
    unawaited(
      settings
          .update(value.copyWith(workspaceLayouts: layouts))
          .whenComplete(() => queued?.complete()),
    );
  }

  void dispose() {
    flush();
    _layout?.removeListener(_changed);
  }
}
