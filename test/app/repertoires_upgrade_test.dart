// Opening the app on the files version 2.0.8 left, when building, training
// and opening books were three modes. The files in
// test/fixtures/three_repertoire_modes_2.0.8 were written by that version:
// two repertoires, two of their lines reviewed, a book of one of them in use,
// one chapter paused, and the board of the builder and of the trainer each
// made another width. It was left in each of the three modes once. The last
// version with the three modes wrote the same, with settings no mode's place
// depends on beside it.
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/features/books/books_panel.dart';
import 'package:chess_auto_prep/features/library/library_panel.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_home.dart';
import 'package:chess_auto_prep/features/trainer/training_selection.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/workspace/board/board_and_card.dart';
import 'package:chess_auto_prep/workspace/reading/move_tree_view.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../storage/store_fixture.dart';
import '../support/native_window_fixture.dart';
import '../support/scripted_policy.dart';

final _written = Directory(
  p.join('test', 'fixtures', 'three_repertoire_modes_2.0.8'),
);

void main() {
  late StoreFixture disk;
  late NativeWindowFixture w;

  /// Does [body] on the real disk, the window going on meanwhile.
  Future<void> real(
    WidgetTester tester, [
    Future<void> Function()? body,
  ]) async {
    var done = body == null;
    if (body != null) {
      await tester.runAsync(() async {
        body().whenComplete(() => done = true).ignore();
      });
    }
    for (var i = 0; i < 12 || !done; i++) {
      expect(i, lessThan(400), reason: 'the disk answers');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  String text(String relative) =>
      File(p.join(disk.root.path, relative)).readAsStringSync();

  /// What 2.0.8 wrote, for this test's folder.
  String was(String relative) => File(
    p.join(_written.path, relative),
  ).readAsStringSync().replaceAll('{root}', disk.root.path);

  /// The window opened on those files, 2.0.8 last left in [mode], its
  /// settings first put through [edit].
  Future<void> open(
    WidgetTester tester,
    String mode, {
    void Function(Map<String, Object?> settings)? edit,
  }) async {
    await tester.runAsync(() async {
      disk = await StoreFixture.create();
      for (final file in _written.listSync(recursive: true).whereType<File>()) {
        final relative = p.relative(file.path, from: _written.path);
        if (p.basename(relative).startsWith('settings_')) continue;
        final to = File(p.join(disk.root.path, relative));
        to.parent.createSync(recursive: true);
        to.writeAsStringSync(was(relative));
      }
      final settings =
          jsonDecode(was(p.join('Support', 'settings_$mode.json')))
              as Map<String, Object?>;
      edit?.call(settings);
      File(
        p.join(disk.support.path, 'settings.json'),
      ).writeAsStringSync(jsonEncode(settings));
      w = NativeWindowFixture(disk, policy: const NoOpinion());
    });
    await tester.binding.setSurfaceSize(const Size(1400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      w.dispose();
      await tester.pump(const Duration(minutes: 1));
      await tester.runAsync(disk.dispose);
    });
    await tester.pumpWidget(w.window());
    await real(tester, () async {
      await w.ready();
      await w.parts.resumed;
    });
    while (w.parts.training.lines.state is TrainerLoading) {
      await real(tester);
    }
  }

  ChapterRef chapter(String name) =>
      ChapterRef.at(disk.ref('repertoires/KID/$name.pgn').path);

  double? boardShare(WidgetTester tester) => tester
      .widget<BoardAndCard>(find.byType(BoardAndCard))
      .layout!
      .boardFraction;

  testWidgets('left in the builder, it opens on Edit on that chapter, the '
      'panes as they were', (tester) async {
    await open(tester, 'repertoires');
    final requests = w.parts.requests;
    expect((requests.mode, requests.training), (Mode.repertoires, false));
    expect(w.parts.session.source, chapter('Main'));
    expect(w.parts.session.takesHandEdits, isTrue);
    expect(find.byType(MoveTreeView), findsOneWidget);
    expect(find.text('Expectimax'), findsWidgets);
    expect(boardShare(tester), closeTo(0.55, 0.001));
    expect(tester.takeException(), isNull);
  });

  testWidgets('left in the trainer, it opens on Train on the repertoire '
      'trained, its paused chapter paused', (tester) async {
    await open(tester, 'trainer');
    expect(w.parts.requests.training, isTrue);
    expect(find.byType(TrainingHome), findsOneWidget);
    expect(w.parts.session.source, chapter('Main'));
    final trainer = w.parts.training.lines;
    expect(trainer.selection.scope, TrainScope.repertoire);
    expect(trainer.selection.repertoire?.name, 'KID');
    expect(trainer.selection.chapterPaused(chapter('Sidelines')), isTrue);
    expect(trainer.selection.chapterPaused(chapter('Main')), isFalse);
    final ready = trainer.state as TrainerReady;
    expect(ready.chapters.map((c) => c.ref.name), ['Main', 'Sidelines']);
    expect(ready.progress.reviews, hasLength(2));
    expect(boardShare(tester), closeTo(0.35, 0.001));
    expect(tester.takeException(), isNull);
  });

  testWidgets('left in Opening books, it opens on the books beside the '
      'board, the book in use still in use', (tester) async {
    await open(tester, 'books');
    expect(w.parts.requests.mode, Mode.repertoires);
    expect(w.parts.requests.training, isFalse);
    expect(find.byType(BooksPanel), findsOneWidget);
    expect(find.text('Club Open'), findsWidgets);
    expect(find.text('In use'), findsOneWidget);
    await tester.tap(find.byTooltip('Back to repertoires'));
    await real(tester);
    expect(find.byType(LibraryPanel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a mode it does not know opens on Repertoires', (tester) async {
    await open(
      tester,
      'books',
      edit: (settings) => settings['lastPlace'] = {'mode': 'chapters'},
    );
    expect(w.parts.requests.mode, Mode.repertoires);
    expect(w.parts.requests.editingBooks, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a Train pane kept beside the moves is gone, and the moves keep '
      'their place', (tester) async {
    await open(
      tester,
      'repertoires',
      edit: (settings) {
        final layouts = settings['workspaceLayouts']! as Map<String, Object?>;
        final kept = jsonDecode(layouts.values.first! as String) as Map;
        (kept['panes'] as Map)['1'] = {
          'open': ['train'],
          'selected': 'train',
          'empty': false,
        };
        layouts[layouts.keys.first] = jsonEncode(kept);
      },
    );
    final layout = tester
        .widget<BoardAndCard>(find.byType(BoardAndCard))
        .layout!;
    expect(layout.count, 1);
    expect(layout.openIn(0), [WorkspaceTab.moves]);
    expect(boardShare(tester), closeTo(0.55, 0.001));
  });

  testWidgets('going through the three sides and the books leaves the files '
      'as they were, and 2.0.8 can read the place kept', (tester) async {
    await open(tester, 'trainer');
    for (final side in ['Edit', 'Read', 'Train']) {
      await tester.tap(find.text(side));
      await real(tester);
    }
    w.parts.requests.editBooks();
    await real(tester);
    await real(tester, () async {
      await w.parts.env.pendingWrites.settle();
    });
    for (final file in _written.listSync(recursive: true).whereType<File>()) {
      final relative = p.relative(file.path, from: _written.path);
      if (p.basename(relative).startsWith('settings_')) continue;
      expect(text(relative), was(relative), reason: relative);
    }
    final settings =
        jsonDecode(text(p.join('Support', 'settings.json')))
            as Map<String, Object?>;
    expect((settings['lastPlace']! as Map)['mode'], 'trainer');
    final before =
        jsonDecode(was(p.join('Support', 'settings_trainer.json')))
            as Map<String, Object?>;
    expect(settings['training'], before['training']);
    expect(
      (settings['workspaceLayouts']! as Map).keys,
      containsAll((before['workspaceLayouts']! as Map).keys),
    );
  });
}
