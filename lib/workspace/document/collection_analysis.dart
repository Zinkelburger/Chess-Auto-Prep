import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../chess/lichess_game_link.dart';
import '../../chess/pgn/analysis_board.dart';
import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/game_tree.dart' show NodePath;
import '../../engines/engine_supervisor.dart';
import '../../storage/pgn_document_store.dart';
import '../analysis/engine_analysis.dart';
import '../latest.dart';
import 'document_actions.dart';
import 'document_history.dart';
import 'document_saver.dart';
import 'document_session.dart';

/// A scratch game inside its source collection. The source session never
/// changes, so its game list, filters, draft and file tab remain in place.
/// Each source game keeps its own analysis and undo history for this window.
final class CollectionAnalysis extends ChangeNotifier {
  CollectionAnalysis({
    required this.source,
    required PgnDocumentStore store,
    required Future<EngineStart> Function() launch,
    required this.sourceEngine,
    required int multiPv,
  }) {
    saver = DocumentSaver(store);
    session = DocumentSession(store, saver);
    engine = EngineAnalysis(session, launch, multiPv: multiPv);
    engine.pause(this, 'Analysis tab is hidden');
    source.anyChange.addListener(_followSource);
  }

  final DocumentSession source;
  final EngineAnalysis sourceEngine;
  late final DocumentSaver saver;
  late final DocumentSession session;
  late final EngineAnalysis engine;
  final _pages = <Object, KeptBoard>{};

  /// Read or Edit on this scratch board, apart from the source's: turning
  /// it on here must not write what the source holds. A new copy starts as
  /// the source was; a kept one comes back as it was left.
  final editing = ValueNotifier(false);
  final _editingOf = <Object, bool>{};
  Object? _key;
  final _shows = Latest();
  bool _disposed = false;
  bool active = false;

  Object get _sourceKey => (source.source ?? source.analysisPage, source.game);

  void _followSource() {
    if (_key != _sourceKey) hide();
  }

  /// Reopen this game's scratch work, or copy its complete game at the
  /// current cursor, including variations, annotations and a comment preview.
  Future<bool> show({bool startEditing = false}) async {
    if (_disposed || source.shownTo != null) return false;
    source.snapshot();
    final key = _sourceKey;
    final ticket = _shows.begin();
    final cursor = source.cursor.value;
    final side = source.orientation;
    final preview = source.cursor.commentLine.value;
    var page = _pages[key];
    final created = page == null;
    // The tab says Analysis already, so what is played or taken back before
    // the copy is up is not the source's.
    source.copyOut();
    try {
      if (page == null) {
        final chapter = withSide(
          await readChapter(name: analysisBoardName, text: gameText(source)),
          side,
        );
        if (ticket.overtaken || key != _sourceKey) return false;
        page = KeptBoard(chapter)..cursor = cursor;
        _pages[key] = page;
      }
      if (!await session.restoreAnalysisPage(page) ||
          ticket.overtaken ||
          key != _sourceKey) {
        return false;
      }
    } finally {
      source.copiedOut();
    }
    if (preview != null && created) {
      for (final move in preview.moves.take(preview.at + 1)) {
        session.playMove(move.uci);
      }
    }
    if (_key case final shown? when active) _editingOf[shown] = editing.value;
    editing.value = created ? startEditing : _editingOf[key] ?? startEditing;
    _key = key;
    active = true;
    sourceEngine.pause(this, 'Analysis tab is on the board');
    engine.resume(this);
    notifyListeners();
    unawaited(engine.enable());
    return true;
  }

  /// Paste stays in this scratch game and cannot replace the source file.
  /// [text] is seen from the side and at the move of the [link] it came
  /// from, when it came from one. Answers why nothing was pasted, or null.
  Future<String?> paste(
    String text, {
    bool positionOnly = false,
    LichessGameLink? link,
  }) async {
    switch (positionOnly
        ? pastedPosition(text)
        : pastedBoard(text, side: link?.side ?? session.orientation)) {
      case PasteRefused(:final reason):
        return reason;
      case PastedBoard(:final chapter):
        await put(link == null ? chapter : withSide(chapter, link.side));
        if (link?.ply case final ply? when active) {
          session.cursor.goTo(NodePath.of(List.filled(ply, 0)));
        }
        return null;
    }
  }

  /// [board] as this game's scratch work, in place of what it was.
  Future<void> put(Chapter board) async {
    final key = _sourceKey;
    final ticket = _shows.begin();
    if (!await session.showAnalysisBoard(board) ||
        ticket.overtaken ||
        key != _sourceKey) {
      return;
    }
    _pages[key] = session.analysisPage;
  }

  void hide() {
    _shows.cancel();
    if (!active) return;
    if (_key case final shown?) _editingOf[shown] = editing.value;
    // The same page is reused on return; capture even if no other page is shown.
    session.snapshot();
    session.analysisPage
      ..chapter = session.chapter!
      ..cursor = session.cursor.value;
    active = false;
    engine.pause(this, 'Analysis tab is hidden');
    sourceEngine.resume(this);
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _shows.close();
    hide();
    source.anyChange.removeListener(_followSource);
    editing.dispose();
    engine.dispose();
    session.dispose();
    saver.dispose();
    super.dispose();
  }
}
