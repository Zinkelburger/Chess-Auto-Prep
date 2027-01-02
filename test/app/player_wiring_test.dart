// The players' wiring: the analysis follows its player's record but not
// its removal; a download keeps the range first and runs only once it is
// kept; studies are linked beside those already linked and opened at the
// chapter named; a group study that could not be made is not linked; and
// a prep sheet is copied, or saved where the export put it, or the reason
// it was not is said.
import 'dart:async';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/players/download_range.dart';
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/player_files.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';
import '../support/study_fixture.dart';
import '../support/viewer_fixture.dart';
import '../support/window_fixture.dart';

const _games =
    '[Event "Club"]\n[White "Alex"]\n[Black "Bob"]\n[Date "2026.09.20"]\n'
    '[Result "1-0"]\n\n1. e4 e5 1-0\n';

/// The directory in memory, whose next player save can be made to fail.
final class _FlakyPlayers implements PlayerStore {
  final _inner = MemoryPlayers();
  bool failNextSave = false;
  @override
  Future<PlayerDirectory> read() => _inner.read();
  @override
  Future<void> savePlayer(Player player, {Player? expected}) async {
    if (failNextSave) {
      failNextSave = false;
      throw StateError('disk full');
    }
    await _inner.savePlayer(player, expected: expected);
  }

  @override
  Future<void> saveGroup(PlayerGroup group, {PlayerGroup? expected}) =>
      _inner.saveGroup(group, expected: expected);
  @override
  Future<void> removePlayer(Player player) => _inner.removePlayer(player);
  @override
  Future<void> removeGroup(PlayerGroup group) => _inner.removeGroup(group);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WindowFixture w;
  late _FlakyPlayers store;
  late Player player;
  late String? exported;
  Object? exportFails;

  setUp(() async {
    exported = '/Documents/Club.md';
    exportFails = null;
    store = _FlakyPlayers();
    w = WindowFixture(
      players: store,
      exportText: (name, text) async {
        if (exportFails case final thrown?) throw thrown;
        return exported;
      },
    );
    const ref = DocumentRef('/collections/player.pgn');
    w.store.documents[ref] = Opened(_games, scriptedRevision(_games));
    player = Player.create('Alex').edited({
      'pgn_files': [ref.path],
      'lichess': 'alex',
    });
    await w.parts.players.directory.save(player);
  });
  tearDown(() => w.dispose());

  Player stored() => w.parts.players.directory.players.single;

  test('the analysis keeps its player when the record is removed', () async {
    final players = w.parts.players;
    await players.analysis.select(stored());
    await players.directory.remove(stored());
    await pumpEventQueue();
    expect(players.directory.players, isEmpty);
    expect(players.analysis.player?.name, 'Alex');
  });

  test('somebody given another file from the list has its games when Back '
      'opens them again', () async {
    final players = w.parts.players;
    const more = DocumentRef('/collections/more.pgn');
    final games = _games.replaceFirst('1. e4 e5', '1. d4 d5');
    w.store.documents[more] = Opened(games, scriptedRevision(games));
    w.requests.switchTo(Mode.players);
    players.choose(stored());
    await pumpEventQueue();
    expect(players.analysis.corpus!.games, hasLength(1));
    players.showDirectory();
    await players.directory.save(
      stored().withStrings('pgn_files', [more.path]),
      expected: stored(),
    );
    await pumpEventQueue();
    await w.requests.back();
    await pumpEventQueue();
    expect(w.requests.opened(Mode.players), player.id);
    expect(players.analysis.corpus!.games, hasLength(2));
  });

  group('a download', () {
    /// Every status the analysis shows from now on.
    List<String?> statuses() {
      final said = <String?>[];
      final analysis = w.parts.players.analysis;
      void heard() => said.add(analysis.status);
      analysis.addListener(heard);
      addTearDown(() => analysis.removeListener(heard));
      return said;
    }

    test('keeps the range on the player, then downloads', () async {
      final players = w.parts.players;
      await players.analysis.select(stored());
      final said = statuses();
      await players.download(const PlayerDownloadRange(months: 3));
      expect(stored().fields['download'], isNotNull);
      expect(said, contains(startsWith('Downloading')));
    });

    test('starts by itself for somebody added with an account, as far back as '
        'Get games starts with, and can be cancelled', () async {
      final players = w.parts.players;
      final said = statuses();
      w.requests.switchTo(Mode.players);
      final bea = Player.create('Bea').edited({'lichess': 'bea'});
      await players.directory.save(bea);
      players.openAdded(bea);
      expect(w.requests.opened(Mode.players), bea.id);
      expect(players.analysis.player?.id, bea.id);
      expect(players.analysis.busy, isTrue);
      expect(said, contains(startsWith('Downloading')));
      players.analysis.cancel();
      expect(players.analysis.busy, isFalse);
      await pumpEventQueue();
      expect(players.analysis.busy, isFalse);
    });

    test('does not start for somebody added without an account, or opened '
        'again', () async {
      final players = w.parts.players;
      final said = statuses();
      w.requests.switchTo(Mode.players);
      final bea = Player.create('Bea');
      await players.directory.save(bea);
      players.openAdded(bea);
      await pumpEventQueue();
      players.choose(
        players.directory.players.singleWhere((p) => p.name == 'Alex'),
      );
      await pumpEventQueue();
      expect(players.analysis.player?.name, 'Alex');
      expect(said, isNot(contains(startsWith('Downloading'))));
    });

    test('whose range was not kept does not run', () async {
      final players = w.parts.players;
      await players.analysis.select(stored());
      store.failNextSave = true;
      final said = statuses();
      await players.download(const PlayerDownloadRange(months: 3));
      expect(said, isNot(contains(startsWith('Downloading'))));
    });
  });

