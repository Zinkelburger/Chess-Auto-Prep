import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../chess/training/schedule.dart';
import '../../chess/training/training_options.dart';
import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/document_repository.dart';
import '../../storage/settings_store.dart';
import '../../workspace/book/repertoire_catalog.dart';

/// How much Train in Repertoires takes in: a chapter, every chapter of its
/// repertoire, or every chapter of the opening book in use.
enum TrainScope { chapter, repertoire, book }

/// What Train in Repertoires takes in. A chapter that comes up on the board
/// is what is trained ([enter]); the wider scopes last while the same one
/// stays up. Browsing never starts or replaces a lesson.
final class TrainingSelection extends ChangeNotifier {
  TrainingSelection(this.catalog, this.settings)
    : _seen = catalog?.inputsRevision ?? 0 {
    catalog?.addListener(_catalogChanged);
  }

  final RepertoireCatalog? catalog;
  final SettingsStore? settings;

  /// Whether this says what is trained: not in Study, which trains the
  /// document on the board.
  bool active = false;

  /// The repertoire's folder, and the chapter on Train last; empty and null
  /// while there is none.
  String root = '';
  ChapterRef? chapter;
  TrainScope _scope = TrainScope.repertoire;
  final Set<LineKey> picked = {};
  bool choosing = false;

  /// The chapter on the board that the scope has taken account of.
  ChapterRef? _taken;

  TrainScope get scope => _scope;

  void chooseLines(bool on) {
    choosing = on;
    picked.clear();
    notifyListeners();
  }

  void _endChoosing() {
    choosing = false;
    picked.clear();
  }

  TrainingOptions get options => settings?.value.training ?? _options;
  TrainingOptions _options = TrainingOptions.defaults;
  List<RepertoireFolder> get repertoires => catalog?.repertoires ?? const [];
  RepertoireFolder? get repertoire =>
      repertoires.where((r) => r.path == root).firstOrNull;

  /// Train comes up, or the board changes under it, with [board] the chapter
  /// there. One not seen before is what is trained from now on; the same one
  /// leaves the scope as it was. With no repertoire's chapter up, the
  /// repertoire last trained is offered whole.
  void enter(ChapterRef? board) {
    final came = !active;
    active = true;
    if (came) _endChoosing();
    final at = _inRepertoire(board) ? board : null;
    if (at != null && at != _taken) return showChapter(at);
    if (!came) return;
    if (root.isEmpty) root = options.repertoirePath;
    notifyListeners();
    _adoptOnly();
  }

  bool _inRepertoire(ChapterRef? ref) =>
      ref != null && catalog?.repertoireOf(ref.path) != null;

  /// [board] is up only to be looked at, such as the place of a mistake, or
  /// as the last run left it: the scope does not follow it.
  void looksAt(ChapterRef? board) => _taken = board;

  /// Trains [ref] alone.
  void showChapter(ChapterRef ref) {
    chapter = ref;
    _taken = ref;
    _show(TrainScope.chapter, catalog?.repertoireOf(ref.path) ?? root);
  }

  /// Trains every chapter of [repertoire].
  void showRepertoire(RepertoireFolder repertoire) {
    if (repertoire.path != root) chapter = null;
    _show(TrainScope.repertoire, repertoire.path);
  }

  /// Trains the opening book in use.
  void showBook() => _show(TrainScope.book, root);

  /// The scope control: the chapter last trained, or its repertoire, or the
  /// book. A repertoire with no chapter seen yet starts at its first.
  void choose(TrainScope scope) {
    if (scope == TrainScope.chapter) {
      chapter ??= repertoire?.chapters.firstOrNull;
      if (chapter == null) return;
    }
    _show(scope, root);
  }

  void _show(TrainScope scope, String at) {
    active = true;
    _scope = scope;
    root = at;
    _endChoosing();
    if (root != options.repertoirePath && root.isNotEmpty) {
      update(options.copyWith(repertoirePath: root));
    } else {
      notifyListeners();
    }
  }

  /// With nothing chosen and one repertoire to train, that one is the
  /// choice: the list may be read after Train is entered.
  void _adoptOnly() {
    if (!active || root.isNotEmpty || repertoires.length != 1) return;
    showRepertoire(repertoires.single);
  }

  /// The catalog's [RepertoireCatalog.inputsRevision] last followed.
  int _seen;

  void _catalogChanged() {
    _followMove();
    _adoptOnly();
  }

