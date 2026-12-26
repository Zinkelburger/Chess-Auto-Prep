import 'package:flutter/foundation.dart';

import '../../chess/bughouse/hivemind_options.dart';
import '../../storage/hivemind_gpu.dart';
import '../../storage/settings.dart';
import 'setting_rows.dart';

/// What the Bughouse rows show besides the settings: the NVIDIA build's
/// download (null where there is none, as on macOS), the GPU `nvidia-smi`
/// named — null when none answered, and [nvidiaKnown] false while it has
/// not been asked yet — why the built-in build cannot run here, what it
/// runs on, and the file dialog for another executable.
typedef BughouseFacts = ({
  HivemindGpu? gpu,
  String? nvidia,
  bool nvidiaKnown,
  String? builtInProblem,
  String builtInNote,
  Future<String?> Function() pickExecutable,
});

/// Settings ▸ Bughouse: where Hivemind runs and how long it thinks.
List<SettingRow> bughouseRows(
  Settings s,
  void Function(Settings Function(Settings now) edit) change,
  BughouseFacts facts,
) {
  void set(HivemindOptions Function(HivemindOptions now) edit) =>
      change((now) => now.copyWith(hivemind: edit(now.hivemind)));
  final h = s.hivemind;
  final gpu = facts.gpu;
  // A choice of NVIDIA kept from another machine reads as the CPU here.
  final runOn = h.runOn == HivemindRunOn.nvidia && gpu == null
      ? HivemindRunOn.cpu
      : h.runOn;
  final (hint, warn) = _runOnHint(runOn, facts);
  return [
    SettingRow(
      'Run Hivemind on',
      ChoiceSetting<HivemindRunOn>(
        options: [
          (HivemindRunOn.cpu, gpu == null ? 'Built in' : 'CPU (built in)'),
          if (gpu != null) (HivemindRunOn.nvidia, 'NVIDIA GPU'),
          (HivemindRunOn.custom, 'Other executable'),
        ],
        value: runOn,
        onChanged: (picked) => set((now) => now.copyWith(runOn: picked)),
      ),
      hint: hint,
      warn: warn,
      below: true,
    ),
    if (runOn == HivemindRunOn.nvidia && gpu != null)
      ...gpuRows(
        gpu.state,
        gpu.bundle.bytes,
        download: gpu.download,
        cancel: gpu.cancel,
        discard: gpu.discard,
        remove: gpu.remove,
      ),
    if (runOn == HivemindRunOn.custom)
      SettingRow(
        'Hivemind executable',
        ActionSetting('Choose…', () async {
          final path = await facts.pickExecutable();
          if (path != null) set((now) => now.copyWith(executable: path));
        }),
        hint: h.executable.isEmpty ? 'None chosen' : h.executable,
        warn: h.executable.isEmpty,
      ),
    SettingRow(
      'Thinking time',
      NumberSetting(
        value: h.thinkSeconds,
        min: HivemindOptions.minThinkSeconds,
        max: HivemindOptions.maxThinkSeconds,
        unit: 's',
        onChanged: (seconds) =>
            set((now) => now.copyWith(thinkSeconds: seconds)),
      ),
      hint: 'Per analysis; with both teams on move, their searches share it',
    ),
  ];
}

(String, bool) _runOnHint(HivemindRunOn runOn, BughouseFacts facts) =>
    switch (runOn) {
      HivemindRunOn.cpu => switch (facts.builtInProblem) {
        final problem? => (problem, true),
        null => (facts.builtInNote, false),
      },
      HivemindRunOn.nvidia when !facts.nvidiaKnown => (
        'Looking for an NVIDIA GPU…',
        false,
      ),
      HivemindRunOn.nvidia => switch (facts.nvidia) {
        final found? => (
          '$found. Needs a Turing or newer GPU and driver R580 or newer.',
          false,
        ),
        null => (
          'No NVIDIA GPU or driver was found (nvidia-smi did not answer), so '
              'this build will not run here.',
          true,
        ),
      },
      HivemindRunOn.custom => (
        'A Hivemind 3 executable of your own, started as it is',
        false,
      ),
    };

/// The NVIDIA build's rows when its download stands at [state] and the
/// whole of it is [bytes]: download it, follow it, resume or discard what
/// came of an unfinished one, or remove it.
List<SettingRow> gpuRows(
  GpuState state,
  int bytes, {
  required VoidCallback download,
  required VoidCallback cancel,
  required VoidCallback discard,
  required VoidCallback remove,
}) {
  final size = gigabytes(bytes);
  SettingRow unfinished(int partial) => SettingRow(
    'Unfinished download',
    ActionSetting('Discard', discard),
    hint: '${gigabytes(partial)} kept; discard to start again from nothing',
  );
  return switch (state) {
    GpuAbsent(partial: 0) => [
      SettingRow(
        'NVIDIA build',
        ActionSetting('Download $size', download),
        hint:
            'Hivemind with TensorRT, from its GitHub release; needs about '
            '6 GB free. Its first start builds an engine for this GPU, which '
            'takes several minutes.',
      ),
    ],
    GpuAbsent(:final partial) => [
      SettingRow(
        'NVIDIA build',
        ActionSetting('Resume', download),
        hint: '${gigabytes(partial)} of $size downloaded',
      ),
      unfinished(partial),
    ],
    GpuDownloading(:final received, :final total) => [
      SettingRow(
        'NVIDIA build',
        ActionSetting('Cancel', cancel),
        hint:
            'Downloading ${gigabytes(received)} of ${gigabytes(total)} '
            '(${(received * 100 / total).floor()}%)',
      ),
    ],
    GpuChecking() => [
      const SettingRow(
        'NVIDIA build',
        ActionSetting('Cancel', null),
        hint: 'Checking its SHA-256…',
      ),
    ],
    GpuExtracting() => [
      const SettingRow(
        'NVIDIA build',
        ActionSetting('Cancel', null),
        hint: 'Unzipping…',
      ),
    ],
    GpuInstalled() => [
      SettingRow(
        'NVIDIA build',
        ActionSetting('Remove', remove),
        hint:
            'Downloaded. Its first start builds an engine for this GPU, '
            'which takes several minutes.',
      ),
    ],
    GpuFailed(:final reason, :final partial) => [
      SettingRow(
        'NVIDIA build',
        ActionSetting(partial > 0 ? 'Resume' : 'Download $size', download),
        hint: reason,
        warn: true,
      ),
      if (partial > 0) unfinished(partial),
    ],
  };
}