  group('a linked study', () {
    test('is linked beside the ones already linked', () async {
      final players = w.parts.players;
      for (final name in ['Endgames', 'Openings']) {
        w.viewerPicker.answer = '/Documents/studies/$name.pgn';
        await players.linkStudy(stored());
      }
      expect(
        [
          for (final link in stored().fields['studies']! as List)
            (link as Map)['path'],
        ],
        ['/Documents/studies/Endgames.pgn', '/Documents/studies/Openings.pgn'],
      );
    });

    test('opens at the chapter named', () async {
      final ref = studyRef('Endgames');
      w.store.documents[ref] = Opened(
        twoChapterStudy,
        scriptedRevision(twoChapterStudy),
      );
      await w.parts.players.prep.openLinkedStudy(ref.path, 'Pawn endings');
      expect(w.session.source?.path, ref.path);
      expect(w.session.game, 1);
    });
  });

  test('a new prep study refuses a file linked to another player', () async {
    final players = w.parts.players;
    final directory = players.directory;
    final bea = Player.create('Bea');
    await directory.save(bea);
    final ref = studyRef('Prep – Alex');
    w.store.documents[ref] = Opened(
      twoChapterStudy,
      scriptedRevision(twoChapterStudy),
    );
    // The fixture's studies folder is outside the scripted Documents root.
    (w.parts.env.fileImport as ScriptedImport).copyTo = ref.path;
    w.viewerPicker.answer = ref.path;
    await players.linkStudy(bea);
    final linked = directory.players.singleWhere((p) => p.id == bea.id);
    expect(linked.studies.single.path, ref.path);

    await players.prep.openStudy(player);

    final alex = directory.players.singleWhere((p) => p.id == player.id);
    expect(alex.text('prep_file'), isEmpty);
    expect(w.requests.status.text, contains('already exist'));
  });

  test('a line is added to the prep study already linked, and the player '
      'stays up, with the study one click away', () async {
    final players = w.parts.players;
    final ref = studyRef('Prep – Alex');
    w.store.documents[ref] = Opened(
      twoChapterStudy,
      scriptedRevision(twoChapterStudy),
    );
    (w.parts.env.fileImport as ScriptedImport).copyTo = ref.path;
    w.viewerPicker.answer = ref.path;
    await players.linkStudy(player);
    await players.analysis.select(stored());
    await w.requests.analysis.analysisBoard();
    w.session.playMove('e2e4');
    w.session.playMove('c7c5');

    await players.prep.saveLine();

    expect(stored().text('prep_file'), ref.path);
    expect(stored().studies.single.path, ref.path);
    expect(w.session.source?.path, isNot(ref.path));
    expect(w.requests.status.text, 'Added to the prep study.');
    expect(w.requests.status.isProblem, isFalse);
    w.requests.status.action!.onPressed();
    await pumpEventQueue();
    expect(w.session.source?.path, ref.path);
    expect(w.session.chapter!.lines, hasLength(3));
    expect(w.session.tree!.children.first.children.first.san, 'c5');
  });

  group('closing at once waits until', () {
    /// What the app holds the window open for.
    Future<void> closing() => w.parts.env.pendingWrites.settle();

    test('a new prep study is linked to its player', () async {
      unawaited(w.parts.players.prep.openStudy(stored()));
      await closing();
      expect(stored().text('prep_file'), '$studiesRoot/Prep – Alex.pgn');
    });

    test('a new group study is linked to its group', () async {
      final directory = w.parts.players.directory;
      await directory.saveGroup(PlayerGroup.create('Club').member(stored().id));
      unawaited(w.parts.players.prep.openGroupStudy(directory.groups.single));
      await closing();
      expect(directory.groups.single.study, '$studiesRoot/Prep – Club.pgn');
    });
  });

  test('a group study does not adopt a file a player linked', () async {
    final directory = w.parts.players.directory;
    final group = PlayerGroup.create('Club').member(player.id);
    await directory.saveGroup(group);
    final ref = studyRef('Prep – Club');
    w.store.documents[ref] = Opened(
      twoChapterStudy,
      scriptedRevision(twoChapterStudy),
    );
    expect(
      await directory.save(player.withStudy(ref.path), expected: player),
      isTrue,
    );

    await w.parts.players.prep.openGroupStudy(group);

    expect((await store.read()).groups.single.study, isEmpty);
    expect(w.requests.status.text, contains('already exists'));
  });

  test('a group study that could not be made is not linked', () async {
    final directory = w.parts.players.directory;
    final group = PlayerGroup.create('Club');
    await directory.saveGroup(group);
    w.store.creates.add(const IoFailure('disk full'));
    await w.parts.players.prep.openGroupStudy(directory.groups.single);
    expect(directory.groups.single.fields['study'], isNull);
    expect(w.requests.status.isProblem, isTrue);
  });

  group("a group's prep sheet", () {
    final group = PlayerGroup.create('Club');

    test('copied, says so as news, not a problem', () async {
      await w.parts.players.prep.exportGroup(group, copy: true);
      expect(
        w.requests.status.text,
        'Prep sheet copied, including saved lines.',
      );
      expect(w.requests.status.isProblem, isFalse);
    });

    test('exported, says where it went', () async {
      await w.parts.players.prep.exportGroup(group);
      expect(w.requests.status.text, 'Saved /Documents/Club.md');
    });

    test('not saved anywhere, says nothing', () async {
      exported = null;
      w.requests.status.say('Earlier');
      await w.parts.players.prep.exportGroup(group);
      expect(w.requests.status.text, 'Earlier');
    });

    test('that could not be written, says why', () async {
      exportFails = StateError('disk full');
      await w.parts.players.prep.exportGroup(group);
      expect(
        w.requests.status.text,
        startsWith('Could not export the prep sheet'),
      );
    });
  });
}
