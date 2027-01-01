import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../net/chessdb_moves.dart';
import '../../net/remote_queue.dart';
import '../../storage/settings_store.dart';
import '../document/document_session.dart';
import '../latest.dart';

/// What ChessDB says of the moves at the board's position, for the column of
/// the Expectimax table.
///
/// It is a database looked up, never a search: ChessDB is told not to work on
/// what it does not know. A position is asked about once, only while a table
/// is up to show it ([watch]), once the board has rested there, and only with
/// the setting on, for it sends the position. Once ChessDB stops answering
/// there is no column until a table comes up again.
final class ChessDbScores extends ChangeNotifier {
  ChessDbScores({
    required this._session,
    required this._settings,
    required this._lookups,
    this._rest = const Duration(milliseconds: 250),
  }) {
    _session.anyChange.addListener(_follow);
    _settings.addListener(_follow);
  }

  final DocumentSession _session;
  final SettingsStore _settings;
  final RemoteQueue _lookups;

  /// How long the board stays on a position before it is asked about.
  final Duration _rest;

  final _known = <String, Map<String, int>>{};
  final _asks = Latest();
  Timer? _resting;
  ChessDbMoves? _run;
  String? _at;
  int _watching = 0;

  /// Whether there is a column for it.
  bool get shown =>
      _settings.value.expectimax.chessDbColumn && !(_run?.dropped ?? false);

  /// The moves ChessDB scores at [fen], by UCI and from White's side; null
  /// while it has not answered.
  Map<String, int>? at(Fen fen) => _known[fen.position];

  void watch() {
    if (_watching++ > 0) return;
    _run?.close();
    _run = null;
    _follow();
  }

  void unwatch() {
    if (--_watching > 0) return;
    _resting?.cancel();
    _asks.cancel();
    _at = null;
  }

  void _follow() {
    if (_watching == 0) return;
    final fen = _session.cursor.fen;
    final wanted = _settings.value.expectimax.chessDbColumn
        ? fen.position
        : null;
    if (wanted == _at) return;
    _at = wanted;
    _resting?.cancel();
    final ticket = _asks.begin();
    if (wanted == null || _known.containsKey(wanted) || !shown) return;
    _resting = Timer(_rest, () => unawaited(_ask(fen, ticket)));
  }

  Future<void> _ask(Fen fen, Ticket ticket) async {
    final run = _run ??= ChessDbMoves(_lookups.run());
    final moves = await run.movesAt(fen);
    final white = fen.whiteToMove;
    if (moves != null) {
      _known[fen.position] = {
        for (final (:uci, :cp) in moves) uci: white ? cp : -cp,
      };
    }
    if (ticket.current) notifyListeners();
  }

  @override
  void dispose() {
    _asks.close();
    _resting?.cancel();
    _run?.close();
    _session.anyChange.removeListener(_follow);
    _settings.removeListener(_follow);
    super.dispose();
  }
}
