import '../../chess/pgn/comment_text.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/study.dart';
import '../../ui/app_action.dart';
import '../../ui/app_icons.dart';
import '../../workspace/document/document_session.dart';

/// What a right-click on a move offers in a study: where training starts
/// asking, and where it stops. Without [marks], the setting, a marker is only
/// taken off a move that has one.
///
/// A marker is a token in the move's comment, so it travels with the chapter
/// through an export, an import and anyone else's reader. The words on the
/// move are not touched, and each entry reads as what pressing it does.
List<AppAction> quizMenuItems(
  DocumentSession session,
  NodePath path, {
  required bool marks,
}) {
  if (path.isRoot) return const [];
  final comment = session.tree?.nodeAt(path)?.comment;
  return [
    // The symbols are the marks the move list shows for each marker.
    for (final (marker, put, remove, icon) in const [
      (
        quizStartMarker,
        'Start quiz from this move',
        'Remove quiz start',
        AppIcons.run,
      ),
      (
        quizEndMarker,
        'End quiz after this move',
        'Remove quiz end',
        AppIcons.stop,
      ),
    ])
      if (hasToken(comment, marker) case final marked when marks || marked)
        AppAction(
          marked ? remove : put,
          () => session.setMarker(path, marker, on: !marked),
          icon: icon,
        ),
  ];
}
