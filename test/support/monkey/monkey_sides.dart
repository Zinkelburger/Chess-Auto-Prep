import 'dart:async';

import 'package:chess_auto_prep/app/app_parts.dart';
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/storage/saved_place.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart'
    show HandEdits;
import 'package:chess_auto_prep/workspace/reading/edit_switch.dart';

import 'monkey_acts.dart';
import 'monkey_files.dart';
import 'monkey_puzzles.dart';

/// Goes where [act] says, as what the list, the mode menu or a row asks for.
void goWhere(AppParts parts, Act act) {
  final requests = parts.requests;
  switch (act) {
    case Go(:final mode):
      requests.switchTo(mode);
    case Open(:final mode, :final id):
      requests.openFromPage(mode, id);
    case ToPage(:final mode):
      requests.showPage(mode);
    case Books(:final open):
      open ? requests.editBooks() : requests.closeBooks();
    case Part(:final part):
      requests
        ..switchTo(Mode.myGames)
        ..myGames.turnTo(part);
    case Sit(:final what, :final n):
      unawaited(sit(parts, what, n));
    case Files(:final what, :final n):
      unawaited(withFiles(parts, what, n));
    case Mine(:final what):
      unawaited(withGames(parts, what));
    case _:
  }
}

/// What the switch at the foot of the card calls [side].
String sideLabel(CardSide side) => switch (side) {
  CardSide.read => 'Read',
  CardSide.edit => 'Edit',
  CardSide.train => 'Train',
};

/// What is wrong with the side of the card that is up, or null: Train is
/// Repertoires' alone and takes no edit by hand, and nothing but a lesson
/// on screen there holds the board.
String? sideProblem(AppParts parts) {
  final requests = parts.requests;
  final session = parts.session;
  if (!requests.training) return null;
  if (requests.mode != Mode.repertoires) return '${requests.mode} is on Train';
  if (session.handEdits != HandEdits.none) {
    return 'Train takes edits by hand: ${session.handEdits}';
  }
  return null;
}

/// What is wrong with the side the app opened again on, or null: Train is
/// up when it was closed on it, and not otherwise, and so are the puzzles.
String? sideLost(AppParts parts, SavedPlace? left) {
  final kept = left == null ? null : Mode.kept(left.mode);
  final puzzles = kept?.puzzles ?? false;
  if (parts.requests.myGames.puzzling != puzzles) {
    return 'closed on ${left?.toJson()}, opened '
        '${puzzles ? 'off' : 'on'} the puzzles';
  }
  final training = kept?.training ?? false;
  if (parts.requests.training == training) return null;
  return 'closed on ${left?.toJson()}, opened '
      '${training ? 'off' : 'on'} Train';
}
