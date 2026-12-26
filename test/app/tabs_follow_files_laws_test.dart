import 'dart:async';
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/request_result.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_sections.dart';
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/features/library/library_state.dart';
import 'package:chess_auto_prep/features/study/studies_state.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' show Opened;
import 'package:chess_auto_prep/storage/player_files.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/storage/study_files.dart';
import 'package:chess_auto_prep/storage/viewer_drafts.dart';
import 'package:chess_auto_prep/workspace/document/document_history.dart'
    show KeptBoard;
import 'package:chess_auto_prep/workspace/document/document_projection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/document_agreement.dart';
import '../support/props.dart';
import '../support/scripted_store.dart';
import '../support/study_fixture.dart';
import '../support/viewer_fixture.dart';
import '../support/window_fixture.dart';

/// The laws of the document tabs while files are renamed, moved, deleted and
/// closed under them, and modes change while the disk is slow: a tab names a
/// document that is there, belongs to one mode and is up in no other; it
/// keeps its place and its mode through a rename, goes only when it is closed
/// or its document is no more, and no unsaved word is ever in no place. Pages
/// and analysis boards have tabs like any other: one that was seen stays until
/// it is closed, but for an untouched board whose tab a document opened on it
/// takes, and walking through the modes leaves no more than one empty board
/// behind. Each person opened in Players has their own tabs. A tab the user
/// closed is closed, whatever else they ask for before the disk answers; and
/// the next launch has the same files and pages in the same places.
void main() {
  forAllAsync(
    'a tab goes with its document',
    _cases,
    (steps) => _Run(steps).run().timeout(const Duration(seconds: 30)),
    runs: 120,
    regressions: const [
      // Staying in a mode whose file gave way to one for another mode.
      [
        (_Do.open, 369, hurried: true),
        (_Do.open, 715, hurried: true),
        (_Do.mode, 3225, hurried: false),
      ],
      // The same tab closed twice while its chapter is being saved.
      [
        (_Do.open, 0, hurried: false),
        (_Do.open, 41, hurried: false),
        (_Do.closeFile, 0, hurried: false),
        (_Do.comment, 1, hurried: true),
        (_Do.close, 1237, hurried: true),
        (_Do.close, 1956, hurried: false),
      ],
      // Back to an empty board that is gone, with another in the row.
      [
        (_Do.open, 1315, hurried: false),
        (_Do.mode, 2859, hurried: false),
        (_Do.back, 0, hurried: false),
        (_Do.back, 0, hurried: false),
      ],
      // A file read again over its unsaved changes.
      [
        (_Do.open, 2478, hurried: false),
        (_Do.discard, 724, hurried: false),
        (_Do.deletedOutside, 940, hurried: false),
        (_Do.open, 2086, hurried: true),
        (_Do.park, 921, hurried: false),
      ],
      // Close file with nothing up while it is read.
      [(_Do.open, 608, hurried: true), (_Do.closeFile, 0, hurried: false)],
      // A chapter opened as its rename begins.
      [
        (_Do.delete, 0, hurried: false),
        (_Do.rename, 1828, hurried: true),
        (_Do.open, 1099, hurried: false),
      ],
      // A folder renamed while another file comes up in place of its chapter.
      [
        (_Do.open, 1890, hurried: false),
        (_Do.open, 843, hurried: true),
        (_Do.renameFolder, 15, hurried: true),
      ],
      // A file opened while a closed tab's next one is still read.
      [
        (_Do.open, 232, hurried: false),
        (_Do.open, 144, hurried: false),
        (_Do.tab, 195, hurried: false),
        (_Do.close, 1215, hurried: true),
        (_Do.open, 3046, hurried: false),
      ],
      // Another tab picked while a file is read, and back from it.
      [
        (_Do.open, 0, hurried: false),
        (_Do.open, 69, hurried: true),
        (_Do.tab, 0, hurried: false),
        (_Do.back, 0, hurried: false),
      ],
      // The study up deleted while the viewer's file is read.
      [
        (_Do.open, 847, hurried: false),
        (_Do.delete, 1095, hurried: true),
        (_Do.open, 189, hurried: true),
      ],
      // A chapter renamed on its way from the viewer, whose own file it
      // called off.
      [
        (_Do.delete, 0, hurried: false),
        (_Do.open, 1538, hurried: true),
        (_Do.open, 145, hurried: true),
        (_Do.rename, 3256, hurried: false),
      ],
      // Close file while a mode's own tab is read.
      [
        (_Do.delete, 0, hurried: false),
        (_Do.open, 3396, hurried: false),
        (_Do.open, 2364, hurried: false),
        (_Do.closeFile, 0, hurried: false),
        (_Do.mode, 104, hurried: true),
        (_Do.closeFile, 1, hurried: false),
      ],
      // An edit taken back from the list of Players, whose page has no board.
      [
        (_Do.read, 0, hurried: false),
        (_Do.open, 2731, hurried: false),
        (_Do.comment, 0, hurried: false),
        (_Do.open, 4082, hurried: false),
        (_Do.mode, 2332, hurried: false),
        (_Do.undo, 2, hurried: false),
      ],
      // A tab closed behind the page that is up, and a new one from there.
      [
        (_Do.open, 608, hurried: false),
        (_Do.mode, 7, hurried: false),
        (_Do.close, 0, hurried: false),
        (_Do.add, 0, hurried: false),
        (_Do.mode, 5, hurried: false),
        (_Do.close, 1, hurried: false),
      ],
      // An empty board asked for while the viewer's first file is read.
      [(_Do.open, 2468, hurried: true), (_Do.board, 0, hurried: false)],
      // A tab closed behind a page, beside an empty board.
      [
        (_Do.add, 0, hurried: false),
        (_Do.mode, 7, hurried: false),
        (_Do.close, 586, hurried: false),
        (_Do.mode, 1018, hurried: false),
      ],
      // A tab closed while a file for another mode is read.
      [
        (_Do.mode, 3701, hurried: false),
        (_Do.open, 868, hurried: true),
        (_Do.close, 1134, hurried: false),
      ],
      // Someone removed whose board nothing was done on.
      [
        (_Do.removePerson, 0, hurried: false),
        (_Do.person, 969, hurried: false),
        (_Do.mode, 1210, hurried: false),
        (_Do.removePerson, 2561, hurried: false),
      ],
      // A second board beside the one a person was opened on.
      [(_Do.person, 265, hurried: false), (_Do.board, 0, hurried: false)],
      // The tab of the file Back is reading closed.
      [
        (_Do.open, 397, hurried: false),
        (_Do.park, 3146, hurried: false),
        (_Do.back, 0, hurried: true),
        (_Do.close, 494, hurried: false),
      ],
      // Back to an empty board that is gone, from another.
      [
        (_Do.open, 145, hurried: false),
        (_Do.close, 0, hurried: false),
        (_Do.back, 0, hurried: false),
      ],
      // A file renamed as the changes to it are parked in its tab.
      [
        (_Do.delete, 3975, hurried: false),
        (_Do.open, 2893, hurried: false),
        (_Do.renameFolder, 932, hurried: false),
        (_Do.park, 1222, hurried: true),
        (_Do.rename, 2203, hurried: false),
        (_Do.tab, 2746, hurried: false),
      ],
      // The file up deleted as a new tab is asked for, with words it had not
      // saved.
      [
        (_Do.open, 15, hurried: false),
        (_Do.person, 0, hurried: false),
        (_Do.delete, 0, hurried: false),
        (_Do.renameUnderPick, 963, hurried: false),
        (_Do.comment, 797, hurried: true),
        (_Do.add, 1712, hurried: true),
        (_Do.delete, 384, hurried: false),
      ],
      // The file up deleted as its tab is closed.
      [
        (_Do.add, 0, hurried: false),
        (_Do.open, 3786, hurried: false),
        (_Do.delete, 2129, hurried: true),
        (_Do.closeFile, 1, hurried: false),
      ],
    ],
    timeout: const Timeout(Duration(minutes: 20)),
  );
}

