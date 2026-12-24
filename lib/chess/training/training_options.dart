/// Preferences captured when a sitting starts; zero means no line limit.
final class TrainingOptions {
  const TrainingOptions({
    this.learnLimit = 10,
    this.reviewLimit = 0,
    this.replyMillis = 300,
    this.replayMistakes = true,
    this.rateReviews = false,
    this.repertoirePath = '',
    this.reviewAll = false,
    this.pausedScopes = const {},
  });

  final int learnLimit;
  final int reviewLimit;

  /// How long a right answer stands before the reply is played.
  final int replyMillis;
  final bool replayMistakes;

  /// Whether a reviewed line waits for the user's Again/Hard/Good/Easy,
  /// Anki's way, rather than being graded from its mistakes as Chessable
  /// grades it; the grade the mistakes earned is then the one Space takes.
  /// This applies to the quiz after learning a new line as well.
  final bool rateReviews;

  /// The dedicated trainer's last repertoire and review choice.
  final String repertoirePath;
  final bool reviewAll;

  /// Paused repertoires/chapters; individual line pauses live with progress.
  final Set<String> pausedScopes;

  static const defaults = TrainingOptions();

  TrainingOptions copyWith({
    int? learnLimit,
    int? reviewLimit,
    int? replyMillis,
    bool? replayMistakes,
    bool? rateReviews,
    String? repertoirePath,
    bool? reviewAll,
    Set<String>? pausedScopes,
  }) => TrainingOptions(
    learnLimit: learnLimit ?? this.learnLimit,
    reviewLimit: reviewLimit ?? this.reviewLimit,
    replyMillis: replyMillis ?? this.replyMillis,
    replayMistakes: replayMistakes ?? this.replayMistakes,
    rateReviews: rateReviews ?? this.rateReviews,
    repertoirePath: repertoirePath ?? this.repertoirePath,
    reviewAll: reviewAll ?? this.reviewAll,
    pausedScopes: pausedScopes ?? this.pausedScopes,
  );

  Map<String, Object> toJson() => {
    'learnLimit': learnLimit,
    'reviewLimit': reviewLimit,
    'replyDelay': replyMillis,
    'replayMistakes': replayMistakes,
    'rateReviews': rateReviews,
    'repertoirePath': repertoirePath,
    'reviewAll': reviewAll,
    'pausedScopes': pausedScopes.toList(),
  };

  factory TrainingOptions.fromJson(Object? value) {
    if (value is! Map<String, Object?>) return defaults;
    int number(String key, int fallback, int min, int max) {
      final n = value[key];
      return n is int ? n.clamp(min, max) : fallback;
    }

    // 700 was the delay nobody had chosen, under the name used before.
    final before = number('replyMillis', 700, 200, 2000);
    return TrainingOptions(
      repertoirePath: value['repertoirePath'] is String
          ? value['repertoirePath'] as String
          : '',
      reviewAll: value['reviewAll'] == true,
      pausedScopes: value['pausedScopes'] is List
          ? Set.unmodifiable(
              (value['pausedScopes'] as List).whereType<String>(),
            )
          : const {},
      learnLimit: number('learnLimit', 10, 0, 1000),
      reviewLimit: number('reviewLimit', 0, 0, 1000),
      replyMillis: number(
        'replyDelay',
        before == 700 ? 300 : before,
        200,
        2000,
      ),
      replayMistakes: value['replayMistakes'] is bool
          ? value['replayMistakes'] as bool
          : true,
      rateReviews: value['rateReviews'] is bool
          ? value['rateReviews'] as bool
          : false,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TrainingOptions &&
      learnLimit == other.learnLimit &&
      reviewLimit == other.reviewLimit &&
      replyMillis == other.replyMillis &&
      replayMistakes == other.replayMistakes &&
      rateReviews == other.rateReviews &&
      repertoirePath == other.repertoirePath &&
      reviewAll == other.reviewAll &&
      pausedScopes.length == other.pausedScopes.length &&
      pausedScopes.containsAll(other.pausedScopes);

  @override
  int get hashCode => Object.hash(
    learnLimit,
    reviewLimit,
    replyMillis,
    replayMistakes,
    rateReviews,
    repertoirePath,
    reviewAll,
    Object.hashAllUnordered(pausedScopes),
  );
}
