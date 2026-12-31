part of 'workspace_requests.dart';

/// The requests that put an analysis board up — the one left behind, an
/// empty one, a copy of the game on the board, a line, a pasted game or
/// position — and the ones that keep it as a repertoire chapter.
///
/// A complete part of [WorkspaceRequests], whose tickets, draft question and
/// status bar they go through like every other request.
final class AnalysisRequests {
  AnalysisRequests._(this._requests);

  final WorkspaceRequests _requests;
  DocumentSession get _session => _requests._session;

  /// The analysis board as it was left, in place of the file that is up,
  /// with the same question about a draft the file never took as opening
  /// another one asks.
  /// It comes up for [mode], the one on screen unless a tab is another's.
  Future<RequestResult> analysisBoard({KeptBoard? page, Mode? mode}) =>
      _requests._ask(
        (ticket) => _analysisBoard(ticket, page: page),
        mode: mode,
      );

  /// [analysisBoard] for the request counted as [ticket], with [left] the
  /// answer to the draft question when the caller asked it.
  Future<RequestResult> _analysisBoard(
    Ticket ticket, {
    KeptBoard? page,
    Go? left,
  }) async {
    if (_session.isScratch && page == null) return const RequestDone();
    final leave = left ?? await _requests._leaving.mayLeaveDocument();
    if (ticket.overtaken || leave is! Go) return const RequestDropped();
    final shown = page == null
        ? await _session.showAnalysisBoard(null, leave.copy)
        : await _session.restoreAnalysisPage(page, leave.copy);
    if (!shown || ticket.overtaken) return const RequestDropped();
    _requests._saidCopy(leave);
    return const RequestDone();
  }

  Future<RequestResult> newEmptyAnalysis() => _requests._ask((ticket) async {
    final leave = await _requests._leavingFile();
    if (ticket.overtaken || leave == null) return const RequestDropped();
    final board = boards.analysisBoard(side: Side.white);
    return await _putUp(ticket, board, leave)
        ? const RequestDone()
        : const RequestDropped();
  });

  /// [board] up for the request counted as [ticket], and whether it is. It
  /// belongs to the mode that asked, though the empty board it took the
  /// place of may have been another's.
  /// [passing] and [lookedAt] as in [DocumentSession.showAnalysisBoard].
  Future<bool> _putUp(
    Ticket ticket,
    Chapter board,
    Go leave, {
    bool passing = false,
    LookedAt? lookedAt,
  }) async {
    final shown = await _session.showAnalysisBoard(
      board,
      leave.copy,
      passing,
      lookedAt,
      passing ? _requests.documents.passedBy : null,
    );
    if (!shown || ticket.overtaken) return false;
    if (_requests._askedFor case final mode?) _requests.documents.carry(mode);
    _requests._saidCopy(leave);
    return true;
  }

  /// A separate analysis tab with the entire current game, its variations
  /// and comments, positioned and oriented exactly like the source.
  Future<RequestResult> newAnalysisBoard() async {
    if (_session.shownTo != null) return const RequestDropped();
    return _requests._ask((ticket) async {
      _session.snapshot();
      final cursor = _session.cursor.value;
      final preview = _session.cursor.commentLine.value;
      final side = _session.orientation;
      final Go? leave;
      final bool shown;
      // The tab says Analysis from the keypress on, so nothing played or
      // taken back before the copy is up goes to the document being copied.
      _session.copyOut();
      try {
        final board = withSide(
          await readChapter(
            name: boards.analysisBoardName,
            text: gameText(_session),
          ),
          side,
        );
        if (ticket.overtaken) return const RequestDropped();
        leave = await _requests._leavingFile();
        if (ticket.overtaken || leave == null) return const RequestDropped();
        shown = await _putUp(ticket, board, leave);
      } finally {
        _session.copiedOut();
      }
      if (!shown) return const RequestDropped();
      _session.cursor.goTo(cursor);
      // A read-only line preview belongs only in the new scratch tab. Preserve
      // the full source game and insert the visible line as a variation there.
      if (preview != null) {
        for (final move in preview.moves.take(preview.at + 1)) {
          _session.playMove(move.uci);
        }
      }
      return const RequestDone();
    });
  }