enum _Do {
  open(10),
  tab(6),
  nextTab(2),
  add(3),
  close(3),
  closeFile(3),
  mode(8),
  person(5),
  removePerson(1),
  board(2),
  back(3),
  forward(1),
  rename(8),
  renameFolder(3),
  renameUnderPick(4),
  delete(5),
  deletedOutside(1),
  game(3),
  comment(6),
  read(4),
  park(6),
  edit(2),
  keep(2),
  discard(3),
  undo(4),
  redo(2);

  const _Do(this.weight);
  final int weight;
}

/// [hurried], the next step is taken before the disk answers this one.
typedef _Step = (_Do what, int n, {bool hurried});

final _whats = frequency([
  for (final what in _Do.values) (what.weight, Generator((_) => what)),
]);

final Generator<List<_Step>> _cases = Generator(
  (r) => [
    for (var i = r.between(3, 24); i > 0; i--)
      (_whats.sample(r), r.nextInt(1 << 12), hurried: r.chance(25)),
  ],
  shrinker: (steps) sync* {
    for (var size = steps.length ~/ 2; size > 0; size ~/= 2) {
      for (var at = 0; at + size <= steps.length; at += size) {
        yield [...steps.take(at), ...steps.skip(at + size)];
      }
    }
    for (final (at, (what, n, :hurried)) in steps.indexed) {
      if (hurried) yield [...steps]..[at] = (what, n, hurried: false);
      if (n > 0) yield [...steps]..[at] = (what, n ~/ 2, hurried: hurried);
    }
  },
);

