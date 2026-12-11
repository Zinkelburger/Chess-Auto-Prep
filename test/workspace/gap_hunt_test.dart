import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/opponent_model.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/engines/move_policy.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/workspace/book/gap_hunt.dart';
import 'package:chess_auto_prep/workspace/book/gap_walk.dart';
import 'package:chess_auto_prep/workspace/book/replies.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_files.dart';
import '../support/scripted_store.dart';
import '../support/session_fixture.dart';

/// White's chapter answers 1...e5 and stops; 1...c5 is unanswered.
const chapter = '''
// Color: White

[Event "Open"]
[Result "*"]

1. e4 e5 2. Nf3 *
''';

/// Two games of one file: a game is read, not walked.
const twoGames = '''
[Event "One"]
[Result "*"]

1. e4 e5 *

[Event "Two"]
[Result "*"]

1. d4 d5 *
''';

/// Another White chapter of the repertoire: it too leaves 1...c5 open.
const other = '''
// Color: White

[Event "Other"]
[Result "*"]

1. e4 e5 2. Nc3 *
''';

/// A model that plays 1. e4 for White and splits Black's replies; it has no
/// opinion anywhere else, so the walk stops after 2. Nf3.
final class TwoPositions implements MovePolicy {
  int asked = 0;

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) async {
    asked++;
    return switch (fen.value.split(' ').take(2).join(' ')) {
      'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w' => const ModelShares({
        'e2e4': 0.9,
        'd2d4': 0.1,
      }),
      'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b' => const ModelShares({
        'e7e5': 0.5,
        'c7c5': 0.4,
        'a7a6': 0.1,
      }),
      _ => const ModelFailed('no opinion'),
    };
  }
}

