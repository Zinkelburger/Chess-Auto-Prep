import 'package:flutter/foundation.dart';

import '../workspace/document/session_results.dart';
import '../workspace/workspace.dart';

/// What `Read | Edit` at the foot of the card does to the document in the
/// modes that have it: the PGN Viewer, Study and Repertoires.
/// Reading, what is done on the board is held off the file until saved;
/// editing, every change is written as it is made, the held ones first. A
/// file this app may not write holds edits either way, for Save to place.
/// A document that comes up with edits held is read, so that Edit always
/// means that what is done is written.
///
/// Each mode has one, at work between [enter] and [leave]; the window keeps
/// the side each mode was left on.
final class ReadEdit {
  ReadEdit(this._workspace, this.editing, {required this._say});

  final Workspace _workspace;

  /// Whether the mode on screen is on Edit.
  final ValueNotifier<bool> editing;
  final void Function(String sentence) _say;

  /// The document last seen, and whether its held edits turned the card to
  /// Read: the next document without any is on Edit again.
  int? _seen;
  bool _turnedForHeld = false;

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
    _turnedForHeld = false;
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

  /// Another document is up. Edits held on it would have to be written or
  /// put in doubt on Edit, and nobody asked for either.
  void _followDocument() {
    final session = _workspace.session;
    if (_seen == session.generation) return;
    _seen = session.generation;
    if (session.readOnly != null) return;
    if (editing.value && session.hasHeldEdits) {
      editing.value = false;
      _turnedForHeld = true;
    } else if (_turnedForHeld && !session.hasHeldEdits) {
      editing.value = true;
    }
  }
}
