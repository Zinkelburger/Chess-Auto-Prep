import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/opponent_model.dart';
import 'package:chess_auto_prep/engines/move_policy.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/workspace/book/replies.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_policy.dart';

/// Answers at the start and fails everywhere else, counting every ask.
final class CountingPolicy implements MovePolicy {
  final asked = <String>[];

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) async {
    asked.add('${fen.position}@$elo');
    return fen == Fen.initial
        ? const ModelShares({'e2e4': 0.6, 'd2d4': 0.4})
        : const ModelFailed('no opinion');
  }
}

void main() {
  late CountingPolicy policy;
  late SettingsStore settings;
  late ReplyModel model;

  setUp(() {
    policy = CountingPolicy();
    settings = SettingsStore(initial: const Settings(opponentElo: 2000));
    model = ReplyModel(models: OpponentModels.same(policy), settings: settings);
  });

  tearDown(() => settings.dispose());

  test('a position is asked once per rating', () async {
    expect(await model.sharesAt(Fen.initial), {'e2e4': 0.6, 'd2d4': 0.4});
    await model.answerAt(Fen.initial);
    expect(policy.asked, hasLength(1));
    await settings.update(settings.value.copyWith(opponentElo: 1500));
    await model.answerAt(Fen.initial);
    expect(policy.asked, hasLength(2));
  });

  test('the chosen model is the one asked, and each model\'s answers are '
      'kept apart', () async {
    final dsc = CountingPolicy();
    final both = ReplyModel(
      models: EachModel(maia: policy, dsc: dsc),
      settings: settings,
    );
    await both.answerAt(Fen.initial);
    expect((policy.asked.length, dsc.asked.length), (1, 0));
    await settings.update(
      settings.value.copyWith(opponentModel: OpponentModel.dsc),
    );
    await both.answerAt(Fen.initial);
    await both.answerAt(Fen.initial);
    expect((policy.asked.length, dsc.asked.length), (1, 1));
    await settings.update(
      settings.value.copyWith(opponentModel: OpponentModel.maia),
    );
    await both.answerAt(Fen.initial);
    expect(
      (policy.asked.length, dsc.asked.length),
      (1, 1),
      reason: 'Maia\'s answer was kept while DSC was asked',
    );
  });

  test('a job keeps the model and rating it started with', () async {
    final dsc = CountingPolicy();
    final both = ReplyModel(
      models: EachModel(maia: policy, dsc: dsc),
      settings: settings,
    );
    final job = both.chosen;
    await settings.update(
      settings.value.copyWith(
        opponentModel: OpponentModel.dsc,
        opponentElo: 1500,
      ),
    );
    await job.sharesAt(Fen.initial);
    expect(job.model, OpponentModel.maia);
    expect(policy.asked, ['${Fen.initial.position}@2000']);
    expect(dsc.asked, isEmpty);
  });

  test('a failure is not kept, so the next ask tries again', () async {
    const after = Fen(
      'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
    );
    expect(await model.sharesAt(after), isNull);
    expect(await model.answerAt(after), isA<ModelFailed>());
    expect(policy.asked, hasLength(2));
  });
}
