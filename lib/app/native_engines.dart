import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../chess/bughouse/hivemind_options.dart';
import '../chess/fen.dart';
import '../chess/opponent_model.dart';
import '../diagnostics/log.dart';
import '../engines/dsc/dsc_model.dart';
import '../engines/engine_supervisor.dart';
import '../engines/hivemind_engine.dart';
import '../engines/hivemind_install.dart';
import '../engines/maia/maia_model.dart';
import '../engines/move_policy.dart';
import '../engines/stockfish_install.dart';
import '../storage/hivemind_gpu.dart';

/// One bundled opponent network, loaded once, the first time anything asks.
///
/// Loading parses a 45 MB graph, so it is not done at start-up on the
/// chance nobody opens a repertoire; and every caller shares the one load,
/// so two panels asking at once do not build two sessions. A model that
/// cannot load answers every question with the reason, once logged, and
/// is not asked to load again: the assets do not change while the app runs.
final class ModelLaunch implements MovePolicy {
  ModelLaunch(this._name, this._read);

  /// The bundled Maia-3 network and its move table.
  ModelLaunch.maia()
    : this('Maia', () async {
        final model = await _asset('assets/maia3_simplified.onnx');
        final moves = await rootBundle.loadString(
          'assets/data/all_moves_maia3.json',
        );
        return MaiaModel.load(model: model, moveVocabulary: moves);
      });

  /// The bundled DSC-23M-FEN network.
  ModelLaunch.dsc()
    : this(
        'DSC',
        () async =>
            DscModel.load(model: await _asset('assets/dsc_23m_fen.onnx')),
      );

  static Future<Uint8List> _asset(String path) async {
    final bytes = await rootBundle.load(path);
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  }

  final String _name;
  final Future<ModelLoad> Function() _read;
  Future<ModelLoad>? _loading;

  Future<ModelLoad> _load() => _loading ??= _loadOnce();

  Future<ModelLoad> _loadOnce() async {
    try {
      final loaded = await _read();
      if (loaded case ModelUnavailable(:final reason)) {
        log.e('load the $_name model', reason);
      }
      return loaded;
    } on Object catch (error) {
      log.e('read the $_name assets', error);
      return ModelUnavailable('The opponent model could not be read: $error');
    }
  }

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) async => switch (await _load()) {
    ModelReady(:final model) => model.policy(fen, elo),
    ModelUnavailable(:final reason) => ModelFailed(reason),
  };

  void dispose() {
    unawaited(
      _loading?.then((loaded) {
        if (loaded case ModelReady(:final model)) model.dispose();
      }),
    );
  }
}

/// The opponent models a release bundles. Each loads the first time it is
/// asked, so the one nobody chose costs nothing.
final class BundledModels implements OpponentModels {
  final _launches = {
    OpponentModel.maia: ModelLaunch.maia(),
    OpponentModel.dsc: ModelLaunch.dsc(),
  };

  @override
  MovePolicy of(OpponentModel model) => _launches[model]!;

  void dispose() {
    for (final launch in _launches.values) {
      launch.dispose();
    }
  }
}

/// Where the workspace's Stockfish comes from: the bundled asset, installed
/// once under the support folder, then started under [engines] with the
/// threads and the table the settings give it.
Future<EngineStart> launchStockfish({
  required Directory support,
  required EngineSupervisor engines,
  required int cores,
  required int memoryMb,
}) async {
  final install = StockfishInstall(
    supportDirectory: support,
    readAsset: readBundledAsset,
  );
  final location = await install.locate();
  if (location case StockfishMissing(:final reason)) {
    log.e('install Stockfish', reason);
  }
  return switch (location) {
    StockfishMissing(:final reason) => StartFailed(reason),
    StockfishReady(:final path) => engines.start(
      path,
      options: {'Threads': '$cores', 'Hash': '$memoryMb'},
    ),
  };
}

/// The bundle has no way to ask whether an asset exists, only to load it.
Future<Uint8List?> readBundledAsset(String asset) async {
  try {
    final data = await rootBundle.load(asset);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } on FlutterError {
    return null;
  }
}

/// Hivemind as [options] say to run it, started under [engines]: the
/// bundled CPU build, installed into the support folder and checked against
/// its manifest; the NVIDIA build [gpu] downloaded; or the executable the
/// user chose. A GPU build or a chosen executable that does not start says
/// why and offers the CPU build. [preparing] hears a first GPU start
/// building its TensorRT engine; [abandoned] completing stops one that is
/// still starting ([EngineSupervisor.startHivemind]).
Future<HivemindStart> launchHivemind({
  required Directory support,
  required EngineSupervisor engines,
  required HivemindOptions options,
  HivemindGpu? gpu,
  void Function(String note)? preparing,
  Future<void>? abandoned,
}) async {
  final HivemindLaunch launch;
  switch (options.runOn) {
    case HivemindRunOn.cpu:
      final install = HivemindInstall(
        supportDirectory: support,
        readAsset: readBundledAsset,
      );
      switch (await install.locate()) {
        case HivemindMissing(:final reason):
          return HivemindStartFailed(reason);
        case HivemindReady(launch: final ready):
          launch = ready;
      }
    case HivemindRunOn.nvidia:
      await gpu?.refresh();
      final launcher = gpu?.launcher;
      if (launcher == null) {
        return const HivemindStartFailed(
          'The NVIDIA build is not downloaded. Download it in Settings ▸ '
          'Bughouse.',
          offerCpu: true,
        );
      }
      launch = (
        executable: launcher,
        directory: p.dirname(launcher),
        gpu: true,
      );
    case HivemindRunOn.custom:
      final path = options.executable;
      if (path.isEmpty || !await File(path).exists()) {
        return HivemindStartFailed(
          path.isEmpty
              ? 'No Hivemind executable is chosen. Choose one in Settings ▸ '
                    'Bughouse.'
              : '$path is not there. Choose another in Settings ▸ Bughouse.',
          offerCpu: true,
        );
      }
      launch = (executable: path, directory: p.dirname(path), gpu: false);
  }
  final started = await engines.startHivemind(
    launch,
    onPreparing: preparing,
    abandoned: abandoned,
  );
  return switch (started) {
    HivemindStartFailed(:final reason)
        when options.runOn != HivemindRunOn.cpu =>
      HivemindStartFailed(reason, offerCpu: true),
    _ => started,
  };
}

/// What `nvidia-smi -L` names (`GPU 0: NVIDIA GeForce RTX 4070 …`), or null
/// when it does not answer: no NVIDIA driver, or no NVIDIA GPU. Only to
/// recommend the NVIDIA build or warn that it will not run; nothing is
/// downloaded on its word.
Future<String?> nvidiaGpu() async {
  if (!Platform.isLinux && !Platform.isWindows) return null;
  try {
    final result = await Process.run('nvidia-smi', [
      '-L',
    ]).timeout(const Duration(seconds: 5));
    final first = '${result.stdout}'.trim().split('\n').first.trim();
    if (result.exitCode != 0 || !first.startsWith('GPU')) return null;
    return first.replaceFirst(RegExp(r'\s*\(UUID:.*\)$'), '');
  } on Object {
    return null;
  }
}