  /// A repertoire or chapter renamed or moved takes the choice of it and its
  /// pauses along. Both are settings keyed by path, so without this a
  /// renamed repertoire is no longer chosen and a paused chapter's lines
  /// come back into Learn and Review under its new name.
  void _followMove() {
    final catalog = this.catalog!;
    if (catalog.inputsRevision == _seen) return;
    _seen = catalog.inputsRevision;
    final change = catalog.admittedChange;
    final to = change?.movedTo;
    if (change == null || change.kind != DocumentChangeKind.moved) return;
    if (to == null) return;
    String? moved(String path) => p.equals(path, change.path)
        ? to
        : p.isWithin(change.path, path)
        ? p.join(to, p.relative(path, from: change.path))
        : null;
    LineKey followed(LineKey key) => switch (moved(key.source)) {
      final source? => (source: source, id: key.id),
      null => key,
    };
    final before = (root, chapter, {...picked});
    root = moved(root) ?? root;
    if (chapter case final ref?) {
      chapter = ref.inFile(moved(ref.path) ?? ref.path);
    }
    if (_taken case final ref?) {
      _taken = ref.inFile(moved(ref.path) ?? ref.path);
    }
    picked
      ..clear()
      ..addAll(before.$3.map(followed));
    final scopes = {
      for (final key in options.pausedScopes) _movedScope(key, moved) ?? key,
    };
    final path = moved(options.repertoirePath);
    if (path == null && setEquals(scopes, options.pausedScopes)) {
      if (before.$1 != root ||
          before.$2?.path != chapter?.path ||
          !setEquals(before.$3, picked)) {
        notifyListeners();
      }
      return;
    }
    update(
      options.copyWith(
        repertoirePath: path,
        pausedScopes: Set.unmodifiable(scopes),
      ),
    );
  }

  /// [key] — a repertoire's folder, or a chapter's [chapterKey] — where
  /// [moved] put it; null when it did not move.
  static String? _movedScope(String key, String? Function(String) moved) {
    if (!key.startsWith('[')) return moved(key);
    final Object? decoded;
    try {
      decoded = jsonDecode(key);
    } on FormatException catch (error) {
      log.w('follow the paused training scope $key', error);
      return null;
    }
    if (decoded case [final String path, final String? section]) {
      final to = moved(path);
      return to == null ? null : jsonEncode([to, section]);
    }
    return null;
  }

  @override
  void dispose() {
    catalog?.removeListener(_catalogChanged);
    super.dispose();
  }

  /// Study's Train tab trains the document on the board instead.
  void followDocument() {
    if (!active && !choosing) return;
    active = false;
    _endChoosing();
    notifyListeners();
  }

  void pick(LineKey key, bool on) {
    on ? picked.add(key) : picked.remove(key);
    notifyListeners();
  }

  static String chapterKey(ChapterRef ref) =>
      jsonEncode([ref.path, ref.section]);

  /// Whether the whole repertoire holding [ref] is paused.
  bool repertoirePausedFor(ChapterRef ref) =>
      options.pausedScopes.contains(catalog?.repertoireOf(ref.path) ?? root) ||
      _loose(ref.path) && options.pausedScopes.contains(catalog!.root);

  /// Whether [path] is a PGN directly in the repertoires folder. Older
  /// versions kept the pause of one under that folder.
  bool _loose(String path) =>
      catalog != null && p.equals(p.dirname(path), catalog!.root);
  bool chapterPaused(ChapterRef ref) =>
      repertoirePausedFor(ref) ||
      options.pausedScopes.contains(chapterKey(ref));

  /// Whether what is trained is paused as a whole: its chapters or their
  /// repertoire. A book is not paused; its chapters may be.
  bool get scopePaused => switch (scope) {
    TrainScope.chapter => chapter != null && chapterPaused(chapter!),
    TrainScope.repertoire =>
      options.pausedScopes.contains(root) ||
          _loose(root) && options.pausedScopes.contains(catalog!.root),
    TrainScope.book => false,
  };

  /// Pauses or resumes what is trained. Resuming a chapter whose repertoire
  /// is paused resumes that; its own pause, if any, stays.
  void pause(bool paused) {
    final ref = scope == TrainScope.chapter ? chapter : null;
    pauseScope(
      paused,
      chapter: ref == null || !paused && repertoirePausedFor(ref) ? null : ref,
    );
  }

  /// Pauses or resumes [chapter], or with none the repertoire.
  void pauseScope(bool paused, {ChapterRef? chapter}) {
    final key = chapter == null ? root : chapterKey(chapter);
    final next = {...options.pausedScopes};
    paused ? next.add(key) : next.remove(key);
    if (!paused && chapter == null && _loose(root)) next.remove(catalog!.root);
    update(options.copyWith(pausedScopes: Set.unmodifiable(next)));
  }

  void update(TrainingOptions next) {
    _options = next;
    final store = settings;
    if (store != null) {
      unawaited(store.update(store.value.copyWith(training: next)));
    }
    notifyListeners();
  }
}
