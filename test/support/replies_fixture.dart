import 'package:chess_auto_prep/engines/move_policy.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/workspace/book/book_moves.dart';
import 'package:chess_auto_prep/workspace/book/gap_hunt.dart';
import 'package:chess_auto_prep/workspace/book/replies.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';

import 'book_moves_fixture.dart';

/// The Replies table and the gap hunt over one session, sharing one model,
/// as the app wires them. With no [book], no other chapter answers
/// anything.
final class RepliesFixture {
  factory RepliesFixture(
    DocumentSession session, {
    required MovePolicy policy,
    required SettingsStore settings,
    BookMoves? book,
  }) {
    final model = ReplyModel(
      models: OpponentModels.same(policy),
      settings: settings,
    );
    final own = book == null ? BookOver(session) : null;
    final gaps = GapHunt(
      session: session,
      model: model,
      settings: settings,
      book: book ?? own!.moves,
    );
    final replies = Replies(
      session: session,
      model: model,
      settings: settings,
      gaps: gaps,
    );
    return RepliesFixture._(gaps, replies, own);
  }

  RepliesFixture._(this.gaps, this.replies, this._own);

  final GapHunt gaps;
  final Replies replies;
  final BookOver? _own;

  /// The table first: it listens to the hunt.
  void dispose() {
    replies.dispose();
    gaps.dispose();
    _own?.dispose();
  }
}
