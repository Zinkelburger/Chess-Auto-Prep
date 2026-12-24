import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/chapter_edit.dart';
import '../../chess/pgn/chapter_sections.dart';
import '../../chess/pgn/games_written.dart';
import '../../chess/pgn/line_id_pins.dart';
import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/disk_problems.dart';
import '../../storage/document_ref.dart';
import '../../storage/edit_scope.dart';
import '../../storage/pgn_document_store.dart' as store;
import '../../storage/reference_change.dart';
import 'parsed_files.dart';

/// What reading a document for the workspace came to: the chapter to show,
/// or the sentence saying why there is none.
sealed class DocumentRead {
  const DocumentRead();
}

final class DocumentShown extends DocumentRead {
  const DocumentShown({
    required this.chapter,
    required this.view,
    required this.revision,
    required this.readOnly,
  });

  /// What goes on the board: the file, one game of it, or one chapter of a
  /// course file.
  final Chapter chapter;

  /// Where that chapter sits in its file, for one chapter of a course file;
  /// null when the chapter is the whole file or one game of it.
  final SectionView? view;

  /// The revision every later save is checked against.
  final Revision revision;

  /// Why this app may not write the file, or null when it may.
  final String? readOnly;
}

final class DocumentUnread extends DocumentRead {
  const DocumentUnread(this.reason, {this.gone = false});

  final String reason;

  /// Whether there is no such document any more, rather than one that could
  /// not be read now.
  final bool gone;
}

/// Reads [ref] through [documents] as the chapter the workspace shows.
/// [game] reads one game of the file as the whole document, which is what a
/// study chapter is; null merges its games, or takes the chapter [ref]
/// names in a course file. The file's bytes are always read, and name the
/// revision; [parsed] spares parsing text it has parsed before. A game or
/// chapter the file does not have is refused, unless [nearest] will do.
///
/// Never throws: a read or parse that fails, off the UI isolate or not, is
/// logged and answered [DocumentUnread], so the document already up stays.
Future<DocumentRead> readDocument(
  store.PgnDocumentStore documents,
  ChapterRef ref, {
  int? game,
  ParsedFiles? parsed,
  bool nearest = false,
}) async {
  try {
    return await _readDocument(
      documents,
      ref,
      game: game,
      parsed: parsed,
      nearest: nearest,
    );
  } on Object catch (error) {
    log.w('read ${ref.path}', error);
    return DocumentUnread(failedBecause('Could not read ${ref.name}.', error));
  }
}

Future<DocumentRead> _readDocument(
  store.PgnDocumentStore documents,
  ChapterRef ref, {
  int? game,
  ParsedFiles? parsed,
  required bool nearest,
}) async {
  switch (await documents.open(ref)) {
    case store.Opened(:final text, :final revision, :final readOnly):
      final (:file, :view) = await readShown(
        ref,
        text,
        game: game,
        parsed: parsed,
      );
      // A chapter the file does not have would otherwise open as every
      // game merged, which looks like a chapter and is not one.
      final noGame = game != null && game >= file.lines.length;
      final noChapter = _isEmpty(view);
      if (noGame && !nearest) {
        return DocumentUnread('${ref.name} has no chapter ${game + 1}');
      }
      if (noChapter && !nearest) {
        return DocumentUnread(
          '${ref.name} is no longer in its file',
          gone: true,
        );
      }
      final shown = noGame || noChapter
          ? shownPart(file, game: game, section: ref.section)
          : (chapter: view?.chapter ?? file, view: view);
      return DocumentShown(
        chapter: shown.chapter,
        view: shown.view,
        revision: revision,
        readOnly: readOnly,
      );
    case store.Absent():
      return DocumentUnread('${ref.name} is no longer on disk', gone: true);
    case store.Unreadable(:final detail):
      return DocumentUnread('Could not read ${ref.name}: $detail');
  }
}

/// [text], the file [ref] names, as read for the workspace: the whole file
/// or the one [game] of it, and — for one chapter of a course file — where
/// that chapter sits in it.
Future<({Chapter file, SectionView? view})> readShown(
  ChapterRef ref,
  String text, {
  int? game,
  ParsedFiles? parsed,
}) async {
  final name = ref.fileName;
  final file = parsed == null
      ? await readChapter(name: name, text: text, game: game)
      : await parsed.read(path: ref.path, name: name, text: text, game: game);
  return (file: file, view: game == null ? partOf(file, ref.section) : null);
}

/// What the workspace shows of a document, and where in its file that is.
typedef ShownDocument = ({Chapter chapter, SectionView? view});

/// The file [shown] is of, whichever part of it is on the board.
Chapter fileOf(ShownDocument shown) => shown.view?.file ?? shown.chapter;

/// [file] on its game [game], or its last when it has fewer; with no game,
/// on its chapter [section], or its first when no game is called by it.
ShownDocument shownPart(Chapter file, {int? game, String? section}) {
  final last = file.lines.length - 1;
  if (game != null && last >= 0) {
    final at = game > last ? last : game;
    return (chapter: file.game == at ? file : withGame(file, at), view: null);
  }
  final whole = file.game == null ? file : withEveryGame(file);
  final part = partOf(whole, section);
  final view = _isEmpty(part)
      ? partOf(whole, sectionAfter(whole, section))
      : part;
  return (chapter: view?.chapter ?? whole, view: view);
}

/// Whether [part] is a chapter no game of its file is called by.
bool _isEmpty(SectionView? part) => part != null && part.places.isEmpty;