void main() {
  late SessionFixture fixture;
  late SettingsStore settings;
  late TwoPositions policy;
  late ScriptedFiles files;
  late GapHunt gaps;

  GapHunt hunt() => GapHunt(
    session: fixture.session,
    model: ReplyModel(models: OpponentModels.same(policy), settings: settings),
    settings: settings,
    answers: RepertoireAnswers(files: files, documents: fixture.store),
  );

  setUp(() async {
    fixture = await openSession(chapter);
    policy = TwoPositions();
    files = ScriptedFiles();
    settings = SettingsStore(
      initial: const Settings(opponentElo: 2000, coverOnceIn: 5),
    );
    gaps = hunt();
  });

  tearDown(() {
    gaps.dispose();
    settings.dispose();
    fixture.dispose();
  });

  test('the walk over the open chapter finds the unanswered reply', () async {
    expect(gaps.walking, isTrue);
    await pumpEventQueue();
    expect(gaps.walking, isFalse);
    final walk = gaps.walk!;
    expect(walk.gaps.whereType<MissingReply>().single.san, 'c5');
    expect(walk.elsewhere, isNotEmpty, reason: 'its own answered positions');
  });

  test('Next gap takes the board to the gap and marks it; moving on clears '
      'the mark', () async {
    await pumpEventQueue();
    gaps.nextGap();
    expect(fixture.session.cursor.value, NodePath.of([0]));
    expect((gaps.highlighted as MissingReply).san, 'c5');
    fixture.session.cursor.back();
    expect(gaps.highlighted, isNull);
  });

  test('Next gap goes most reached first, round and round, and starts over '
      'on a new walk; none is offered while one is on its way', () async {
    gaps.dispose();
    settings.dispose();
    settings = SettingsStore(
      initial: const Settings(opponentElo: 2000, coverOnceIn: 10),
    );
    gaps = GapHunt(
      session: fixture.session,
      model: ReplyModel(
        models: const OpponentModels.same(_ThreeGaps()),
        settings: settings,
      ),
      settings: settings,
      answers: RepertoireAnswers(files: files, documents: fixture.store),
    );
    expect(gaps.walking, isTrue);
    expect(gaps.canNextGap, isFalse);
    await pumpEventQueue();
    String? next() {
      gaps.nextGap();
      return (gaps.highlighted as MissingReply?)?.san;
    }

    expect([next(), next(), next(), next()], ['c5', 'e6', 'a6', 'c5']);
    await settings.update(settings.value.copyWith(opponentElo: 1500));
    await pumpEventQueue();
    expect(next(), 'c5');
  });

  test('a cursor move with nothing marked tells no one', () async {
    await pumpEventQueue();
    var told = 0;
    gaps.addListener(() => told++);
    fixture.session.cursor.forward();
    fixture.session.cursor.back();
    expect(told, 0);
  });

  test('another rating walks the chapter again', () async {
    await pumpEventQueue();
    final first = gaps.walk;
    await settings.update(settings.value.copyWith(opponentElo: 1500));
    expect(gaps.walking, isTrue);
    await pumpEventQueue();
    expect(gaps.walk, isNot(same(first)));
    expect(gaps.walking, isFalse);
  });

  test('another opponent model walks the chapter again', () async {
    await pumpEventQueue();
    final first = gaps.walk;
    await settings.update(
      settings.value.copyWith(opponentModel: OpponentModel.dsc),
    );
    expect(gaps.walking, isTrue);
    await pumpEventQueue();
    expect(gaps.walk, isNot(same(first)));
    expect(gaps.walking, isFalse);
  });

  test('a setting the walk does not read changes nothing', () async {
    await pumpEventQueue();
    final first = gaps.walk;
    final asked = policy.asked;
    await settings.update(settings.value.copyWith(engineLines: 5));
    await pumpEventQueue();
    expect(gaps.walk, same(first));
    expect(policy.asked, asked);
  });

  test('one game of a file is not walked', () async {
    gaps.dispose();
    fixture.dispose();
    fixture = await openSession(twoGames);
    await fixture.session.open(fixture.ref, game: 0);
    gaps = hunt();
    await pumpEventQueue();
    expect(gaps.walk, isNull);
    expect(gaps.walking, isFalse);
  });

  test('another chapter never shows the walk of the one before', () async {
    await pumpEventQueue();
    gaps.nextGap();
    expect(gaps.walk, isNotNull);
    final ref = chapterRef('KID', 'Other');
    fixture.store.documents[ref] = Opened(other, scriptedRevision(other));
    // What the rest of the repertoire answers is still being read.
    files.hold = true;
    await fixture.session.open(ref);
    expect(gaps.walk, isNull);
    expect(gaps.walking, isTrue);
    expect(gaps.highlighted, isNull);
    gaps.nextGap();
    expect(fixture.session.cursor.value, const NodePath.root());
    files
      ..hold = false
      ..releaseAll();
    await pumpEventQueue();
    expect(gaps.walk!.gaps.whereType<MissingReply>().single.san, 'c5');
  });

  test('the chapter left behind is read again: what it now answers is not '
      'a gap in the next one', () async {
    final main = fixture.ref;
    final ref = chapterRef('KID', 'Other');
    fixture.store.documents[ref] = Opened(other, scriptedRevision(other));
    files.listing = Repertoires([
      folder('KID', ['Main', 'Other']),
    ]);
    await pumpEventQueue();
    await fixture.session.open(ref);
    await pumpEventQueue();
    expect(gaps.walk!.gaps.whereType<MissingReply>().single.san, 'c5');
    // Back in Main, 1...c5 gets an answer.
    await fixture.session.open(main);
    fixture.session.cursor.forward();
    fixture.session.playMove('c7c5');
    fixture.session.playMove('c2c3');
    await fixture.session.open(ref);
    await pumpEventQueue();
    expect(gaps.walk!.gaps.whereType<MissingReply>(), isEmpty);
  });

  test('a walk that fails leaves no walk to follow, and says why', () async {
    await pumpEventQueue();
    expect(gaps.currentWalk, isNotNull);
    expect(gaps.canNextGap, isTrue);
    final ref = chapterRef('KID', 'Other');
    fixture.store
      ..documents[ref] = Opened(other, scriptedRevision(other))
      ..throwOnOpen = StateError('disk gone');
    files.listing = Repertoires([
      folder('KID', ['Main', 'Other']),
    ]);
    gaps.refreshAnswers();
    await pumpEventQueue();
    expect(gaps.problem, contains('disk gone'));
    expect(gaps.currentWalk, isNull);
    expect(gaps.canNextGap, isFalse);
  });

  test('closing the document walks the analysis board instead', () async {
    await pumpEventQueue();
    final walked = gaps.walk;
    fixture.session.closed();
    expect(gaps.highlighted, isNull);
    await pumpEventQueue();
    expect(gaps.walk, isNot(same(walked)));
  });

  test(
    'a walk still on its way cannot be navigated with the last one',
    () async {
      await pumpEventQueue();
      expect(gaps.walk, isNotNull);
      files.hold = true;
      await settings.update(settings.value.copyWith(opponentElo: 1500));
      gaps.nextGap();
      expect(fixture.session.cursor.value, const NodePath.root());
      expect(gaps.highlighted, isNull);
      files
        ..hold = false
        ..releaseAll();
      await pumpEventQueue();
    },
  );
}

/// After 1. e4, three replies the chapter does not answer, each at least
/// one game in ten: 1...c5, 1...e6 and 1...a6, most played first.
final class _ThreeGaps implements MovePolicy {
  const _ThreeGaps();

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) async =>
      switch (fen.value.split(' ').take(2).join(' ')) {
        'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w' => const ModelShares({
          'e2e4': 1,
        }),
        'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b' => const ModelShares({
          'e7e5': 0.35,
          'c7c5': 0.3,
          'e7e6': 0.2,
          'a7a6': 0.15,
        }),
        _ => const ModelFailed('no opinion'),
      };
}
