import 'dart:async';

import 'package:flutter/foundation.dart';

import '../features/my_games/puzzle_trainer.dart';
import '../features/trainer/trainer.dart';
import '../workspace/document/document_session.dart';
import 'mode.dart';
import 'workspace_requests.dart';

/// Keeps a sitting beside its controls: in Repertoires on Train, or in
/// Study, wherever it was started, with the Train tab open. Anywhere else
/// the board would go on showing the lesson and taking moves for it with
/// nothing to answer or leave it by, so the sitting pauses.
final class SittingInView {
  SittingInView({
    required this._trainer,
    required this._requests,
    required this._trainTabOpen,
  }) {
    for (final owner in _owners) {
      owner.addListener(check);
    }
  }

  final Trainer _trainer;
  final WorkspaceRequests _requests;

  /// Whether the mode on screen has its Train tab open: the tabs are the
  /// shell's, one set per mode.
  final bool Function() _trainTabOpen;

  /// Where the sitting runs, while one does: the mode, and whether that is
  /// Repertoires on Train.
  (Mode, bool)? _mode;
  (Mode, bool) get _here => (_requests.mode, _requests.training);
  bool _wasSuspended = false;

  List<Listenable> get _owners => [_trainer, _requests];

  /// Suspends the sitting out of view; returning offers explicit Resume.
  void check() {
    if (_trainer.lesson == null) {
      _mode = null;
      _wasSuspended = false;
      return;
    }
    final suspended = _trainer.lesson!.suspended;
    if (_wasSuspended && !suspended) _mode = _here;
    _wasSuspended = suspended;
    final mode = _mode ??= _here;
    if (_here != mode || !_trainTabOpen()) _trainer.suspend();
  }

  void dispose() {
    for (final owner in _owners) {
      owner.removeListener(check);
    }
  }
}

/// Keeps a puzzle on the board only while My games is on its puzzles.
/// Anywhere else the board would go on judging the moves made on it, Space
/// would show its answer and the arrows walk the puzzles, with nothing on
/// screen to say so; so it is put down, and the sitting waits.
///
/// The set's games hold the answers, so while one is on the board of My
/// games with no puzzle up — before a sitting, after its recap, on the way
/// to a game — it shows no further than where it stands.
final class PuzzleInView {
  PuzzleInView({
    required this._puzzles,
    required this._requests,
    required this._session,
  }) {
    for (final owner in _owners) {
      owner.addListener(check);
    }
    _tabs.addListener(_handedOver);
  }

  final PuzzleTrainer _puzzles;
  final WorkspaceRequests _requests;
  final DocumentSession _session;
  bool _puzzling = false;
  bool _hidden = false;
  bool _disposed = false;

  /// The trainer hears the session first, so a set game that arrives is a
  /// puzzle by the time this looks at it.
  List<Listenable> get _owners => [_puzzles, _requests, _session];
  Listenable get _tabs => _requests.documents.tabs;

  /// Whether the puzzles are on the board as My games shows them, not as a
  /// file read in another mode.
  bool get _setUp =>
      _requests.myGames.isSet(_session.source) &&
      _requests.documents.modeOnBoard == Mode.myGames;

  /// Puts the puzzle down when the mode or its part changed. A sitting with
  /// no puzzle up is parked too, so a set game opened in another mode is not
  /// taken for the next puzzle.
  void check() {
    final puzzling = _requests.myGames.puzzling;
    if (!puzzling && (_puzzles.up != null || _puzzles.run != null)) {
      _puzzles.putDown();
    }
    final arrived = puzzling && !_puzzling;
    _puzzling = puzzling;
    if (arrived) scheduleMicrotask(_goOn);
    _keepHidden();
  }

  /// Back on the puzzles: the sitting goes on at once when its puzzle is
  /// still on the board, and otherwise as the document comes.
  void _goOn() {
    if (_disposed || !_requests.myGames.puzzling) return;
    _setUp ? _puzzles.comeBack() : _puzzles.expect();
  }

  void _keepHidden() {
    if (_puzzles.up != null) {
      _hidden = false;
    } else if (_setUp) {
      if (_session.shownTo != null) return;
      _hidden = true;
      _session.showOnlyTo(_session.cursor.value);
    } else {
      _handedOver();
    }
  }

  /// The file read as one in another mode is shown whole; one that turns out
  /// to be My games' own while another mode is up is not.
  void _handedOver() {
    if (_setUp && _requests.mode != Mode.myGames) return _keepHidden();
    if (!_hidden || _setUp) return;
    _hidden = false;
    if (_requests.myGames.isSet(_session.source)) _session.showOnlyTo(null);
  }

  void dispose() {
    _disposed = true;
    _tabs.removeListener(_handedOver);
    for (final owner in _owners) {
      owner.removeListener(check);
    }
  }
}
