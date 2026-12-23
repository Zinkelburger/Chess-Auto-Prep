import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/workspace_requests.dart';

/// Repertoires on either side of the switch at the foot of its card, from
/// whatever mode is up.
extension RepertoireSides on WorkspaceRequests {
  void toTrain() {
    switchTo(Mode.repertoires);
    train(true);
  }

  /// On Read or Edit, as it was left.
  void offTrain() {
    switchTo(Mode.repertoires);
    train(false);
  }
}