const _course = '''
// Color: White

[Event "Ruy"]
[ChapterName "Open games"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 *

[Event "Alapin"]
[ChapterName "Sicilian"]

1. e4 c5 2. c3 *

[Event "Advance"]
[ChapterName "French"]

1. e4 e6 2. d4 d5 3. e5 *
''';
const _sideline = '// Color: White\n\n[Event "Sidelines"]\n\n1. d4 Nf6 *\n';

/// Checkpoints in memory; one set aside is kept, as on the disk.
final class _Drafts implements ViewerDrafts {
  final kept = <String, ViewerDraft>{};
  final aside = <ViewerDraft>[];

  @override
  Future<void> keep(ViewerDraft draft, {ViewerDraft? previous}) async =>
      kept[draft.path] = draft;

  @override
  Future<ViewerDraft?> find(String path) async => kept[path];

  @override
  Future<void> drop(ViewerDraft draft) async {
    if (draft.matches(kept[draft.path])) kept.remove(draft.path);
  }

  @override
  Future<void> setAside(String path) async {
    if (kept.remove(path) case final draft?) aside.add(draft);
  }
}

final class _Run {
  _Run(this.steps);

  final List<_Step> steps;
  final drafts = _Drafts();
  late final w = WindowFixture(viewerDrafts: drafts, players: people);
  final people = MemoryPlayers();

  /// The notes typed and not saved, thrown away or taken back.
  final unsaved = <String>{};
  int _names = 0;

  Future<void> run() async {
    void put(String path, String text) =>
        w.store.documents[ChapterRef.at(path)] = Opened(
          text,
          scriptedRevision(text),
        );
    put('/repertoires/KID/Sidelines.pgn', _sideline);
    put('/repertoires/Course/Course.pgn', _course);
    put('$studiesRoot/Openings.pgn', threeChapterStudy);
    put('$studiesRoot/Endgames.pgn', twoChapterStudy);
    put(collectionRef('Games').path, threeGameFile);
    put(collectionRef('More').path, threeGameFile);
    for (final name in ['Jane Doe', 'Bob Roe', 'Ann Poe']) {
      await people.savePlayer(Player.create(name));
    }
    try {
      await w.parts.start();
      await _rest();
      for (final (index, step) in steps.indexed) {
        try {
          await _take(step);
        } on TestFailure catch (failure) {
          throw TestFailure('after step $index, $step:\n${failure.message}');
        }
      }
      w.store.hold = false;
      w.store.releaseAll();
      await Future.wait(waiting);
      await _rest();
      await _laws();
      if (steps.length % 3 == 0) await _nextLaunch();
    } finally {
      w.store.hold = false;
      w.store.releaseAll();
      w.dispose();
    }
  }

