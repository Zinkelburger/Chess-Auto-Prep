import 'package:flutter/foundation.dart';

import '../workspace/document/session_results.dart';
import '../workspace/workspace.dart';

/// What `Read | Edit` at the foot of the card does to the document in the
/// modes that have it: the PGN Viewer, Study and Repertoires.
/// Reading, what is done on the board is held off the file until saved;
/// editing, every change is written as it is made, the held ones first. A
/// file this app may not write holds edits either way, for Save to place.
/// Such a file, and one with edits held, comes up on Read: Edit chosen means
/// that what is done is written.
///
/// Each mode has one, at work between [enter] and [leave]; the window keeps
/// the side each mode was left on.
final class ReadEdit {
  ReadEdit(this._workspace, this.editing, {required this._say});

  final Workspace _workspace;

  /// Whether the mode on screen is on Edit.
  final ValueNotifier<bool> editing;
  final void Function(String sentence) _say;

  /// The document last seen, and whether one that is only read turned the card
  /// to Read: the next that can be written is on Edit again.
  int? _seen;
  bool _turned = false;

  /// What the side of the switch the mode is on does with an edit.
  HandEdits get handEdits =>
      editing.value && _workspace.session.readOnly == null
      ? HandEdits.edit
      : HandEdits.held;

  void enter() {
    editing.addListener(_switched);
    _workspace.session.addListener(_hold);
    _seen = null;
    _hold();
  }

  /// Held edits stay held, whatever the next mode does with its own.
  void leave() {
    editing.removeListener(_switched);
    _workspace.session.removeListener(_hold);
  }

  /// Turning to Edit writes what reading held: the switch is the user
  /// saying they want what is on screen. Another mode or document coming
  /// up never does, so its edits are not written by arriving.
  void _switched() {
    _turned = false;
    final session = _workspace.session;
    if (editing.value &&
        session.readOnly == null &&
        session.hasHeldEdits &&
        !session.keepHeld()) {
      // Edit writes every change, which the file cannot take yet: the
      // edits stay held on Read rather than be dropped.
      editing.value = false;
      _say('Stayed in Read: the file cannot take your edits yet.');
      return;
    }
    _hold();
  }

  void _hold() {
    _followDocument();
    _workspace.session.handEdits = handEdits;
    _workspace.review?.followReadEdit();
  }

  /// Another document is up. One this app may not write, or with edits held,
  /// is read: nobody has asked for its edits to be written.
  void _followDocument() {
    final session = _workspace.session;
    if (_seen == session.generation) return;
    _seen = session.generation;
    final toRead = session.readOnly != null || session.hasHeldEdits;
    if (editing.value && toRead) {
      editing.value = false;
      _turned = true;
    } else if (_turned && !toRead) {
      editing.value = true;
    }
  }
}
