import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/chess/generation/evaluation_source.dart';
import 'package:chess_auto_prep/chess/generation/expectimax_options.dart';
import 'package:chess_auto_prep/chess/opponent_model.dart';
import 'package:chess_auto_prep/chess/tactics/time_class.dart';
import 'package:chess_auto_prep/chess/training/training_options.dart';
import 'package:chess_auto_prep/storage/atomic_write.dart';
import 'package:chess_auto_prep/storage/saved_place.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/faulty_disk/fault_plan.dart';
import '../support/faulty_disk/faulty_disk.dart';
import '../support/faulty_disk/io_trace.dart';

void main() {
  late Directory support;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('v2-settings-');
  });

  tearDown(() => support.delete(recursive: true));

  File file() => File(p.join(support.path, 'settings.json'));

  test('nothing on disk is the defaults and not a problem', () async {
    final store = SettingsStore(support: support);
    addTearDown(store.dispose);
    await store.load();
    expect(store.value, Settings.defaults);
    expect(store.problem, isNull);
  });

  test('a change is written whole and read back by the next store', () async {
    final store = SettingsStore(support: support);
    addTearDown(store.dispose);
    await store.load();
    await store.update(store.value.copyWith(engineCores: 4, engineLines: 5));
    expect(await file().readAsString(), contains('"engineCores": 4'));
    final next = SettingsStore(support: support);
    addTearDown(next.dispose);
    await next.load();
    expect(next.value.engineCores, 4);
    expect(next.value.engineLines, 5);
    expect(next.value.boardCoordinates, isTrue, reason: 'untouched');
  });

  test('the chosen time controls of my games round-trip; none is all', () {
    final chosen = Settings.defaults.copyWith(
      myGameSpeeds: {GameSpeed.rapid, GameSpeed.classical},
    );
    expect(Settings.fromJson(chosen.toJson()), chosen);
    expect(
      Settings.fromJson('{"myGameSpeeds": []}').myGameSpeeds,
      Settings.allSpeeds,
    );
  });

  test(
    'the Expectimax settings round-trip; a bad number keeps its default',
    () {
      final chosen = Settings.defaults.copyWith(
        expectimax: const ExpectimaxOptions(
          method: SearchMethod.mainline,
          depth: 6,
          rootMoves: 8,
          candidateMoves: 3,
          bothSides: true,
          rareOnceIn: 0,
          source: EvaluationSource.chessDb,
          replies: ReplySource.lichess,
          maiaFallback: false,
          fallbackUnder: 25,
        ),
      );
      expect(Settings.fromJson(chosen.toJson()), chosen);
      final odd = Settings.fromJson(
        '{"expectimax": {"depth": 900, "evalDepth": "deep", "rareOnceIn": 1}}',
      ).expectimax;
      expect(odd, ExpectimaxOptions.defaults);
      expect(odd.depth, isNull, reason: 'no limit');
    },
  );

  test('the opponent model is Maia until chosen, is saved by name, and a '
      'name this version does not know reads as Maia', () {
    expect(const Settings().opponentModel, OpponentModel.maia);
    final chosen = const Settings().copyWith(opponentModel: OpponentModel.dsc);
    expect(chosen, isNot(const Settings()));
    expect(chosen.hashCode, isNot(const Settings().hashCode));
    expect(chosen.toJson(), contains('"opponentModel": "dsc"'));
    expect(Settings.fromJson(chosen.toJson()), chosen);
    expect(Settings.fromJson('{}').opponentModel, OpponentModel.maia);
    expect(
      Settings.fromJson('{"opponentModel": "leela"}').opponentModel,
      OpponentModel.maia,
    );
    expect(
      Settings.fromJson('{"opponentModel": 7}').opponentModel,
      OpponentModel.maia,
    );
  });

  test('a search goes deep by default: one later move, one side; the four '
      'later moves older settings always saved are not read', () {
    expect(ExpectimaxOptions.defaults.candidateMoves, 1);
    expect(ExpectimaxOptions.defaults.bothSides, isFalse);
    final old = Settings.fromJson(
      '{"expectimax": {"rootMoves": 6, "candidateMoves": 4}}',
    ).expectimax;
    expect(old.rootMoves, 6);
    expect(old.candidateMoves, 1);
    final oldChosen = Settings.fromJson(
      '{"expectimax": {"candidateMoves": 6}}',
    ).expectimax;
    expect(oldChosen.candidateMoves, 6, reason: 'not the old default');
    final chosen = Settings.fromJson(
      '{"expectimax": {"laterMoves": 3, "bothSides": true}}',
    ).expectimax;
    expect(chosen.candidateMoves, 3);
    expect(chosen.bothSides, isTrue);
  });

  Directory quarantine() =>
      Directory(p.join(support.path, 'recovery-quarantine'));

  Future<List<String>> quarantined() async => [
    await for (final entry in quarantine().list(recursive: true))
      if (entry is File) await entry.readAsString(),
  ];

  test(
    'unreadable settings are moved aside and the app starts on defaults',
    () async {
      await file().writeAsString('not json');
      final store = SettingsStore(support: support);
      addTearDown(store.dispose);
      await store.load();
      expect(store.value, Settings.defaults);
      expect(store.problem, isNull);
      expect(await quarantined(), ['not json'], reason: 'kept, not deleted');
      await store.update(store.value.copyWith(engineCores: 3));
      expect(Settings.fromJson(await file().readAsString()).engineCores, 3);
    },
  );

  for (final (name, bytes) in [
    ('bad UTF-8', [0xff, 0xfe, 0x00]),
    ('a JSON list', utf8.encode('[1, 2]')),
  ]) {
    test('$name is moved aside, not a blocked start', () async {
      await file().writeAsBytes(bytes);
      final store = SettingsStore(support: support);
      addTearDown(store.dispose);
      await store.load();
      expect(store.value, Settings.defaults);
      expect(await file().exists(), isFalse);
      expect(await quarantine().exists(), isTrue);
    });
  }

  test('settings the disk will not read stay where they are, and a change '
      'is not written over them', () async {
    const written = '{"engineCores": 2, "futureKey": {"a": 1}}';
    await file().writeAsString(written);
    final run = await FaultyDisk(support).run(
      lastingFault(
        (op) => op.kind == IoKind.read && op.key.path == 'settings.json',
        IoError.eio,
      ),
      () async {
        final store = SettingsStore(support: support);
        await store.load();
        await store.update(store.value.copyWith(engineLines: 5));
        final shown = (store.value.engineLines, store.problem);
        store.dispose();
        return shown;
      },
    );
    final (lines, problem) = (run.end as Returned<(int, String?)>).value;
    expect(lines, 5, reason: 'the choice stays on screen');
    expect(problem, contains('could not be read'));
    expect(await file().readAsString(), written);
    expect(await quarantine().exists(), isFalse, reason: 'nothing set aside');
    final next = SettingsStore(support: support);
    addTearDown(next.dispose);
    await next.load();
    expect(next.value.engineCores, 2, reason: 'the next start reads them');
  });

  test('settings the disk would not read at the start are saved into once '
      'it reads them, with every key the file held', () async {
    const written = '{"engineCores": 2, "futureKey": {"a": 1}}';
    await file().writeAsString(written);
    final run = await FaultyDisk(support).run(
      FaultPlan.where(
        (op) => op.kind == IoKind.read && op.key.path == 'settings.json',
        const FailBefore(IoError.eio),
      ),
      () async {
        final store = SettingsStore(support: support);
        await store.load();
        final unread = store.problem;
        await store.update(store.value.copyWith(engineLines: 5));
        final shown = (unread, store.problem, store.value.engineCores);
        store.dispose();
        return shown;
      },
    );
    final (unread, problem, cores) =
        (run.end as Returned<(String?, String?, int)>).value;
    expect(unread, contains('could not be read'));
    expect(problem, isNull, reason: 'the save went through');
    expect(cores, 2, reason: 'what the file held comes up');
    final saved = jsonDecode(await file().readAsString()) as Map;
    expect(saved['engineLines'], 5);
    expect(saved['engineCores'], 2);
    expect(saved['futureKey'], {'a': 1});
  });

  test('two copies of the app keep each other\'s settings', () async {
    final first = SettingsStore(support: support);
    final second = SettingsStore(support: support);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await first.load();
    await second.load();

    await first.update(first.value.copyWith(engineCores: 4));
    await second.update(second.value.copyWith(engineLines: 5));
    final saved = jsonDecode(await file().readAsString()) as Map;
    expect(saved['engineCores'], 4, reason: 'the second save kept it');
    expect(saved['engineLines'], 5);
    expect(second.value.engineCores, 4, reason: 'and shows it');

    // The same key changed in both: the last to save has it.
    await first.update(first.value.copyWith(engineLines: 2));
    await second.update(second.value.copyWith(engineCores: 6));
    await first.update(first.value.copyWith(boardCoordinates: false));
    expect(first.value.engineLines, 2);
    expect(first.value.engineCores, 6);
    final next = SettingsStore(support: support);
    addTearDown(next.dispose);
    await next.load();
    expect((next.value.engineCores, next.value.engineLines), (6, 2));
    expect(next.value.boardCoordinates, isFalse);
  });

  test('a directory at the settings path is moved aside too', () async {
    await Directory(file().path).create();
    final store = SettingsStore(support: support);
    addTearDown(store.dispose);
    await store.load();
    expect(store.value, Settings.defaults);
    await store.update(store.value.copyWith(engineCores: 2));
    expect(store.problem, isNull);
    expect(Settings.fromJson(await file().readAsString()).engineCores, 2);
  });

  test('a symlinked settings file is followed and stays a link', () async {
    final dotfiles = await Directory.systemTemp.createTemp('v2-dotfiles-');
    addTearDown(() => dotfiles.delete(recursive: true));
    final target = File(p.join(dotfiles.path, 'settings.json'));
    await target.writeAsString(const Settings(engineCores: 5).toJson());
    await Link(file().path).create(target.path);
    final store = SettingsStore(support: support);
    addTearDown(store.dispose);
    await store.load();
    expect(store.value.engineCores, 5);
    await store.update(store.value.copyWith(engineCores: 7));
    expect(store.problem, isNull);
    expect(await FileSystemEntity.isLink(file().path), isTrue);
    expect(Settings.fromJson(await target.readAsString()).engineCores, 7);
  });

  test('a staged copy left by a crash does not block saving', () async {
    final store = SettingsStore(support: support);
    addTearDown(store.dispose);
    await store.load();
    await File(temporaryPathFor(file().path)).writeAsString('half a write');
    await store.update(store.value.copyWith(engineCores: 4));
    expect(store.problem, isNull);
    expect(Settings.fromJson(await file().readAsString()).engineCores, 4);
    await store.update(store.value.copyWith(engineCores: 6));
    expect(Settings.fromJson(await file().readAsString()).engineCores, 6);
  });

  test('a failed write is reported and the next change saves', () async {
    var fail = true;
    final store = SettingsStore(
      support: support,
      publish: (path, bytes) async {
        if (fail) throw const FileSystemException('disk full');
        await replaceFile(path, bytes);
      },
    );
    addTearDown(store.dispose);
    await store.load();
    await store.update(store.value.copyWith(engineCores: 4));
    expect(store.value.engineCores, 4, reason: 'the choice stays on screen');
    expect(store.problem, contains('could not be saved'));
    fail = false;
    await store.update(store.value.copyWith(engineLines: 5));
    expect(store.problem, isNull);
    final saved = Settings.fromJson(await file().readAsString());
    expect((saved.engineCores, saved.engineLines), (4, 5));
  });

  test(
    'training preferences survive a restart and invalid numbers are bounded',
    () async {
      final store = SettingsStore(support: support);
      addTearDown(store.dispose);
      await store.load();
      const options = TrainingOptions(
        learnLimit: 25,
        reviewLimit: 40,
        replyMillis: 1200,
        replayMistakes: false,
      );
      await store.update(store.value.copyWith(training: options));
      final next = SettingsStore(support: support);
      addTearDown(next.dispose);
      await next.load();
      expect(next.value.training, options);
      final invalid = Settings.fromJson(
        '{"training":{"learnLimit":-1,"replyDelay":99999,"drillLimit":10,"shuffleDrill":true}}',
      );
      expect(invalid.training.learnLimit, 0);
      expect(invalid.training.replyMillis, 2000);
      expect(invalid.training.reviewLimit, 0);
      expect(invalid.training.toJson(), isNot(contains('drillLimit')));
      expect(invalid.training.toJson(), isNot(contains('shuffleDrill')));
      expect(Settings.fromJson('{}').training, TrainingOptions.defaults);
    },
  );

  test('keys this build does not know are kept when it saves', () async {
    await file().writeAsString('{"engineCores": 2, "futureKey": {"a": 1}}');
    final store = SettingsStore(support: support);
    addTearDown(store.dispose);
    await store.load();
    await store.update(store.value.copyWith(engineCores: 3));
    final saved = jsonDecode(await file().readAsString()) as Map;
    expect(saved['futureKey'], {'a': 1});
    expect(saved['engineCores'], 3);
    expect(Settings.fromJson('{"x": 1}'), Settings.defaults);
  });

  group('the engine defaults', () {
    test('fresh settings use half of the machine and a desktop table', () {
      const fresh = Settings.defaults;
      expect(fresh.engineCores, Settings.autoCores);
      expect(fresh.coresOn(22), 11);
      expect(fresh.coresOn(1), 1);
      expect(fresh.engineMemoryMb, Settings.defaultMemoryMb);
      expect(fresh.analysisEngine, Settings.builtInEngine);
      final text = fresh.toJson();
      expect(jsonDecode(text) as Map, containsPair('engineCores', 0));
      expect(Settings.fromJson(text), fresh);
    });

    test('a chosen number is kept, inside the machine', () {
      final chosen = Settings.fromJson(
        Settings.defaults
            .copyWith(engineCores: 1, engineMemoryMb: 128)
            .toJson(),
      );
      expect(chosen.engineCores, 1, reason: 'chosen after the change');
      expect(chosen.engineMemoryMb, 128);
      expect(chosen.coresOn(22), 1);
      expect(
        Settings.defaults.copyWith(engineCores: 16).coresOn(8),
        8,
        reason: 'a file carried to a smaller computer',
      );
    });

    test('a long job leaves the board an eighth of the machine and never '
        'asks for more than is there', () {
      for (final (cores, machine, board, job) in [
        (Settings.autoCores, 1, 0, 1),
        (Settings.autoCores, 2, 1, 1),
        (Settings.autoCores, 4, 1, 2),
        (Settings.autoCores, 16, 2, 8),
        (16, 16, 2, 14),
        (4, 4, 1, 3),
        (1, 8, 1, 1),
      ]) {
        final s = Settings.defaults.copyWith(engineCores: cores);
        final reason = '$cores of $machine';
        expect(s.boardCoresBesideJob(machine), board, reason: reason);
        expect(s.jobCoresOn(machine), job, reason: reason);
      }
    });

    test('a file is read as written', () {
      final read = Settings.fromJson(
        '{"engineCores": 1, "engineMemoryMb": 128, "engineLines": 3}',
      );
      expect(read.engineCores, 1);
      expect(read.engineMemoryMb, 128);
    });

    test('the analysis engine round-trips', () async {
      final store = SettingsStore(support: support);
      addTearDown(store.dispose);
      await store.update(store.value.copyWith(analysisEngine: 'engine-1'));
      final next = SettingsStore(support: support);
      addTearDown(next.dispose);
      await next.load();
      expect(next.value.analysisEngine, 'engine-1');
      expect(next.value, store.value);
    });
  });

  test('the last place and the engine switch round-trip; a place that is '
      'not one is none', () {
    const left = Settings(
      lastPlace: SavedPlace(
        mode: 'pgnViewer',
        path: '/docs/games.pgn',
        section: 'Round 1',
        game: 3,
      ),
      engineOn: true,
    );
    final back = Settings.fromJson(left.toJson());
    expect(back, left);
    expect(back.lastPlace!.game, 3);
    expect(Settings.fromJson('{"lastPlace": 4}').lastPlace, isNull);
    expect(
      Settings.fromJson('{"lastPlace": {"path": "/x"}}').lastPlace,
      isNull,
    );
    expect(Settings.fromJson('{}').engineOn, isFalse);
  });

  test('a missing or mistyped field keeps its default', () {
    final read = Settings.fromJson('{"engineCores": 2, "engineLines": "x"}');
    expect(read.engineCores, 2);
    expect(read.engineLines, Settings.defaults.engineLines);
    expect(read.copyFilesIntoDocuments, isTrue);
  });

  test(
    'changes faster than the writes are all saved, the newest last',
    () async {
      final store = SettingsStore(support: support);
      addTearDown(store.dispose);
      await store.load();
      final problems = <String>[];
      store.addListener(() {
        if (store.problem case final problem?) problems.add(problem);
      });
      // Clicks on a stepper: no caller waits for the write before its own.
      await Future.wait([
        for (var cores = 2; cores <= 16; cores++)
          store.update(store.value.copyWith(engineCores: cores)),
      ]);
      expect(problems, isEmpty, reason: 'no write was reported lost');
      expect(Settings.fromJson(await file().readAsString()).engineCores, 16);
      final next = SettingsStore(support: support);
      addTearDown(next.dispose);
      await next.load();
      expect(next.problem, isNull);
      expect(next.value, store.value);
    },
  );

  test('a setting put back while its change is still being written is kept '
      'as put back', () async {
    final store = SettingsStore(support: support);
    addTearDown(store.dispose);
    await store.update(store.value.copyWith(engineCores: 2));
    unawaited(store.update(store.value.copyWith(engineCores: 4)));
    await store.update(store.value.copyWith(engineCores: 2));
    expect(store.value.engineCores, 2);
    final next = SettingsStore(support: support);
    addTearDown(next.dispose);
    await next.load();
    expect(next.value.engineCores, 2);
  });

  test('the same value again writes nothing', () async {
    final store = SettingsStore(support: support);
    addTearDown(store.dispose);
    var told = 0;
    store.addListener(() => told++);
    await store.update(Settings.defaults);
    expect(told, 0);
    expect(await file().exists(), isFalse);
  });

  test('a settings file that starts with a byte-order mark is read', () async {
    await file().writeAsString('\uFEFF{"engineCores": 3}');
    final store = SettingsStore(support: support);
    addTearDown(store.dispose);
    await store.load();
    expect(store.value.engineCores, 3);
  });

  test('the first save makes a Support folder that is not there yet', () async {
    final nested = Directory(p.join(support.path, 'a', 'b'));
    final store = SettingsStore(support: nested);
    addTearDown(store.dispose);
    await store.load();
    await store.update(store.value.copyWith(engineCores: 2));
    expect(store.problem, isNull);
    expect(
      File(p.join(nested.path, 'settings.json')).readAsStringSync(),
      contains('"engineCores": 2'),
    );
  });
}
