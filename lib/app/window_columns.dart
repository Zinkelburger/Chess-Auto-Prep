import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';
import 'package:multi_split_view/multi_split_view.dart';

import '../ui/theme.dart';
import '../workspace/document/document_history.dart' show LookedAt;
import '../workspace/workspace.dart';
import 'mode.dart';
import 'workspace_requests.dart';

/// The columns of the window, left to right.
enum WindowPane { list, workspace }

/// Which columns the window puts side by side and how wide they are: the
/// mode's list (or the Traps in its place) and the workspace filling the
/// rest. While a repertoire chapter is open its outline is a second page of
/// the list column, at every window width.
///
/// The user drags the divider; the list column goes when hidden and comes
/// back as wide as it was. The areas are the same objects for the life of the
/// window: the split view keys each pane by its area, and a pane rebuilt from
/// a new area loses what it had open.
///
/// Notifies when the user shows or hides something — the list, the
/// Traps, a page of the column, a reset. The outline following the
/// chapter only sets the split view's areas, which redraws the columns itself.
final class WindowColumns extends ChangeNotifier {
  WindowColumns({required this.requests, required this.workspace});

  final WorkspaceRequests requests;
  final Workspace workspace;

  final controller = MultiSplitViewController();
  final _list = Area(
    data: WindowPane.list,
    size: listColumnWidth,
    min: paneMinWidth,
  );
  final _playerList = Area(
    data: WindowPane.list,
    size: playerColumnWidth,
    min: playerColumnWidth,
  );
  final _workspace = Area(data: WindowPane.workspace, flex: 1);

  /// How wide all the columns are together, as last laid out.
  double _width = double.infinity;

  /// The page of the list column on screen while the outline shares it: 0 the
  /// list, 1 the outline.
  int page = 1;

  /// Whether the outline is there, as the second page of the list column.
  bool outlineShown = false;
  bool listShown = true;

  /// Whether the user has the Traps in the list column in place of the mode's
  /// own list. One switch for every mode: the finds are the same wherever
  /// they are looked at.
  bool _trapsAsked = false;

  /// The page of the column that was up before the Traps.
  int _pageBefore = 1;

  /// Whether the list column has the Traps: asked for, or while the board has
  /// a line looked at from them, when a list of chapters is no way back. The
  /// opening books or the deleted chapters asked for over such a line have
  /// the column until closed.
  bool get trapsShown => _trapsAsked || lookedAt != null && !_listTaken;

  bool get _listTaken =>
      requests.mode == Mode.repertoires && requests.listTaken;

  /// What the board on screen is looked at for, if anything.
  LookedAt? get lookedAt => workspace.session.lookedAt;

  /// [trapsShown] and [lookedAt] as last put on screen.
  (bool, LookedAt?) _trapsWere = (false, null);

  bool _disposed = false;

  /// The Traps are in the list column and the column is out.
  bool get trapsUp => listShown && trapsShown;

  /// The Traps are in front of the user, so ↓ and ↑ walk them.
  bool get walksTraps => trapsUp && (!outlineShown || page == 0);

  /// The outline is a repertoire chapter's lines, so it is there only when
  /// a chapter that is a whole file is open. A study chapter is one game of
  /// its file, its chapters are already in its own left column, and the line
  /// operations do not mean the same thing there — so it has no outline,
  /// whichever mode the user switches to.
  bool get wantsOutline =>
      (requests.mode == Mode.repertoires) &&
      workspace.session.source != null &&
      workspace.session.game == null;

  /// Puts the outline in or takes it out as the mode on screen wants, and
  /// the mode's list column with it.
  void arrangeForMode() {
    outlineShown = wantsOutline;
    arrange();
  }

  /// Puts the outline's page in or takes it out when the open chapter
  /// changes what is wanted. The list keeps its width and whatever it has
  /// open. The Traps come and go with a line looked at from them.
  void followOutline() {
    if ((trapsShown, lookedAt) != _trapsWere) notifyListeners();
    if (wantsOutline == outlineShown) return;
    outlineShown = wantsOutline;
    arrange();
  }

  @override
  void notifyListeners() {
    _trapsWere = (trapsShown, lookedAt);
    super.notifyListeners();
  }

  void arrange() {
    controller.areas = [
      if (listShown) requests.mode == Mode.players ? _playerList : _list,
      _workspace,
    ];
    keepWorkspaceRoom();
  }

  /// Holds the list to what leaves the workspace its board and the card
  /// beside it. The split view takes no least width for the column that fills
  /// the rest, so the list has a most: it is worked out again when the window
  /// changes and as the divider is taken up.
  void keepWorkspaceRoom() {
    if (_disposed || !_width.isFinite) return;
    final list = controller.areas.firstOrNull;
    if (list == null || list == _workspace) return;
    final most = max(list.min!, _width - workspaceMinWidth - paneDividerWidth);
    if (list.size! > most) list.size = most;
    if (list.max != most) list.max = most;
  }

  /// The columns together are [width] wide.
  void fit(double width) {
    if (width == _width) return;
    _width = width;
    keepWorkspaceRoom();
  }

  void toggleList() {
    if (_disposed) return;
    listShown = !listShown;
    arrange();
    notifyListeners();
  }

  /// The Traps in the list column, or what they are in place of back; the
  /// column comes out if it was hidden.
  void toggleTraps() => trapsUp ? leaveTraps() : showTraps();

  /// The Traps in the list column, whatever was there.
  void showTraps() {
    if (_disposed || (trapsUp && page == 0)) return;
    if (!trapsShown) _pageBefore = page;
    _trapsAsked = true;
    page = 0;
    listShown = true;
    arrange();
    notifyListeners();
  }

  /// Back from the Traps to what was in the column before them, and from a
  /// line looked at to the chapter it is for, where that was left, with its
  /// own lines in the column.
  void leaveTraps() {
    if (_disposed) return;
    final from = lookedAt?.from;
    _trapsAsked = false;
    page = from == null ? _pageBefore : 1;
    workspace.finds.showEvery();
    notifyListeners();
    if (from != null) unawaited(requests.backToLookedAt());
  }

  /// The mode's own list, whatever was in the column.
  void showList() {
    if (_disposed) return;
    _trapsAsked = false;
    listShown = true;
    page = 0;
    arrange();
    notifyListeners();
  }

  void showPage(int page) {
    this.page = page;
    notifyListeners();
  }

  /// The columns as the window first had them.
  void reset() {
    page = 1;
    _list.size = listColumnWidth;
    _playerList.size = playerColumnWidth;
    listShown = true;
    arrange();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    controller.dispose();
    super.dispose();
  }
}