/// Why [file], as unsaved changes leave it, has no part to show for [ref] on
/// its [game], or null when it has.
String? noPartOf(Chapter file, ChapterRef ref, int? game) {
  if (game != null) {
    return game < file.lines.length
        ? null
        : '${ref.name} has no chapter ${game + 1}';
  }
  return _isEmpty(partOf(file, ref.section))
      ? 'No line of ${ref.name} is left in your changes'
      : null;
}

/// [made], an edit of a file, still showing the game that was at [game]
/// before it, or the one now nearest there when the edit took that out.
ChapterEdit onItsGame(ChapterEdit made, int? game) {
  if (made is! ChapterEdited || game == null) return made;
  final last = made.chapter.lines.length - 1;
  final now = made.games.order.indexOf(game);
  final at = now >= 0
      ? now
      : game > last
      ? last
      : game;
  return at < 0 ? made : ChapterEdited(withGame(made.chapter, at), made.games);
}

/// [version] of a file on the kind of part the board shows: a game while it
/// shows games, else a chapter. It is the part up, [game] or [section] — or,
/// when the board need not [stay] there, the one the version was on.
ShownDocument partLike(
  ShownDocument version, {
  required int? game,
  required String? section,
  required bool stay,
}) {
  final onGame = version.chapter.game != null;
  if (game != null) {
    final there = onGame && (!stay || version.chapter.game == game);
    return there ? version : shownPart(fileOf(version), game: game);
  }
  if (!onGame && (!stay || version.view?.section == section)) return version;
  return shownPart(fileOf(version), section: section);
}

/// [shown] of a file now called [name]. A chapter called by its own section
/// keeps that name.
ShownDocument renamedShown(ShownDocument shown, String name) {
  final view = shown.view;
  if (view == null) {
    return (chapter: renamedChapter(shown.chapter, name), view: null);
  }
  final chapter = view.section == null
      ? renamedChapter(view.chapter, name)
      : view.chapter;
  return (
    chapter: chapter,
    view: SectionView(
      file: renamedChapter(view.file, name),
      section: view.section,
      places: view.places,
      stamp: view.stamp,
      chapter: chapter,
    ),
  );
}

// An undo meets what [readDocument] refuses to open — a game the file does
// not have, a chapter no game is called by — whenever it takes back the
// edit that made them. The version it put back is already the file, so it
// cannot refuse: it shows the nearest thing to where the user was.

/// [file], the version an undo put back, on the game whose text [showing]
/// is ([showingGame]); when the file does not hold it, on the game at the
/// same index, or its last game when the undo took back the one added there.
Chapter gameAfterUndo(Chapter file, String? showing) {
  final shown = showingGame(file, showing);
  final game = shown.game;
  final last = shown.lines.length - 1;
  if (game == null || game <= last || last < 0) return shown;
  return withGame(shown, last);
}

/// The chapter [view] of a course [file], the version an undo put back —
/// unless the undo took back the name its games were given, which leaves no
/// game called by it. Then it is the chapter those games, at [places] before
/// the undo, are called now; the file's first when none of them is left.
({Chapter chapter, SectionView? view}) chapterAfterUndo(
  Chapter file,
  SectionView view,
  List<int> places,
) {
  if (view.places.isNotEmpty) return (chapter: view.chapter, view: view);
  final kept = [
    for (final at in places)
      if (at < file.lines.length) at,
  ];
  final named = kept.isEmpty ? view.section : sectionOf(file.lines[kept.first]);
  final shown = partOf(file, sectionAfter(file, named));
  return (chapter: shown?.chapter ?? file, view: shown);
}

/// An edit of the chapter on the board as its file takes it: the file's
/// text, the scope the store checks that text against, and the chapter to
/// show afterwards — with its [SectionView] when it is one chapter of a
/// course file.
typedef Landing = ({
  String text,
  EditScope scope,
  Chapter chapter,
  SectionView? view,
});

/// [landed] also changing [references], which the store writes with it.
Landing? withReferenceChanges(Landing? landed, ReferenceChanges? references) =>
    references == null || landed == null
    ? landed
    : (
        text: landed.text,
        scope: withReferences(landed.scope, references),
        chapter: landed.chapter,
        view: landed.view,
      );

/// [edited], an edit of [before] placed by [games], as its file writes it.
///
/// A chapter that is its whole file is written as it is, with the ids the
/// edit would change pinned ([withIdsPinned]); [written], when the edit said
/// only which games it wrote, is the scope, widened by the games a pin
/// rewrote. A chapter of a course file ([view]) goes back into its file
/// ([spliced]) and the file is written.
///
/// Null when a game the edit added could not be given its chapter's name.
Landing? landing(
  Chapter before,
  SectionView? view,
  Chapter edited,
  GamesArranged games, {
  GamesWritten? written,
}) {
  if (view == null) {
    final pinned = withIdsPinned(before, edited, games);
    return (
      text: writeChapter(pinned.chapter),
      scope: written == null
          ? GamesRearranged(pinned.games)
          : GamesEdited(
              GamesWritten(
                rewritten: {...written.rewritten, ...pinned.games.rewritten},
                appended: written.appended,
              ),
            ),
      chapter: pinned.chapter,
      view: null,
    );
  }
  final back = spliced(view, edited, games);
  if (back == null) return null;
  return fileLanding(view.file, back.file, back.games, view.section);
}

/// [edited], an edit of the whole course [file] placed by [games], showing
/// its chapter [section] afterwards — or its first, when the edit left none
/// of that chapter's games.
Landing fileLanding(
  Chapter file,
  Chapter edited,
  GamesArranged games,
  String? section,
) {
  final edit = fileEdit(file, edited, games, section);
  return (
    text: writeChapter(edit.file),
    scope: GamesRearranged(edit.games),
    chapter: edit.shown.chapter,
    view: edit.shown,
  );
}
