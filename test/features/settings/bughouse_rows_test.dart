// Settings ▸ Bughouse: where Hivemind runs, the NVIDIA build's download in
// each of its states, another executable, and the thinking time.
import 'dart:io';

import 'package:chess_auto_prep/chess/bughouse/hivemind_options.dart';
import 'package:chess_auto_prep/features/settings/bughouse_rows.dart';
import 'package:chess_auto_prep/features/settings/setting_controls.dart';
import 'package:chess_auto_prep/features/settings/setting_rows.dart';
import 'package:chess_auto_prep/storage/hivemind_gpu.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late HivemindGpu gpu;
  late Settings settings;
  String? picked;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('bughouse-rows-');
    gpu = HivemindGpu(
      root: Directory(p.join(temp.path, 'gpu')),
      bundle: linuxGpuBundle,
    );
    settings = const Settings();
    picked = null;
  });

  tearDown(() async {
    gpu.dispose();
    await temp.delete(recursive: true);
  });

  List<SettingRow> rows({
    HivemindGpu? download,
    bool withGpu = true,
    String? nvidia,
    bool nvidiaKnown = true,
    String? problem,
  }) => bughouseRows(settings, (edit) => settings = edit(settings), (
    gpu: withGpu ? download ?? gpu : null,
    nvidia: nvidia,
    nvidiaKnown: nvidiaKnown,
    builtInProblem: problem,
    builtInNote: 'Works on any computer; no download',
    pickExecutable: () async => picked,
  ));

  SettingRow row(List<SettingRow> all, String label) =>
      all.firstWhere((row) => row.label == label);

  void run(HivemindRunOn on) => settings = settings.copyWith(
    hivemind: settings.hivemind.copyWith(runOn: on),
  );

  test(
    'by default: the built-in build and the thinking time, nothing else',
    () {
      final all = rows();
      expect(all.map((row) => row.label), ['Run Hivemind on', 'Thinking time']);
      final where = row(all, 'Run Hivemind on');
      final choice = where.control as ChoiceSetting<HivemindRunOn>;
      expect(choice.value, HivemindRunOn.cpu);
      expect(choice.options.map((option) => option.$2), [
        'CPU (built in)',
        'NVIDIA GPU',
        'Other executable',
      ]);
      expect(where.hint, 'Works on any computer; no download');
      expect(where.warn, isFalse);
    },
  );

  test('a system the built-in build cannot run on says why, as a problem', () {
    final where = row(
      rows(problem: 'The built-in Hivemind needs glibc 2.28 or newer.'),
      'Run Hivemind on',
    );
    expect(where.hint, 'The built-in Hivemind needs glibc 2.28 or newer.');
    expect(where.warn, isTrue);
  });

  test('where there is no NVIDIA build it is not offered, and a choice of '
      'it kept from another machine reads as the built-in build', () {
    run(HivemindRunOn.nvidia);
    final all = rows(withGpu: false);
    final choice =
        row(all, 'Run Hivemind on').control as ChoiceSetting<HivemindRunOn>;
    expect(choice.options.map((option) => option.$2), [
      'Built in',
      'Other executable',
    ]);
    expect(choice.value, HivemindRunOn.cpu);
    expect(all.map((row) => row.label), isNot(contains('NVIDIA build')));
  });

  test('choosing writes the setting', () {
    (row(rows(), 'Run Hivemind on').control as ChoiceSetting<HivemindRunOn>)
        .onChanged(HivemindRunOn.nvidia);
    expect(settings.hivemind.runOn, HivemindRunOn.nvidia);
    (row(rows(), 'Thinking time').control as NumberSetting).onChanged(30);
    expect(settings.hivemind.thinkSeconds, 30);
    expect(settings.hivemind.runOn, HivemindRunOn.nvidia, reason: 'kept');
  });

  test('the thinking time is one to 120 seconds', () {
    final time = row(rows(), 'Thinking time');
    final number = time.control as NumberSetting;
    expect(
      (number.value, number.min, number.max, number.unit),
      (10, 1, 120, 's'),
    );
    expect(time.hint, contains('share it'));
  });

  group('the NVIDIA GPU', () {
    setUp(() => run(HivemindRunOn.nvidia));

    test('found by nvidia-smi is named, with what the build needs', () {
      final where = row(
        rows(nvidia: 'GPU 0: NVIDIA GeForce RTX 4070'),
        'Run Hivemind on',
      );
      expect(
        where.hint,
        'GPU 0: NVIDIA GeForce RTX 4070. Needs a Turing or newer GPU and '
        'driver R580 or newer.',
      );
      expect(where.warn, isFalse);
    });

    test('not found is a warning that the build will not run here', () {
      final where = row(rows(), 'Run Hivemind on');
      expect(where.hint, contains('nvidia-smi did not answer'));
      expect(where.warn, isTrue);
    });

    test('not asked yet says it is looking, without a warning', () {
      final where = row(rows(nvidiaKnown: false), 'Run Hivemind on');
      expect(where.hint, 'Looking for an NVIDIA GPU…');
      expect(where.warn, isFalse);
    });

    test('nothing downloaded: the button says the size, the hint what the '
        'first start costs', () {
      final build = row(rows(), 'NVIDIA build');
      final action = build.control as ActionSetting;
      expect(action.label, 'Download 2.0 GB');
      expect(action.run, isNotNull);
      expect(build.hint, contains('needs about 6 GB free'));
      expect(build.hint, contains('takes several minutes'));
    });
  });

  group('the NVIDIA build in each state', () {
    setUp(() => run(HivemindRunOn.nvidia));

    final asked = <String>[];

    /// The rows when the download stands at [state].
    List<SettingRow> at(GpuState state) => gpuRows(
      state,
      linuxGpuBundle.bytes,
      download: () => asked.add('download'),
      cancel: () => asked.add('cancel'),
      discard: () => asked.add('discard'),
      remove: () => asked.add('remove'),
    );

    setUp(asked.clear);

    void press(SettingRow row) => (row.control as ActionSetting).run!();

    test('part downloaded: resume, or discard to start again', () {
      final all = at(const GpuAbsent(partial: 512000000));
      final build = row(all, 'NVIDIA build');
      expect((build.control as ActionSetting).label, 'Resume');
      expect(build.hint, '512 MB of 2.0 GB downloaded');
      final rest = row(all, 'Unfinished download');
      expect((rest.control as ActionSetting).label, 'Discard');
      expect(rest.hint, contains('512 MB kept'));
      press(build);
      press(rest);
      expect(asked, ['download', 'discard']);
    });

    test('downloading: how far, and a way to stop', () {
      final build = row(
        at(const GpuDownloading(505261025, 2021044100)),
        'NVIDIA build',
      );
      expect((build.control as ActionSetting).label, 'Cancel');
      expect((build.control as ActionSetting).run, isNotNull);
      expect(build.hint, 'Downloading 505 MB of 2.0 GB (25%)');
      press(build);
      expect(asked, ['cancel']);
    });

    test('checking and unzipping say so, and cannot be cancelled', () {
      for (final (state, hint) in [
        (const GpuChecking(), 'Checking its SHA-256…'),
        (const GpuExtracting(), 'Unzipping…'),
      ]) {
        final build = row(at(state), 'NVIDIA build');
        expect(build.hint, hint);
        expect((build.control as ActionSetting).run, isNull);
      }
    });

    test('installed: it can be removed, and the first start is explained', () {
      final build = row(
        at(const GpuInstalled('/gpu/hivemind')),
        'NVIDIA build',
      );
      expect((build.control as ActionSetting).label, 'Remove');
      expect(build.hint, startsWith('Downloaded.'));
      expect(build.hint, contains('builds an engine for this GPU'));
      press(build);
      expect(asked, ['remove']);
    });

    test('failed: the reason as a problem, and the way on', () {
      final clean = row(
        at(const GpuFailed('The server answered HTTP 404.')),
        'NVIDIA build',
      );
      expect(clean.hint, 'The server answered HTTP 404.');
      expect(clean.warn, isTrue);
      expect((clean.control as ActionSetting).label, 'Download 2.0 GB');

      final kept = at(
        const GpuFailed('The download was interrupted.', partial: 900000000),
      );
      expect(
        (row(kept, 'NVIDIA build').control as ActionSetting).label,
        'Resume',
      );
      expect(kept.map((row) => row.label), contains('Unfinished download'));
    });
  });

  group('another executable', () {
    setUp(() => run(HivemindRunOn.custom));

    test('none chosen is a warning; choosing one writes its path', () async {
      var chosen = row(rows(), 'Hivemind executable');
      expect(chosen.hint, 'None chosen');
      expect(chosen.warn, isTrue);
      picked = '/opt/hivemind/hivemind';
      (chosen.control as ActionSetting).run!();
      await pumpEventQueue();
      expect(settings.hivemind.executable, '/opt/hivemind/hivemind');
      chosen = row(rows(), 'Hivemind executable');
      expect(chosen.hint, '/opt/hivemind/hivemind');
      expect(chosen.warn, isFalse);
    });

    test('a dialog closed without a file changes nothing', () async {
      settings = settings.copyWith(
        hivemind: settings.hivemind.copyWith(executable: '/kept'),
      );
      (row(rows(), 'Hivemind executable').control as ActionSetting).run!();
      await pumpEventQueue();
      expect(settings.hivemind.executable, '/kept');
    });

    test('the NVIDIA rows are not shown', () {
      expect(rows().map((row) => row.label), [
        'Run Hivemind on',
        'Hivemind executable',
        'Thinking time',
      ]);
    });
  });

  testWidgets('where Hivemind runs fits the Settings page: its three choices '
      'sit under the label and its longest hint', (tester) async {
    run(HivemindRunOn.nvidia);
    final all = rows(nvidia: 'GPU 0: NVIDIA GeForce RTX 4070 Laptop GPU');
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Center(
            // The width the Settings dialog leaves its rows.
            child: SizedBox(
              width: 547,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [for (final row in all) SettingRowView(row: row)],
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull, reason: 'nothing overflows');
    final label = tester.getRect(find.text('Run Hivemind on'));
    for (final choice in ['CPU (built in)', 'NVIDIA GPU', 'Other executable']) {
      final at = tester.getRect(find.text(choice));
      expect(at.top, greaterThan(label.bottom), reason: choice);
      expect(at.right, lessThanOrEqualTo(label.left + 547), reason: choice);
    }
    // A button stays beside its label.
    final build = tester.getRect(find.text('NVIDIA build'));
    final button = tester.getRect(find.text('Download 2.0 GB'));
    expect(button.left, greaterThan(build.right));
  });
}
