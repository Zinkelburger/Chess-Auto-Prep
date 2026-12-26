import 'dart:io';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/features/my_games/my_games_part.dart';
import 'package:chess_auto_prep/ui/app_keys.dart';
import 'package:chess_auto_prep/workspace/reading/edit_switch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/monkey/monkey.dart';
import '../support/monkey/monkey_acts.dart';
import '../support/monkey/monkey_files.dart';
import '../support/monkey/monkey_puzzles.dart';
import '../support/monkey/monkey_window.dart' show Profile;
import '../support/props.dart';

/// The whole window under an impatient player: whatever is clicked, typed,
/// dragged and resized, in whatever order and however soon, nothing throws or
/// overflows, no file is harmed, and the window closes and opens again.
///
/// A failure is printed as the acts that led to it, ready to paste into
/// `regressions:`. `CAP_PROP_RUNS` and `CAP_PROP_SEED` soak it, and
/// `CAP_MONKEY_TRACE=1` says what is on the screen after each act.
void main() {
  const name = 'the window survives an impatient player';
  setUpAll(loadAppFonts);

  testWidgets(name, (tester) async {
    final semantics = tester.ensureSemantics();
    final scratch = Directory.systemTemp.createTempSync('cap-monkey-');
    final trace = Platform.environment.containsKey('CAP_MONKEY_TRACE');
    try {
      await checkProperty(
        name,
        sittings(),
        (sitting) => Monkey(tester, sitting, scratch, trace: trace).play(),
        runs: 6,
        regressions: [
          // Closed on a rename while autoplay went on moving.
          Sitting(Profile.broken, [
            Press(AppKey.play),
            Files(FileAct.rename, 2),
          ], hurried: true),
          // The window closed between the study being made and its link.
          Sitting(Profile.games, [
            Open(Mode.players, 'p3'),
            On(Pick.tap, 'New prep study'),
          ], hurried: true),
          // A menu opened as the Explorer comes up in its tab.
          Sitting(Profile.players, [
            Press(AppKey.analysisBoard, 1),
            On(Pick.tap, 'Close Explorer'),
            On(Pick.tap, 'Open tab'),
            On(Pick.tap, 'Explorer'),
            On(Pick.tap, 'File'),
          ]),
          // The puzzles left while the move tried is being checked.
          Sitting(Profile.mine, [
            Sit(SitAct.play, 3),
            Sit(SitAct.wrong),
            Part(MyGamesPart.openings),
          ]),
          // A move played while the lines' new chapter was being made.
          Sitting(Profile.repertoire, [
            On(Pick.rightTap, 'Actions', 2),
            On(Pick.tap, 'Move to chapter…'),
            Type('Elsewhere', 0, true),
            Move('f7f6'),
          ], hurried: true),
          // Closed on Train, and opened on it again.
          const Sitting(Profile.training, [], hurried: true),
          // The edit strip grew under the panes of the smallest window.
          Sitting(Profile.empty, [
            TextScale(2.0),
            Resize(960.0, 600.0),
            Type('long ${'x' * 200}', 2),
          ]),
          // Settings opened over the names a box suggested.
          Sitting(Profile.games, [
            On(Pick.dragPiece, 'Follow a player'),
            Press(AppKey.settings),
          ]),
          // Gone to Repertoires while the puzzles last up were still read.
          Sitting(Profile.mine, [Happens(Outside.reopen), Turn(CardSide.edit)]),
        ],
      );
    } finally {
      semantics.dispose();
      scratch.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 60)));
}
