import 'dart:async';

import 'package:chess_auto_prep/features/pgn_viewer/pgn_viewer.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/pgn_export.dart';
import 'package:chess_auto_prep/storage/pgn_file_import.dart';
import 'package:chess_auto_prep/storage/pgn_file_picker.dart';
import 'package:chess_auto_prep/storage/recent_pgn_files.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/storage/viewer_places.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/explorer/file_filter.dart';

import 'scripted_store.dart';

/// Where the downloaded collections live in these tests.
const collectionsRoot = '/Documents/pgn_collections';

ChapterRef collectionRef(String name) =>
    ChapterRef.at('$collectionsRoot/$name.pgn');

/// A recent-files list the test writes, and that records what was saved.
final class ScriptedRecentFiles implements RecentFiles {
  ScriptedRecentFiles([this.listing = const RecentFilesListed([])]);

  RecentFilesRead listing;

  /// Whether the next save lands.
  bool accepting = true;
  Future<void>? beforeSave;

  /// Every list that was saved, in order.
  final saved = <List<String>>[];

  @override
  Future<RecentFilesRead> load() async => listing;

  @override
  Future<bool> save(List<String> paths) async {
    saved.add(List.of(paths));
    if (accepting) listing = RecentFilesListed(saved.last);
    if (beforeSave case final gate?) await gate;
    return accepting;
  }
}

/// An import that copies nothing: a path under the collections root is
/// inside Documents; any other is answered as the test says.
final class ScriptedImport implements PgnFileImport {
  /// What a path outside Documents becomes; null fails the import.
  String? copyTo;

  /// Holds the import while the user chooses where to go next.
  Future<void>? beforeImport;

  /// Every path asked about, in order.
  final asked = <String>[];

  /// What [read] answers, by path; a path not here cannot be read.
  final picked = <String, FutureOr<PickedRead>>{};

  /// Every path read, in order.
  final reads = <String>[];

  /// What [read] throws instead of answering, by path.
  final throws = <String, Object>{};

  @override
  Future<PickedRead> read(String path) async {
    reads.add(path);
    if (throws[path] case final error?) throw error;
    return picked[path] ?? const PickedUnread('no such file', missing: true);
  }

  @override
  Future<ImportResult> insideDocuments(String path) async {
    asked.add(path);
    if (beforeImport case final gate?) await gate;
    if (path.startsWith('/Documents/')) {
      return FileToOpen(path, copied: false);
    }
    final copy = copyTo;
    if (copy == null) return const ImportFailed('no room');
    return FileToOpen(copy, copied: true);
  }
}

/// A file dialog whose answer the test writes.
final class ScriptedPicker implements PgnFilePicker {
  ScriptedPicker([this.answer]);

  String? answer;

  /// The folder each dialog was asked to start in.
  final startedIn = <String?>[];

  /// The files each dialog was asked to offer.
  final offered = <List<String>>[];

  @override
  Future<String?> pickPgn({
    String? startIn,
    List<String> extensions = pgnExtensions,
  }) async {
    startedIn.add(startIn);
    offered.add(extensions);
    return answer;
  }
}

/// A downloaded collection: three games with the tags a list shows.
const threeGameFile = '''
[Event "Tata Steel"]
[Site "Wijk aan Zee"]
[Date "2024.01.13"]
[White "Carlsen, Magnus"]
[Black "Nakamura, Hikaru"]
[Result "1-0"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 1-0

[Event "Tata Steel"]
[Date "2024.01.14"]
[White "Ding, Liren"]
[Black "Giri, Anish"]
[Result "1/2-1/2"]

1. d4 Nf6 2. c4 e6 1/2-1/2

[Event "Club night"]
[Date "????.??.??"]
[White "?"]
[Black "?"]
[Result "*"]

1. c4 *
''';

/// A game with no id of its own, spelled as a file may spell it and as
/// the app does not: `0-0`, a disambiguation it does not need, a promotion with
/// no `=` and checks with no `+`.
const oddlySpelledGame = '''
[Event "Casual"]
[Date "2024.02.01"]
[White "White"]
[Black "Black"]
[Result "*"]
[SetUp "1"]
[FEN "8/4P3/2k5/8/8/8/8/RN2K2R w KQ - 0 1"]

1. 0-0 Kd5 2. Nbd2 Kc6 3. e8Q Kb6 4. Qb8 Kc5 *
''';

/// Everything a viewer test needs: a scripted store holding [text] under
/// [name] in the collections folder, a session over it, and the viewer.
final class ViewerFixture {
  ViewerFixture._({
    required this.store,
    required this.saver,
    required this.session,
    required this.viewer,
    required this.filter,
    required this.recent,
    required this.picker,
    required this.import,
    required this.settings,
    required this.ref,
  });

  final ScriptedDocumentStore store;
  final DocumentSaver saver;
  final DocumentSession session;
  final PgnViewer viewer;

  /// Applies as soon as it is set: no rest in these tests.
  final FileFilter filter;
  final ScriptedRecentFiles recent;
  final ScriptedPicker picker;
  final ScriptedImport import;

  /// In memory only; a test flips a value on it.
  final SettingsStore settings;
  final ChapterRef ref;

  String get onDisk => switch (store.documents[ref]) {
    Opened(:final text) => text,
    _ => '',
  };

  /// Opens [ref] the way the shell does: on its first game, then told to
  /// the viewer.
  Future<void> open({int game = 0}) async {
    await session.open(ref, game: game);
    await viewer.opened(ref);
  }

  void dispose() {
    viewer.dispose();
    filter.dispose();
    settings.dispose();
    session.dispose();
    saver.dispose();
  }
}

Future<ViewerFixture> viewerOver(
  String text, {
  String name = 'games',
  ViewerPlaces? places,
  PgnExport? exporter,
  RecentFilesRead recent = const RecentFilesListed([]),
  String? readOnly,
}) async {
  final ref = collectionRef(name);
  final store = ScriptedDocumentStore()
    ..documents[ref] = Opened(text, scriptedRevision(text), readOnly: readOnly);
  final saver = DocumentSaver(store, delay: Duration.zero);
  final session = DocumentSession(store, saver);
  final recentFiles = ScriptedRecentFiles(recent);
  final picker = ScriptedPicker();
  final import = ScriptedImport();
  final settings = SettingsStore();
  final filter = FileFilter(session, delay: Duration.zero);
  final viewer = PgnViewer(
    places: places,
    exporter: exporter,
    recent: recentFiles,
    picker: picker,
    import: import,
    settings: settings,
    session: session,
    filter: filter,
    collections: collectionsRoot,
  );
  return ViewerFixture._(
    store: store,
    saver: saver,
    session: session,
    viewer: viewer,
    filter: filter,
    recent: recentFiles,
    picker: picker,
    import: import,
    settings: settings,
    ref: ref,
  );
}
