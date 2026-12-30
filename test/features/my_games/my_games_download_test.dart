// Get games brings down every game played since the last time, says what it
// could not, and reviews them.
import 'package:chess_auto_prep/chess/tactics/analyzed_games.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/chess/tactics/time_class.dart';
import 'package:chess_auto_prep/features/my_games/games_download.dart';
import 'package:chess_auto_prep/features/my_games/my_games.dart';
import 'package:chess_auto_prep/features/my_games/my_games_words.dart';
import 'package:chess_auto_prep/storage/my_accounts.dart';
import 'package:chess_auto_prep/storage/pgn_file_import.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/my_games_fixture.dart';
import '../../support/viewer_fixture.dart';

void main() {
  late DateTime now;
  late ReviewRig r;

  tearDown(() => r.dispose());

  late PlayingSite site;

  ReviewRig rig({Set<GameSpeed>? speeds}) {
    site = PlayingSite(GameSite.lichess);
    return r = ReviewRig(
      site: site,
      accounts: {GameSite.lichess: const Account('Me')},
      now: () => now,
    );
  }

  Future<int> saved() async =>
      (await r.cache.all(GameSite.lichess, 'Me'))?.length ?? 0;

  setUp(() => now = DateTime(2026, 8));

  test('a weekend of 60 games after the first 200, and all of them are '
      'reviewed', () async {
    rig();
    site.play(230, from: DateTime(2025, 12));
    await r.start();
    expect(await saved(), 200);
    expect((r.games.status as MyGamesDone).reviewed, reviewWindow);
    expect((r.games.status as MyGamesDone).older, 180);
    site.play(60, from: DateTime(2026, 8, 2));
    now = DateTime(2026, 10);
    await r.games.start();
    expect(await saved(), 260);
    final done = r.games.status as MyGamesDone;
    expect((done.reviewed, done.older), (60, 180));
    expect(site.asked.last.since, DateTime(2026, 7, 31));
  });

  test('a file with a hole an older version left is filled', () async {
    rig();
    site.play(230, from: DateTime(2025, 12, 2));
    await r.cache.keep(GameSite.lichess, 'Me', [
      ...site.played.take(100),
      ...site.played.skip(210),
    ], now);
    await r.start();
    expect(await saved(), 230);
  });

  test('games of the chosen time controls, however many others came '
      'after them', () async {
    rig();
    site.play(30, from: DateTime(2025, 12, 2), control: '900+10');
    site.play(300, from: DateTime(2026, 2), control: '60+0');
    await r.games.accounts.load();
    r.games.setSpeeds({GameSpeed.rapid});
    await r.games.start();
    expect(await saved(), 30);
    // A chip turned on later has all of its games to catch up on.
    r.games.setSpeeds({GameSpeed.rapid, GameSpeed.bullet});
    await r.games.start();
    expect(await saved(), 230);
  });

  test('a download that left something out says what, and the next asks '
      'for it again', () async {
    rig();
    site.play(5, from: DateTime(2026, 7));
    await r.start();
    now = DateTime(2026, 9);
    site
      ..play(5, from: DateTime(2026, 8, 5))
      ..unread = const ['2026-08'];
    await r.games.start();
    expect(
      myGamesLine(r.games.status),
      endsWith('· Lichess: could not read 2026-08'),
    );
    now = DateTime(2026, 9, 10);
    await r.games.start();
    expect(site.asked.last.since, DateTime(2026, 7, 31));
    expect(myGamesLine(r.games.status), isNot(contains('could not')));
    await r.games.start();
    expect(site.asked.last.since, DateTime(2026, 9, 9));
  });

  test('what just came in is reviewed before older games, whichever account '
      'or file it came from', () async {
    const file = '/otb/weekend.pgn';
    final disk = ScriptedImport();
    site = PlayingSite(GameSite.lichess)..play(40, from: DateTime(2026, 6));
    r = ReviewRig(
      site: site,
      files: disk,
      picker: ScriptedPicker(file),
      accounts: {GameSite.lichess: const Account('Me')},
      now: () => now,
    );
    await r.start();
    disk.picked[file] = PickedText(
      [
        // From long before the games on Lichess.
        for (var round = 1; round < 4; round++)
          '[Event "Club"]\n[Site "Here"]\n[Date "2019.01.0$round"]\n'
              '[Round "$round"]\n[White "Me"]\n[Black "Rook, Ivo"]\n'
              '[Result "1-0"]\n\n1. e4 e5 1-0',
      ].join('\n\n'),
    );
    await r.games.saveUsernames(lichess: 'Me', names: 'Me');
    await r.games.files!.add(file);
    site.play(1, from: DateTime(2026, 8, 2));
    now = DateTime(2026, 8, 3);
    final order = <String>[];
    final before = analyzedIn(r.setText);
    r.games.addListener(() {
      for (final id in analyzedIn(r.setText).difference(before)) {
        if (!order.contains(id)) order.add(id);
      }
    });
    await r.games.start();
    expect(order, hasLength(23));
    expect(order.first, 'lichess_G0000040');
    expect(order.skip(1).take(3), everyElement(startsWith('pgn-v2:')));
    expect(order.skip(4), everyElement(startsWith('lichess_')));
  });

  test('each press goes on backwards through the games no review has '
      'done', () async {
    rig();
    site.play(50, from: DateTime(2026, 6));
    final reviewed = <(int, int)>[];
    await r.games.accounts.load();
    for (var press = 0; press < 4; press++) {
      await r.games.start();
      final done = r.games.status as MyGamesDone;
      reviewed.add((done.reviewed, done.older));
    }
    expect(reviewed, [(20, 30), (20, 10), (10, 0), (0, 0)]);
    expect(
      analyzedIn(r.setText).where((id) => id.startsWith('lichess_G')),
      hasLength(50),
    );
  });
}