  /// The steps the disk has not answered yet.
  final waiting = <Future<void>>[];

  /// Takes [step] and looks at the laws once everything is answered; a
  /// hurried one waits with those before it.
  Future<void> _take(_Step step) async {
    if (waiting.isEmpty) _noteTheRow();
    final before = _tabs();
    final row = [...w.requests.documents.tabs.open];
    final untouched = _untouched(w.requests.documents.tabs.selected);
    final settled = waiting.isEmpty;
    w.store.hold = step.hurried;
    final done = _step(step);
    if (step.hurried) {
      waiting.add(done);
      return pumpEventQueue();
    }
    w.store.releaseAll();
    await done;
    await Future.wait(waiting);
    waiting.clear();
    await _rest();
    await _laws();
    _closedAreGone();
    if (!settled) return _nothingElseLost();
    _kept(step.$1, before);
    _rowKept(step, row, untouched: untouched);
  }

  /// Everything under way is over, and the lists say what the disk has.
  Future<void> _rest() async {
    await pumpEventQueue(times: 60);
    _list();
    await w.library.refresh();
    await w.studies.refresh();
    await pumpEventQueue(times: 60);
  }

  // The documents there are.

  Map<String, String> get _files => {
    for (final MapEntry(:key, :value) in w.store.documents.entries)
      if (value case Opened(:final text)) key.path: text,
  };

  bool _there(DocumentRef ref) => switch (_files[ref.path]) {
    // Only a course chapter is a part of its file.
    final _? when !p.isWithin('/repertoires', ref.path) => true,
    final text? => namesAChapter(sectionsInText(text), ref.section),
    null => false,
  };

  List<ChapterRef> _under(String root) =>
      [
        for (final MapEntry(key: path, value: text) in _files.entries)
          if (p.isWithin(root, path))
            if (root == '/repertoires')
              for (final section in sectionsInText(text))
                ChapterRef.at(path, section: section)
            else
              ChapterRef.at(path),
      ]..sort(
        (a, b) => '${a.path}#${a.section}'.compareTo('${b.path}#${b.section}'),
      );

  void _list() {
    final folders = <String, List<ChapterRef>>{};
    for (final ref in _under('/repertoires')) {
      (folders[p.dirname(ref.path)] ??= []).add(ref);
    }
    w.chapterFiles.listing = Repertoires([
      for (final MapEntry(key: path, value: chapters) in folders.entries)
        RepertoireFolder(
          name: p.basename(path),
          path: path,
          modified: DateTime(2026),
          chapters: chapters,
        ),
    ]);
    w.studyFiles.listing = StudiesListed(_under(studiesRoot));
  }

  // The laws.

  Map<Object, Mode> _tabs() => {
    for (final (id, mode) in w.requests.documents.modes) id: mode,
  };

  /// The boards asked for with `+`.
  final _asked = <Object>{};

  bool _untouched(Object id) =>
      id is KeptBoard &&
      id.isBlank(
        id == w.session.analysisPage && w.session.isScratch
            ? w.session.chapter
            : null,
      );

  /// What became of the tabs there were in the [row] before [step]: only the
  /// one closed is gone, and one of an [untouched] board that was up, when
  /// what came up, a file or a board with something on it, has its place.
  void _rowKept(_Step step, List<Object> row, {required bool untouched}) {
    final (what, n, hurried: _) = step;
    final tabs = w.requests.documents.tabs;
    final closed = what == _Do.close ? row[n % row.length] : null;
    for (final id in row) {
      if (id is ChapterRef || id == closed || tabs.isOpen(id)) continue;
      // Someone's own, who is no more, and nothing was done on it.
      if (what == _Do.removePerson && _untouchedThen.contains(id)) continue;
      expect(untouched, isTrue, reason: 'the tab of $id is lost');
      final came = tabs.open.where((now) => !row.contains(now));
      final taken = came.any((now) => now is ChapterRef || !_untouched(now));
      expect(taken, isTrue, reason: 'nothing came in place of $id');
      untouched = false;
    }
    if (what == _Do.add) {
      expect(tabs.open, [...row, tabs.selected], reason: 'a new tab, and up');
      expect(w.requests.onPage, isFalse);
    }
  }