  /// A line on a new analysis board, from [root] seen from [side], with the
  /// board at the position [ply] moves in: a position the searches pointed
  /// out, with the moves to it and on past it to read, play over or save.
  /// The next line looked at takes the board over while it is as it came.
  /// [lookedAt] is what it is and the chapter it is looked at for.
  Future<RequestResult> openLine({
    required Fen root,
    required List<String> sans,
    required int ply,
    required Side side,
    LookedAt? lookedAt,
  }) => _requests._ask((ticket) async {
    final leave = await _requests._leavingFile();
    if (ticket.overtaken || leave == null) return const RequestDropped();
    final board = boards.analysisBoard(side: side, root: root, sans: sans);
    if (!await _putUp(
      ticket,
      board,
      leave,
      passing: true,
      lookedAt: lookedAt,
    )) {
      return const RequestDropped();
    }
    if (_session.tree case final tree?) {
      _session.cursor.goTo(pathAlong(tree, sans.take(ply).toList()));
    }
    return const RequestDone();
  });

  /// Ctrl+V: the clipboard, taken for what it holds. A FEN, a PGN, bare
  /// moves or a Lichess game's link come up as a new analysis board, except
  /// that in Repertoires, with a chapter up, a PGN becomes a new repertoire.
  Future<RequestResult> paste() => _paste(repertoire: true);

  /// Board ▸ Paste FEN: a FEN on the clipboard, and nothing else, as a
  /// new analysis board.
  Future<RequestResult> pasteFen() => _paste(positionOnly: true);

  Future<RequestResult> _paste({
    bool positionOnly = false,
    bool repertoire = false,
  }) => _requests._ask((ticket) async {
    final text = await _requests._input.clipboard() ?? '';
    if (ticket.overtaken) return const RequestDropped();
    if (_requests._mode == Mode.bughouse) {
      return _requests._refused(
        'Bughouse pastes from Board: Paste FEN or dual FEN, or Paste moves.',
      );
    }
    if (positionOnly ? null : LichessGameLink.of(text) case final link?) {
      return _pasteLinked(ticket, link);
    }
    if (!positionOnly && LichessGameLink.isAddress(text)) {
      return _requests._refused('That link is not to a Lichess game.');
    }
    if (repertoire &&
        _requests._inLibrary &&
        !_session.isScratch &&
        text.trim().isNotEmpty &&
        boards.pastedFen(text) == null) {
      return _requests.imports._importPasted(ticket, text.trim());
    }
    switch (positionOnly
        ? boards.pastedPosition(text)
        : boards.pastedBoard(text, side: _session.orientation)) {
      case boards.PasteRefused(:final reason):
        return _requests._refused(reason);
      case boards.PastedBoard(:final chapter, :final note):
        final result = await _toBoard(ticket, chapter);
        // What the paste left out is said, not silently dropped.
        if (result is RequestDone && note != null) {
          _requests.status.say(note, problem: false);
        }
        return result;
    }
  });

  /// The game [link] leads to on a new analysis board, seen from the side
  /// and at the move the link says.
  Future<RequestResult> _pasteLinked(
    Ticket ticket,
    LichessGameLink link,
  ) async {
    final text = await linkedGame(link);
    if (ticket.overtaken) return const RequestDropped();
    if (text == null) return _requests._nothingUp(const RequestDropped());
    switch (boards.linkedBoard(text, link)) {
      case boards.PasteRefused(:final reason):
        return _requests._refused(reason);
      case boards.PastedBoard(:final chapter, :final note):
        final result = await _toBoard(ticket, chapter);
        if (result is! RequestDone) return result;
        if (link.ply case final ply?) {
          _session.cursor.goTo(NodePath.of(List.filled(ply, 0)));
        }
        if (note != null) _requests.status.say(note, problem: false);
        return result;
    }
  }

  final _links = Latest();

