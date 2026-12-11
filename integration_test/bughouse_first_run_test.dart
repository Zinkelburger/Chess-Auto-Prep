// The app's bughouse engine on first use, inside a built desktop app:
// the bundled asset read through rootBundle, installed into an empty
// profile whose path has spaces and non-ASCII characters, started through
// the app's own launch path, asked for a real search, then damaged and
// started again.
//
// `flutter test integration_test/bughouse_first_run_test.dart -d windows`
// (or `-d linux`).
import 'dart:io';

import 'package:chess_auto_prep/app/native_engines.dart';
import 'package:chess_auto_prep/chess/bughouse/hivemind.dart';
import 'package:chess_auto_prep/chess/bughouse/hivemind_options.dart';
import 'package:chess_auto_prep/chess/bughouse/table.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/hivemind_engine.dart';
import 'package:chess_auto_prep/engines/hivemind_install.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  late Directory profile;
  late EngineSupervisor engines;

  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('bughouse-first-run-');
    profile = Directory(p.join(scratch.path, 'José 棋', 'Chess Auto Prep'));
    engines = EngineSupervisor();
  });

  tearDown(() async {
    await engines.dispose();
    await scratch.delete(recursive: true);
  });

  Future<Hivemind> start() async {
    final started = await launchHivemind(
      options: HivemindOptions.defaults,
      support: profile,
      engines: engines,
    );
    return switch (started) {
      HivemindStarted(:final engine) => engine,
      HivemindStartFailed(:final reason) => fail('did not start: $reason'),
    };
  }

  Future<void> searchesTheStart(Hivemind engine) async {
    final answer = await engine.search((
      position: TablePosition.initial,
      team: Team.ab,
      clocks: const TableClocks.level(Duration(minutes: 3)),
      time: const Duration(seconds: 2),
    ));
    expect(answer, isA<HivemindSearched>(), reason: '$answer');
    final found = answer as HivemindSearched;
    // A + B move on board 1 at the start, and the search shows its lines.
    expect((found.best as JointPlay).action.one, isNotNull);
    expect(found.report.lines, isNotEmpty);
    expect(found.report.nodes, greaterThan(0));
  }

  testWidgets('installs into a fresh profile, searches, and repairs damage', (
    tester,
  ) async {
    // Fail rather than skip: a release build without its engine is a bug.
    expect(await profile.exists(), isFalse);

    final first = await start();
    expect(first.backend, isNot('Hivemind 3'), reason: 'said what it runs on');
    await searchesTheStart(first);
    await first.quit();

    final engine = File(
      p.join(profile.path, 'bughouse', HivemindInstall.installedName),
    );
    expect(engine.existsSync(), isTrue);

    // Right size, wrong bytes: the case that once stuck for good.
    final bytes = engine.readAsBytesSync();
    final middle = bytes.length ~/ 2;
    final original = bytes.sublist(middle, middle + 4096);
    bytes.fillRange(middle, middle + 4096, 0x5A);
    engine.writeAsBytesSync(bytes, flush: true);
    expect(engine.lengthSync(), bytes.length);

    final second = await start();
    await searchesTheStart(second);
    await second.quit();
    final repaired = engine.readAsBytesSync();
    expect(repaired.sublist(middle, middle + 4096), original);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
