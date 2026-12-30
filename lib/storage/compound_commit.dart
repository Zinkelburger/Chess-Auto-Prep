/// Exact before/after words for one existing PGN participant.
final class CompoundDocument {
  const CompoundDocument({
    required this.path,
    required this.before,
    required this.after,
  });

  final String path;
  final String before;
  final String after;

  @override
  bool operator ==(Object other) =>
      other is CompoundDocument &&
      other.path == path &&
      other.before == before &&
      other.after == after;

  @override
  int get hashCode => Object.hash(path, before, after);
}

/// A retained edit: PGNs and what refers to them. Every participant belongs
/// to the same guarded inverse and exact retry.
sealed class CompoundCommit {
  const CompoundCommit({required this.id, required this.primary});

  final String id;
  final CompoundDocument primary;

  /// The PGNs it rewrites, [primary] first: publication order is fixed in the
  /// retained manifest.
  List<CompoundDocument> get documents;

  /// The id of the commit that takes this one back, the same each time it
  /// is asked for: `<id>-undo`, then `-undo2`, `-undo3`… as an undo is redone
  /// and undone again. It grows by a digit, not a word, so it stays inside
  /// what an operation id may be.
  String get inverseId {
    final undo = _undoSuffix.firstMatch(id);
    if (undo == null) return '$id-undo';
    final times = int.tryParse(undo[1]!) ?? 1;
    return '${id.substring(0, undo.start)}-undo${times + 1}';
  }

  static final _undoSuffix = RegExp(r'-undo(\d*)$');
}

/// One PGN whose sections were renamed, and the books that name them; null
/// where there is no file of books.
final class BooksCommit extends CompoundCommit {
  const BooksCommit({
    required super.id,
    required super.primary,
    required this.booksBefore,
    required this.booksAfter,
  });

  final String? booksBefore;
  final String? booksAfter;

  @override
  List<CompoundDocument> get documents => [primary];
}

/// Two PGNs that lines moved between, and their training files; none where no
/// line had training.
final class PairCommit extends CompoundCommit {
  PairCommit({
    required super.id,
    required super.primary,
    required this.secondary,
    List<CompoundTraining> training = const [],
  }) : training = List.unmodifiable(training);

  final CompoundDocument secondary;
  final List<CompoundTraining> training;

  @override
  List<CompoundDocument> get documents => [primary, secondary];
}

/// Exact snapshots of a training file participating in a line move and undo.
final class CompoundTraining {
  const CompoundTraining({
    required this.name,
    required this.before,
    required this.after,
  });
  final String name;
  final String? before;
  final String? after;
  CompoundTraining get inverse =>
      CompoundTraining(name: name, before: after, after: before);
  Map<String, Object?> toJson() => {
    'name': name,
    'before': before,
    'after': after,
  };

  @override
  bool operator ==(Object other) =>
      other is CompoundTraining &&
      other.name == name &&
      other.before == before &&
      other.after == after;

  @override
  int get hashCode => Object.hash(name, before, after);
}
