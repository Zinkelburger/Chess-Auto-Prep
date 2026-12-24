import 'package:flutter/widgets.dart';

/// Where a list with a search over it is scrolled to: what a search finds
/// shows from its start, and with the search cleared the list is back where
/// it was before.
final class SearchedScroll {
  final controller = ScrollController();

  /// Where the list was when the search began; null with nothing searched.
  double? _before;

  /// To call with the words searched, once the list has been told of them.
  void searched(String words) {
    final searching = words.trim().isNotEmpty;
    final now = controller.hasClients ? controller.offset : 0.0;
    if (searching) _before ??= now;
    final to = searching ? 0.0 : _before;
    if (!searching) _before = null;
    if (to == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!controller.hasClients) return;
      controller.jumpTo(to.clamp(0, controller.position.maxScrollExtent));
    });
  }

  void dispose() => controller.dispose();
}
