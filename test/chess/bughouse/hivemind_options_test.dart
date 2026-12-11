// How the Bughouse mode runs Hivemind, as the settings keep it.
import 'package:chess_auto_prep/chess/bughouse/hivemind_options.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the defaults run the built-in build for ten seconds', () {
    const options = HivemindOptions.defaults;
    expect(options.runOn, HivemindRunOn.cpu);
    expect(options.executable, isEmpty);
    expect(options.thinkTime, const Duration(seconds: 10));
  });

  test('what is saved is read back the same', () {
    const options = HivemindOptions(
      runOn: HivemindRunOn.custom,
      executable: '/opt/hivemind/hivemind',
      thinkSeconds: 45,
    );
    final read = HivemindOptions.fromJson(options.toJson());
    expect(read, options);
    expect(read.hashCode, options.hashCode);
    expect(read == HivemindOptions.defaults, isFalse);
  });

  test(
    'a field that is missing, mistyped or out of range keeps its default',
    () {
      expect(HivemindOptions.fromJson(null), HivemindOptions.defaults);
      expect(HivemindOptions.fromJson('cpu'), HivemindOptions.defaults);
      expect(
        HivemindOptions.fromJson(<String, Object?>{}),
        HivemindOptions.defaults,
      );
      final read = HivemindOptions.fromJson(<String, Object?>{
        'runOn': 'quantum',
        'executable': 7,
        'thinkSeconds': '10',
      });
      expect(read, HivemindOptions.defaults);
      for (final seconds in [0, 121, -5]) {
        expect(
          HivemindOptions.fromJson({'thinkSeconds': seconds}).thinkSeconds,
          10,
          reason: '$seconds',
        );
      }
      for (final seconds in [1, 120]) {
        expect(
          HivemindOptions.fromJson({'thinkSeconds': seconds}).thinkSeconds,
          seconds,
        );
      }
      // One bad field does not cost the others.
      final partly = HivemindOptions.fromJson(<String, Object?>{
        'runOn': 'nvidia',
        'thinkSeconds': 999,
      });
      expect(partly.runOn, HivemindRunOn.nvidia);
      expect(partly.thinkSeconds, 10);
    },
  );

  test('a running engine stays for another thinking time, and goes when '
      'the settings name another engine', () {
    const cpu = HivemindOptions.defaults;
    expect(cpu.sameEngine(cpu.copyWith(thinkSeconds: 30)), isTrue);
    expect(cpu.sameEngine(cpu.copyWith(runOn: HivemindRunOn.nvidia)), isFalse);
    // The executable only matters while it is the one that runs.
    expect(cpu.sameEngine(cpu.copyWith(executable: '/other')), isTrue);
    const mine = HivemindOptions(
      runOn: HivemindRunOn.custom,
      executable: '/mine',
    );
    expect(mine.sameEngine(mine.copyWith(executable: '/other')), isFalse);
    expect(mine.sameEngine(mine.copyWith(thinkSeconds: 3)), isTrue);
  });

  test('the executable chosen is kept through another choice', () {
    const mine = HivemindOptions(
      runOn: HivemindRunOn.custom,
      executable: '/mine',
    );
    expect(mine.copyWith(runOn: HivemindRunOn.cpu).executable, '/mine');
  });
}