  // What the steps since the disk had last answered everything may have done.
  var _rowThen = <Object>[];
  var _untouchedThen = <Object>{};
  var _askedThen = 0;

  /// The tabs closed since, each with whether it was then shut, and those
  /// asked for again after.
  final _closed = <Object, bool>{};

  void _noteTheRow() {
    _rowThen = [...w.requests.documents.tabs.open];
    _untouchedThen = _rowThen.where(_untouched).toSet();
    _askedThen = w.question.asked.length;
    _closed.clear();
  }

  /// The tabs the user closed and did not ask for again are gone, unless
  /// they chose to stay with words not yet saved.
  void _closedAreGone() {
    if (w.question.asked.length > _askedThen) return;
    for (final MapEntry(key: id, value: shut) in _closed.entries) {
      expect(shut, isTrue, reason: 'the tab of $id was not closed');
      final open = w.requests.documents.tabs.isOpen(id);
      expect(open, isFalse, reason: 'the tab of $id came back');
    }
  }

  /// Hurried or not, no page and no board with something on it goes unless
  /// it was closed.
  void _nothingElseLost() {
    for (final id in _rowThen) {
      if (id is ChapterRef || _untouchedThen.contains(id)) continue;
      final kept = _shut.contains(id) || w.requests.documents.tabs.isOpen(id);
      expect(kept, isTrue, reason: 'the tab of $id is lost');
    }
  }

  /// Every board and page whose tab was closed at some time.
  final _shut = <Object>{};

  /// Steps that ask for nothing but tabs, so what is closed under them can
  /// not have been put up again by anything but a pick of its tab.
  static const _tabsAlone = {_Do.tab, _Do.nextTab, _Do.add, _Do.close};

  Future<void> _close(Object id) async {
    final documents = w.requests.documents;
    final closes = documents.tabs.tabOf(id).closes;
    _shut.add(id);
    // One closed already is on its way out for the first of the two, which
    // answers whether it went.
    final first = closes && !_closed.containsKey(id);
    if (first) _closed[id] = true;
    final closed = await documents.close(id);
    if (first && !closed && documents.tabs.isOpen(id)) {
      if (_closed.containsKey(id)) _closed[id] = false;
    }
  }

  /// The app opened again has the files and pages that were in the row, in
  /// their places, and is on the one that was up.
  Future<void> _nextLaunch() async {
    w.parts.windowLeft();
    final (row, up) = (w.requests.documents.tabs, w.requests.documents);
    final kept = [
      for (final id in row.open)
        if (id is Mode || id is ChapterRef && _there(id)) id,
    ];
    final next = WindowFixture(
      settings: SettingsStore(initial: w.settings.value),
      players: people,
    );
    try {
      next.store.documents
        ..clear()
        ..addAll(w.store.documents);
      await next.parts.start();
      await next.parts.resumed;
      await pumpEventQueue(times: 60);
      final tabs = next.requests.documents.tabs;
      expect(tabs.open.where((id) => id is! KeptBoard), kept);
      if (kept.contains(up.tabs.selected)) {
        expect(tabs.selected, up.tabs.selected, reason: 'where it was left');
        expect(tabs.open, kept, reason: 'an empty board nobody opened');
      }
    } finally {
      next.dispose();
    }
  }

