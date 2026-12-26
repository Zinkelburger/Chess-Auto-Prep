import 'package:chess_auto_prep/app/app_parts.dart';
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_sections.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_text.dart';
import 'package:path/path.dart' as p;

import 'memory_disk.dart';

/// What the lists, the tabs and Discard changes do to the files, asked for
/// however slow the disk is with what was asked before.
enum FileAct {
  open(writes: false),
  tab(writes: false),
  closeTab(writes: false),
  closeFile(writes: false),
  rename,
  renameFolder,
  move,
  delete,
  nextGame(writes: false),
  discard;

  const FileAct({this.writes = true});

  final bool writes;
}

T? _nth<T>(List<T> values, int n) =>
    values.isEmpty ? null : values[n % values.length];

/// Does [what] to the [n]th chapter, study, folder or tab there is.
Future<void> withFiles(AppParts parts, FileAct what, int n) async {
  final AppParts(:requests, :session) = parts;
  final (:library, :studies) = (
    library: parts.documents.library,
    studies: parts.documents.studies,
  );
  final folders = library.repertoires;
  final chapters = [for (final folder in folders) ...folder.chapters];
  final kept = studies.studies;
  final documents = requests.documents;
  // A chapter for an even number and a study for an odd one.
  final chapter = n.isEven ? _nth(chapters, n ~/ 2) : null;
  final study = n.isOdd ? _nth(kept, n ~/ 2) : null;
  final name = 'Renamed $n';
  switch (what) {
    // A page has no file to close.
    case FileAct.closeFile when requests.onPage:
      return;
    case FileAct.open:
      if (chapter != null) await requests.readInRepertoires(chapter, const []);
      if (study != null) await requests.openStudy(study);
    case FileAct.tab:
      if (_nth(documents.tabs.open, n) case final id?) {
        await documents.select(id);
      }
    case FileAct.closeTab:
      if (_nth(documents.tabs.open, n) case final id?) {
        await documents.close(id);
      }
    case FileAct.closeFile:
      await requests.closeFile();
    case FileAct.rename:
      if (chapter != null) await library.renameChapter(chapter, name);
      if (study != null) await studies.rename(study, name);
    case FileAct.renameFolder:
      if (_nth(folders, n) case final folder?) {
        await library.renameRepertoire(folder, name);
      }
    case FileAct.move:
      final to = _nth(folders, n ~/ 3);
      if (chapter != null && to != null) await library.moveChapter(chapter, to);
    case FileAct.delete:
      if (chapter != null) await library.deleteChapter(chapter);
      if (study != null) await studies.delete(study);
    case FileAct.nextGame:
      session.nextGame();
    case FileAct.discard:
      session.discardHeld();
  }
}

/// What is wrong with the document tabs of a window at rest, or null: the one
/// up is the page on screen or the document on the board, in the mode it
/// belongs to, and each names
/// a file that is there. A file [touched] by another program may be gone from
/// its tab's words.
String? tabsProblem(AppParts parts, MemoryDisk disk, Set<String> touched) {
  final AppParts(:requests, :session) = parts;
  final documents = requests.documents;
  final open = documents.tabs.open;
  final up = requests.onPage
      ? requests.mode
      : session.source ?? session.analysisPage;
  if (documents.tabs.selected != up) {
    return 'the tab up is ${documents.tabs.selected}, not $up';
  }
  if (open.toSet().length != open.length) return 'a document has two tabs';
  // Words a file did not take keep it on the board, whatever mode is shown.
  final kept = disk.wasFull || touched.isNotEmpty;
  if (!kept && !requests.onPage && documents.modeOnBoard != requests.mode) {
    return '${requests.mode} shows the board of ${documents.modeOnBoard}';
  }
  if (!kept && !requests.onPage && !documents.isUpIn(requests.mode)) {
    return 'the board up is someone else’s in ${requests.mode}';
  }
  for (final (id, mode) in documents.modes) {
    if (mode.shape == ModeShape.page) return 'a tab of $mode, a page';
    if (id is! ChapterRef || touched.contains(id.path)) continue;
    if (session.access.parkedIn(id.path) != null) continue;
    if (!_there(id, disk)) {
      return 'a tab of ${id.path}#${id.section}, which is no more';
    }
  }
  return null;
}

bool _there(ChapterRef ref, MemoryDisk disk) {
  final bytes = disk.files[ref.path];
  if (bytes == null) return false;
  if (p.equals(ref.path, tacticsAt) || ref.section == null) return true;
  return switch (readDocumentText(bytes)) {
    PlainText(:final text) || ForeignText(:final text) => namesAChapter(
      sectionsInText(text),
      ref.section,
    ),
    NotText() => true,
  };
}
