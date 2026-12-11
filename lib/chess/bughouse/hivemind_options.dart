/// Where Hivemind runs: the build the app ships, NVIDIA's TensorRT build
/// downloaded on request, or an executable the user chose.
enum HivemindRunOn { cpu, nvidia, custom }

/// How the Bughouse mode runs Hivemind, chosen in Settings ▸ Bughouse and
/// kept between launches. Every field has a default that works.
final class HivemindOptions {
  const HivemindOptions({
    this.runOn = HivemindRunOn.cpu,
    this.executable = '',
    this.thinkSeconds = defaultThinkSeconds,
  });

  final HivemindRunOn runOn;

  /// The executable [HivemindRunOn.custom] starts; empty until one is
  /// chosen. Kept when another choice is made, for the way back.
  final String executable;

  /// How long one analysis of the table thinks before it rests. With two
  /// boards whose movers are on different teams, the two searches share it.
  final int thinkSeconds;

  static const defaults = HivemindOptions();
  static const defaultThinkSeconds = 10;
  static const minThinkSeconds = 1;
  static const maxThinkSeconds = 120;

  Duration get thinkTime => Duration(seconds: thinkSeconds);

  /// Whether [other] runs the same engine, so a running process may stay.
  bool sameEngine(HivemindOptions other) =>
      other.runOn == runOn &&
      (runOn != HivemindRunOn.custom || other.executable == executable);

  HivemindOptions copyWith({
    HivemindRunOn? runOn,
    String? executable,
    int? thinkSeconds,
  }) => HivemindOptions(
    runOn: runOn ?? this.runOn,
    executable: executable ?? this.executable,
    thinkSeconds: thinkSeconds ?? this.thinkSeconds,
  );

  Map<String, Object?> toJson() => {
    'runOn': runOn.name,
    'executable': executable,
    'thinkSeconds': thinkSeconds,
  };

  /// Reads [value]; a field that is missing, of the wrong type or out of
  /// range keeps its default.
  factory HivemindOptions.fromJson(Object? value) {
    if (value is! Map<String, Object?>) return defaults;
    final runOn = HivemindRunOn.values
        .where((choice) => choice.name == value['runOn'])
        .firstOrNull;
    final executable = value['executable'];
    final seconds = value['thinkSeconds'];
    return HivemindOptions(
      runOn: runOn ?? defaults.runOn,
      executable: executable is String ? executable : defaults.executable,
      thinkSeconds:
          seconds is int &&
              seconds >= minThinkSeconds &&
              seconds <= maxThinkSeconds
          ? seconds
          : defaults.thinkSeconds,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HivemindOptions &&
      other.runOn == runOn &&
      other.executable == executable &&
      other.thinkSeconds == thinkSeconds;

  @override
  int get hashCode => Object.hash(runOn, executable, thinkSeconds);
}