  Future<void> _laws() async {
    final (session, requests) = (w.session, w.requests);
    final documents = requests.documents;
    final open = documents.tabs.open;
    expectDocumentAgrees(session);
    expect(
      documents.tabs.selected,
      requests.onPage ? requests.mode : session.source ?? session.analysisPage,
    );
    expect(open.toSet(), hasLength(open.length), reason: 'one tab each');
    expect(
      {for (final id in open) documents.tabs.tabOf(id).title},
      hasLength(open.length),
      reason: 'no two tabs read alike',
    );
    final empty = [
      for (final (id, mode) in documents.modes)
        if (_untouched(id) && !_asked.contains(id))
          mode == Mode.players ? documents.tabs.tabOf(id).title : null,
    ];
    expect(
      empty.toSet(),
      hasLength(empty.length),
      reason: 'empty boards piled up: $empty',
    );
    if (!requests.onPage) {
      expect(documents.modeOnBoard, requests.mode, reason: 'whose board it is');
      expect(
        documents.isUpIn(requests.mode),
        isTrue,
        reason: 'whose board it is, not ${requests.opened(Mode.players)}’s',
      );
    }
    for (final MapEntry(key: id, value: mode) in _tabs().entries) {
      expect(mode.shape, isNot(ModeShape.page), reason: 'the mode of $id');
      if (id is! ChapterRef) continue;
      expect(mode, _home(id), reason: 'the mode that asked for ${id.path}');
      expect(documents.tabs.tabOf(id).hint, endsWith('· ${id.name}'));
      expect(
        _there(id) || _outside.contains(id.path) || _holds(id),
        isTrue,
        reason: 'a tab of ${id.path}#${id.section}, which is no more',
      );
    }
    // However it was opened, a file is up with its unsaved changes.
    if (session.source case final up? when !session.hasHeldEdits) {
      final parked = session.access.parkedIn(up.path);
      expect(
        parked == null || parked.revision != session.persistedRevision,
        isTrue,
        reason: 'the unsaved changes to ${up.path} wait in a tab',
      );
    }
    await _wordsAreSomewhere();
  }

  /// The one mode that asks for [ref] here.
  static Mode _home(ChapterRef ref) => p.isWithin('/repertoires', ref.path)
      ? Mode.repertoires
      : p.isWithin(studiesRoot, ref.path)
      ? Mode.study
      : Mode.pgnViewer;

  /// Files another program took away: their tabs go when asked for.
  final _outside = <String>{};

  bool _holds(ChapterRef ref) =>
      w.session.access.parkedIn(ref.path) != null ||
      w.session.source == ref && w.session.hasHeldEdits;

  Future<void> _wordsAreSomewhere() async {
    final access = w.session.access;
    final paths = {
      for (final id in _tabs().keys)
        if (id is ChapterRef) id.path,
    };
    final places = [
      if (w.session.shown case final shown?) writeChapter(fileOf(shown)),
      for (final path in paths)
        if (access.parkedIn(path) case final parked?)
          writeChapter(fileOf(parked.shown)),
      for (final draft in [...drafts.kept.values, ...drafts.aside]) draft.text,
    ];
    for (final note in unsaved) {
      expect(
        places.any((text) => text.contains(note)),
        isTrue,
        reason: 'the unsaved words "$note" are nowhere',
      );
    }
  }

  static const _opens = {_Do.open, _Do.park, _Do.back, _Do.forward};

  /// What a step may do to the tabs there were [before] it, once the disk had
  /// answered everything asked earlier.
  void _kept(_Do what, Map<Object, Mode> before) {
    final after = _tabs();
    final renames = what == _Do.rename || what == _Do.renameFolder;
    if (renames && _renamed) {
      expect(after.values, before.values, reason: 'tabs keep their places');
      return;
    }
    if (what == _Do.close || what == _Do.closeFile) return;
    if (what == _Do.renameUnderPick) return;
    for (final MapEntry(key: id, value: mode) in before.entries) {
      if (id is! ChapterRef || !_there(id)) continue;
      expect(after, contains(id), reason: 'the tab of ${id.path} is lost');
      if (_opens.contains(what)) continue;
      expect(after[id], mode, reason: 'whose tab ${id.path} is');
    }
  }

  // The steps.

