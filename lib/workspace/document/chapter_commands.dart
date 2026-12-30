import 'package:dartchess/dartchess.dart' show Side;

import '../../chess/pgn/branch_edits.dart' as edits;
import '../../chess/pgn/comment_edits.dart' as edits;
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/line_edits.dart' as edits;
import '../../chess/pgn/line_moves.dart' as edits;
import 'document_session.dart';

/// The edits that move, remove or rewrite whole games of the open chapter,
/// or take something off one of its moves.
///
/// Commands rather than methods on [DocumentSession]: each is one pure edit
/// from `chess/pgn/` handed to [DocumentSession.apply],
/// and a method that only passes a call on is a layer the session does not
/// need. A study's chapter operations are the same shape, in
/// `features/study/study_chapter_commands.dart`. Each answers what [DocumentSession.apply]
/// does: why the edit did not happen, or null when it did or had nothing to
/// change.

/// Renames the line at [game] — its `[Event]` tag, and nothing else.
String? renameLine(DocumentSession session, int game, String name) =>
    session.apply((c) => edits.renamedLine(c, game: game, name: name));

/// Takes the line at [game] out of the file. Undo puts it back.
String? deleteLine(DocumentSession session, int game) =>
    session.apply((c) => edits.linesTakenOut(c, games: {game}));

/// Plays the chapter from [side]: the `// Color:` line, and the board.
/// [writes] puts it in the file at once, on Read too.
String? setSide(DocumentSession session, Side side, {bool writes = false}) =>
    session.apply(
      (c) => edits.sideSet(c, side),
      writes: writes,
      byHand: !writes,
    );

/// Takes the move at [at] out of the chapter, and everything under it.
String? deleteFrom(DocumentSession session, NodePath at) =>
    session.apply((c) => edits.movesDeleted(c, at: at), byHand: true);

/// Makes the move at [at] the first of the moves that share its parent.
String? promoteVariation(DocumentSession session, NodePath at) =>
    session.apply((c) => edits.variationPromoted(c, at: at), byHand: true);

/// Makes the move at [at] part of the main line from the first move on.
String? makeMainLine(DocumentSession session, NodePath at) =>
    session.apply((c) => edits.madeMainLine(c, at: at), byHand: true);

/// Takes every arrow and circle out of the comment on the move at [at]; its
/// words and other tokens stay.
String? removeShapes(DocumentSession session, NodePath at) => session.apply(
  (c) => edits.setShapes(c, at: at, shapes: const []),
  byHand: true,
);
