import 'dart:async';

import 'package:flutter/foundation.dart';

import '../storage/saved_place.dart';
import '../storage/settings_store.dart';
import '../workspace/document/document_session.dart';
import 'mode.dart';
import 'workspace_requests.dart';

/// Keeps where the window is — the mode, the file on the board and the
/// person open in Players — and the files in its tabs in the settings, so the
/// next launch opens there ([WorkspaceRequests.resume]) with those tabs
/// ([DocumentTabs.bringBack]).
/// Written when the place changes, not on every move within a game; a step
/// to another game of the same file waits for the stepping to stop
/// ([gameSettle]), so holding ↓ through a file writes once.
final class PlaceMemory {
  PlaceMemory({
    required this.settings,
    required this.requests,
    required this.session,
  });

  final SettingsStore settings;
  final WorkspaceRequests requests;
  final DocumentSession session;
  SavedPlace? _kept;
  List<SavedPlace> _tabs = const [];
  bool _watching = false;
  Timer? _settling;

  /// How long a new game of the same file waits before it is written.
  static const gameSettle = Duration(seconds: 1);

  /// Starts keeping the place, from the one the launch resumed.
  void start() {
    if (_watching) return;
    _watching = true;
    _kept = settings.value.lastPlace;
    _tabs = settings.value.openTabs;
    requests.addListener(_changed);
    requests.documents.tabs.addListener(_changed);
    session.anyChange.addListener(_changed);
    // A player found gone before the watch began is let go now; the rest of
    // the place stays as the last run left it.
    final kept = _kept;
    final player = requests.place.player;
    if (kept != null && kept.player != player) {
      // Left on the board of someone gone, Players is on its list.
      final onList = player == null && Mode.kept(kept.mode)?.page == false;
      _kept = SavedPlace(
        mode: onList && requests.onPage ? requests.place.mode : kept.mode,
        path: kept.path,
        board: kept.board,
        section: kept.section,
        game: kept.game,
        player: player,
      );
      unawaited(settings.update(settings.value.copyWith(lastPlace: _kept)));
    }
    // A file found gone is not looked for again.
    final tabs = requests.documents.files;
    if (listEquals(tabs, _tabs)) return;
    _tabs = tabs;
    unawaited(settings.update(settings.value.copyWith(openTabs: tabs)));
  }

  void _changed() {
    final place = requests.place;
    final tabs = requests.documents.files;
    final kept = _kept;
    _settling?.cancel();
    if (place == kept && listEquals(tabs, _tabs)) return;
    final sameFile =
        kept != null &&
        place.mode == kept.mode &&
        place.path == kept.path &&
        place.board == kept.board &&
        place.section == kept.section &&
        place.player == kept.player &&
        listEquals(_files(tabs), _files(_tabs));
    _settling = sameFile ? Timer(gameSettle, flush) : null;
    if (!sameFile) flush();
  }

  static List<Object> _files(List<SavedPlace> tabs) => [
    for (final tab in tabs) (tab.path, tab.board, tab.section, tab.mode),
  ];

  /// Writes the place now, rather than when the stepping stops: the window
  /// is closing or losing focus.
  void flush() {
    _settling?.cancel();
    _settling = null;
    if (!_watching) return;
    final place = requests.place;
    final tabs = requests.documents.files;
    if (place == _kept && listEquals(tabs, _tabs)) return;
    _kept = place;
    _tabs = tabs;
    unawaited(
      settings.update(
        settings.value.copyWith(lastPlace: place, openTabs: tabs),
      ),
    );
  }

  void dispose() {
    _settling?.cancel();
    if (!_watching) return;
    _watching = false;
    requests.removeListener(_changed);
    requests.documents.tabs.removeListener(_changed);
    session.anyChange.removeListener(_changed);
  }
}