  /// The PGN of the game [link] leads to; null once the status bar says that
  /// it could not be had, and null without a word when it comes too late: the
  /// board is another by then, more of a game being guessed has been played,
  /// or another link was pasted. Lichess is asked only for a link the user
  /// pasted.
  Future<String?> linkedGame(LichessGameLink link) async {
    const fetching = 'Getting that game from Lichess…';
    final ticket = _links.begin();
    final place = _requests._here;
    final shownTo = _session.shownTo;
    _requests.status.say(fetching, problem: false);
    String? text;
    try {
      text = await _requests._games.lichessGame(link.id);
    } on Object catch (error) {
      log.w('get the Lichess game ${link.id}', error);
    }
    if (ticket.overtaken || _requests._disposed) return null;
    final goneOn =
        !place.sameAs(_requests._here) || shownTo != _session.shownTo;
    // What was said since, by a later request, stands.
    if (_requests.status.text == fetching) {
      _requests.status.say(
        text == null && !goneOn
            ? 'Could not get that game from Lichess. Check the link and the '
                  'connection.'
            : null,
      );
    }
    return goneOn ? null : text;
  }

  /// A position set up by hand as a new analysis board, seen from [side].
  Future<RequestResult> openPosition(Fen fen, {required Side side}) =>
      _requests._ask(
        (ticket) =>
            _toBoard(ticket, boards.analysisBoard(side: side, root: fen)),
      );

  /// The modes that show the analysis board where they are. The rest have
  /// no board and send it to Repertoires.
  static const _keepBoard = {
    Mode.repertoires,
    Mode.pgnViewer,
    Mode.study,
    Mode.myGames,
    Mode.players,
  };

  /// [board] up as the analysis board, with the question about a file's
  /// draft asked only now, so a clipboard that holds nothing costs nothing.
  Future<RequestResult> _toBoard(Ticket ticket, Chapter board) async {
    final leave = await _requests._leavingFile();
    if (ticket.overtaken || leave == null) return const RequestDropped();
    final from = _requests._here;
    // On Train the board is the lesson's and on Puzzles the puzzle's: a
    // position is read beside them.
    final stays =
        !_requests.onPage &&
        !_requests.training &&
        !_requests.myGames.puzzling &&
        _keepBoard.contains(_requests._mode);
    if (!stays) _requests._awaits(Mode.repertoires);
    if (!await _putUp(ticket, board, leave)) return const RequestDropped();
    if (!stays && !_requests._modeChosenSince) {
      _requests._inRepertoires(from);
    }
    return const RequestDone();
  }

  /// The analysis board as a new chapter [name] of [into], then that chapter
  /// open in Repertoires. The board stays as it was, to go back to.
  Future<RequestResult> saveBoardToRepertoire(
    RepertoireFolder into,
    String name,
  ) => _requests._ask((ticket) async {
    final board = _session.chapter;
    if (!_session.isScratch || board == null) return const RequestDropped();
    final result = await _requests._library.saveBoard(into, name, board);
    if (ticket.overtaken) return const RequestDropped();
    if (result is LibraryAdded) {
      return _requests._openIn(Mode.repertoires, ticket, result.first);
    }
    final sentence = libraryMessage(
      result,
      thing: 'chapter',
      name: name,
      failed: 'Could not save the analysis board.',
    );
    return sentence == null
        ? const RequestDropped()
        : _requests._refused(sentence);
  });

  /// The analysis board as the first chapter of a new repertoire [name],
  /// opened in Repertoires.
  Future<RequestResult> saveBoardAsRepertoire(String name) => _requests._ask((
    ticket,
  ) async {
    final board = _session.chapter;
    if (!_session.isScratch || board == null) return const RequestDropped();
    final result = await _requests._library.saveBoardAsRepertoire(name, board);
    if (ticket.overtaken) return const RequestDropped();
    if (result is LibraryAdded) {
      return _requests._openIn(Mode.repertoires, ticket, result.first);
    }
    final sentence = libraryMessage(
      result,
      thing: 'repertoire',
      name: name,
      failed: 'Could not save the analysis board.',
    );
    return sentence == null
        ? const RequestDropped()
        : _requests._refused(sentence);
  });
}