  bool _renamed = false;

  T? _pick<T>(List<T> values, int n) =>
      values.isEmpty ? null : values[n % values.length];

  Future<void> _step(_Step step) async {
    final (what, n, hurried: _) = step;
    final (session, requests) = (w.session, w.requests);
    final documents = requests.documents;
    if (!_tabsAlone.contains(what)) _closed.clear();
    switch (what) {
      case _Do.open:
        await _open(n);
      case _Do.person:
        final person = _pick(w.parts.players.directory.players, n);
        if (person == null) return;
        requests.openFromPage(Mode.players, person.id);
        if (n % 5 == 0) session.playMove(n.isEven ? 'e2e4' : 'd2d4');
      case _Do.removePerson:
        final directory = w.parts.players.directory;
        final person = _pick(directory.players, n);
        if (person != null) await directory.remove(person);
      // A page has no file to close.
      case _Do.closeFile || _Do.renameUnderPick when requests.onPage:
        return;
      case _Do.renameUnderPick:
        await _renameUnderPick(n);
      case _Do.tab:
        final id = _pick(documents.tabs.open, n)!;
        _closed.remove(id);
        await documents.select(id);
      case _Do.nextTab:
        _closed.clear();
        await documents.step(n.isEven ? 1 : -1);
      case _Do.add:
        final row = documents.tabs.open.toSet();
        final adding = documents.newBoard();
        _asked.addAll(documents.tabs.open.toSet().difference(row));
        await adding;
      case _Do.close:
        await _close(_pick(documents.tabs.open, n)!);
      case _Do.closeFile:
        final up = session.source;
        _shut.add(documents.tabs.selected);
        final closed = await requests.closeFile();
        if (closed is RequestDone) {
          expect(documents.tabs.isOpen(up!), isFalse, reason: 'a closed file');
        }
      case _Do.mode:
        requests.switchTo(_pick(Mode.values, n)!);
      case _Do.board:
        await requests.analysis.newEmptyAnalysis();
        if (session.isScratch) session.playMove('e2e4');
      case _Do.back:
        await requests.back();
      case _Do.forward:
        await requests.forward();
      case _Do.rename || _Do.renameFolder || _Do.delete || _Do.deletedOutside:
        await _changeFile(what, n);
      case _Do.game:
        session.showGame(n % 3);
      case _Do.comment:
        _comment(n);
      // A note not saved, left for another file.
      case _Do.park:
        if (session.source == null) return;
        session.holdsEdits = true;
        _comment(n);
        await _open(n ~/ 3);
      case _Do.read || _Do.edit:
        session.holdsEdits = what == _Do.read;
      case _Do.keep:
        if (session.keepHeld()) unsaved.clear();
        // What the file did not take in the end is not looked for here.
        unsaved.removeWhere((_) => !session.hasHeldEdits);
      case _Do.discard:
        _discard(n);
      case _Do.undo || _Do.redo:
        final held = session.hasHeldEdits;
        await (what == _Do.undo ? session.undo() : session.redo());
        // Which words a step took back or put again is another law's.
        if (held || session.hasHeldEdits) unsaved.clear();
    }
  }

  void _discard(int n) {
    final session = w.session;
    // With nothing to discard, a note on one game and a look at another.
    if (!session.hasHeldEdits) {
      session.holdsEdits = true;
      _comment(n);
      session.showGame(n ~/ 3 % 3);
    }
    final (up, game) = (session.source, session.game);
    if (!session.hasHeldEdits) return;
    final words = writeChapter(fileOf(session.shown!));
    session.discardHeld();
    unsaved.removeWhere(words.contains);
    expect(session.game, game, reason: 'Discard stays on the game up');
    if (_there(up!)) expect(session.source, up, reason: 'Discard stays');
  }

