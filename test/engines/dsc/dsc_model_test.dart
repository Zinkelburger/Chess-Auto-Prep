import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/engines/dsc/dsc_model.dart';
import 'package:chess_auto_prep/engines/move_policy.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/shipped_onnx_runtime.dart';

/// The model the app ships.
const String _shippedModel = 'assets/dsc_23m_fen.onnx';

/// What the shipped file answers when it is asked through the encoder of
/// `chessds-dsc`, the package DSC is published with, by a newer ONNX
/// Runtime in Python: the number of legal moves and the likeliest three
/// with their shares (`tools/export_dsc_onnx.py` writes the file). Two
/// encoders that share nothing but the model agree to five decimals, so a
/// Dart answer that drifts from these has misread the network.
List<Map<String, Object?>> _published() =>
    ((jsonDecode(
                  File(
                    'test/fixtures/dsc/reference_answers.json',
                  ).readAsStringSync(),
                )
                as Map<String, Object?>)['positions']!
            as List<Object?>)
        .cast<Map<String, Object?>>();

Future<OpponentNetwork> _load(List<int> bytes) async =>
    switch (await DscModel.load(model: Uint8List.fromList(bytes))) {
      ModelReady(:final model) => model,
      ModelUnavailable(:final reason) => fail(reason),
    };

void main() {
  final runtime = shippedOnnxRuntime();
  final shipped = runtime != null && File(_shippedModel).existsSync();
  const needsShipped = 'needs the ONNX Runtime and the shipped DSC model';

  setUpAll(() {
    if (runtime != null) DynamicLibrary.open(runtime);
  });

  test(
    'the shipped model gives the shares the published encoder gets from '
    'it, for either side to move, promotions and en passant included',
    () async {
      final model = await _load(File(_shippedModel).readAsBytesSync());
      addTearDown(model.dispose);
      const patience = Duration(seconds: 60);
      for (final position in _published()) {
        final fen = position['fen']! as String;
        final elo = position['elo']! as int;
        final answer = await model.policy(Fen(fen), elo).timeout(patience);
        final shares = switch (answer) {
          ModelShares(:final shares) => shares,
          ModelFailed(:final reason) => fail(reason),
        };
        final where = '$fen at $elo';
        expect(shares, hasLength(position['legal']! as int), reason: where);
        final total = shares.values.fold<double>(0, (a, b) => a + b);
        expect(total, closeTo(1, 1e-6), reason: where);
        final likeliest = [
          for (final entry in position['top']! as List<Object?>)
            entry! as List<Object?>,
        ];
        expect(shares.keys.take(likeliest.length), [
          for (final entry in likeliest) entry.first,
        ], reason: where);
        for (final entry in likeliest) {
          expect(
            shares[entry.first],
            closeTo(entry.last! as double, 5e-5),
            reason: '${entry.first}, $where',
          );
        }
      }
    },
    skip: shipped ? false : needsShipped,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'the same position asked twice gives the same shares, and the rating '
    'changes them',
    () async {
      final model = await _load(File(_shippedModel).readAsBytesSync());
      addTearDown(model.dispose);
      Future<Map<String, double>> ask(int elo) async =>
          switch (await model.policy(Fen.initial, elo)) {
            ModelShares(:final shares) => shares,
            ModelFailed(:final reason) => fail(reason),
          };
      final first = await ask(2200);
      final again = await ask(2200);
      final stronger = await ask(2700);
      expect(again, first);
      expect(stronger.keys.toSet(), first.keys.toSet());
      expect(stronger['e2e4'], isNot(closeTo(first['e2e4']!, 1e-3)));
    },
    skip: shipped ? false : needsShipped,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'a run that fails inside the runtime is answered, and so is every '
    'question after it',
    () async {
      final model = await _load(wrongOnnxModel);
      // Far longer than one run takes; a question that is never answered
      // fails here rather than at the test's own timeout.
      const patience = Duration(seconds: 20);

      final first = await model.policy(Fen.initial, 2200).timeout(patience);
      expect(
        first,
        isA<ModelFailed>().having((f) => f.reason, 'reason', contains('DSC')),
      );
      final unread = await model
          .policy(const Fen('not a position'), 2200)
          .timeout(patience);
      expect(
        unread,
        isA<ModelFailed>().having((f) => f.reason, 'reason', contains('read')),
      );

      // Disposing while a question is on its way still answers it.
      final pending = model.policy(Fen.initial, 2200);
      model.dispose();
      expect(await pending.timeout(patience), isA<ModelFailed>());
      expect(
        await model.policy(Fen.initial, 2200),
        isA<ModelFailed>().having((f) => f.reason, 'reason', contains('shut')),
      );
    },
    skip: runtime == null
        ? 'needs the ONNX Runtime the onnxruntime package ships for Linux'
        : false,
  );

  test(
    'bytes that are no model at all are no model, not an exception',
    () async {
      final load = await DscModel.load(model: Uint8List.fromList([1, 2, 3]));
      expect(load, isA<ModelUnavailable>());
    },
    skip: runtime == null ? 'needs the ONNX Runtime' : false,
  );
}
