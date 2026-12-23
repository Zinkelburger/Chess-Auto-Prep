import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/workspace_requests.dart';
import 'package:chess_auto_prep/features/my_games/my_games_part.dart';

/// My games by the part of its column, as a test goes there.
extension MyGamesParts on WorkspaceRequests {
  /// My games on its puzzles, as the mode menu and the switch in the column
  /// go there.
  void toPuzzles() {
    switchTo(Mode.myGames);
    myGames.turnTo(MyGamesPart.puzzles);
  }
}