  Future<void> _changeFile(_Do what, int n) async {
    switch (what) {
      case _Do.rename:
        _renamed = false;
        _renamed = await _rename(n);
      case _Do.renameFolder:
        _renamed = false;
        final folder = _pick(w.library.repertoires, n);
        if (folder == null) return;
        final name = 'Folder ${++_names}';
        _renamed =
            await w.library.renameRepertoire(folder, name) is LibraryDone;
        if (!_renamed) return;
        final to = p.join(p.dirname(folder.path), name);
        _outside.addAll([
          for (final path in _outside)
            if (p.isWithin(folder.path, path))
              p.join(to, p.relative(path, from: folder.path)),
        ]);
      case _Do.delete:
        await _delete(n);
      case _Do.deletedOutside:
        final path = _pick(_files.keys.toList()..sort(), n);
        // Not under the words of the one on the board.
        if (path == null || path == w.session.source?.path) return;
        _outside.add(path);
        w.store.documents.removeWhere((ref, _) => ref.path == path);
      case _:
    }
  }

  Future<void> _open(int n) async {
    final requests = w.requests;
    final all = [
      for (final ref in _under('/repertoires')) (Mode.repertoires, ref),
      for (final ref in _under(studiesRoot)) (Mode.study, ref),
      for (final ref in _under(collectionsRoot)) (Mode.pgnViewer, ref),
    ];
    // Often one whose unsaved changes wait in a tab.
    final parked = [
      for (final it in all)
        if (n % 3 == 0 && w.session.access.parkedIn(it.$2.path) != null) it,
    ];
    final picked = _pick(parked.isEmpty ? all : parked, n);
    if (picked == null) return;
    final (mode, ref) = picked;
    // Opened again, its tab stays though it was being closed.
    _closed.remove(ref);
    await switch (mode) {
      Mode.study => requests.openStudy(ref),
      Mode.pgnViewer => requests.openFile(ref),
      _ when n % 5 == 0 => requests.readInRepertoires(ref, const []),
      // A click in the list, which is only there in Repertoires.
      _ when requests.mode == mode => requests.open(ref),
      _ => Future.value(),
    };
  }

  Future<bool> _rename(int n) async {
    final name = 'Name ${++_names}';
    final all = [..._under('/repertoires'), ..._under(studiesRoot)];
    final ref = _pick(all, n);
    if (ref == null) return false;
    return p.isWithin(studiesRoot, ref.path)
        ? await w.studies.rename(ref, name) is StudyDone
        : await w.library.renameChapter(ref, name) is LibraryDone;
  }

  /// A tab picked, its document renamed while it is read, and something else
  /// asked for before it arrives.
  Future<void> _renameUnderPick(int n) async {
    final documents = w.requests.documents;
    final away = documents.tabs.open.whereType<ChapterRef>().where(
      (id) => id != documents.tabs.selected && !_holds(id),
    );
    final ref = _pick(away.toList(), n);
    if (ref == null) return;
    final arrives = w.store.readEarly = Completer<void>();
    final picking = documents.select(ref);
    await pumpEventQueue();
    w.store.readEarly = null;
    final name = 'Name ${++_names}';
    p.isWithin(studiesRoot, ref.path)
        ? await w.studies.rename(ref, name)
        : await w.library.renameChapter(ref, name);
    final other = _open(n ~/ 3);
    await pumpEventQueue();
    arrives.complete();
    await Future.wait([picking, other]);
  }

  Future<void> _delete(int n) async {
    final all = [..._under('/repertoires'), ..._under(studiesRoot)];
    final ref = _pick(all, n);
    if (ref == null) return;
    p.isWithin(studiesRoot, ref.path)
        ? await w.studies.delete(ref)
        : await w.library.deleteChapter(ref);
  }

  void _comment(int n) {
    final session = w.session;
    final note = 'Note ${++_names}.';
    session.cursor.toEnd();
    final at = session.cursor.value;
    final tree = session.tree;
    // Notes are added to, so none is written over by the next.
    final before =
        (at.isRoot ? tree?.rootComment : tree?.nodeAt(at)?.comment) ?? '';
    if (session.setComment(at, '$before $note'.trim()) &&
        session.hasHeldEdits) {
      unsaved.add(note);
    }
  }
}
