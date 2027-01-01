// Larger text: nothing overflows, no word is broken by letter, no number is
// cut, in every dialog and row that sizes itself, in a small window too.
import 'package:chess_auto_prep/chess/explorer_answer.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/shown_names.dart';
import 'package:chess_auto_prep/chess/tournament/config.dart';
import 'package:chess_auto_prep/chess/tournament/result.dart';
import 'package:chess_auto_prep/features/library/new_chapter_dialog.dart'
    as repertoire;
import 'package:chess_auto_prep/features/settings/lichess_account.dart';
import 'package:chess_auto_prep/features/settings/setting_rows.dart';
import 'package:chess_auto_prep/features/settings/settings_dialog.dart';
import 'package:chess_auto_prep/features/study/new_chapter_dialog.dart';
import 'package:chess_auto_prep/features/tournaments/setup_dialog.dart';
import 'package:chess_auto_prep/features/tournaments/standings_table.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/choice_dialog.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/ui/confirm_dialog.dart';
import 'package:chess_auto_prep/ui/dialog_content.dart';
import 'package:chess_auto_prep/ui/game_stepper.dart';
import 'package:chess_auto_prep/ui/name_dialog.dart';
import 'package:chess_auto_prep/ui/number_field.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/board/board_editor.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer_rows.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/scripted_login.dart';

const _window = Size(1280, 720);

Future<void> _pump(WidgetTester tester, double scale, Widget body) async {
  tester.view.physicalSize = _window;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      theme: darkTheme(),
      home: Scaffold(body: body),
    ),
  );
}

/// Opens what [ask] raises over a page and leaves it up.
Future<void> _open(
  WidgetTester tester,
  double scale,
  void Function(BuildContext context) ask,
) async {
  await _pump(tester, scale, const Text('page'));
  ask(tester.element(find.text('page')));
  await tester.pumpAndSettle();
}

/// Every text on screen set without breaking inside a word: no line of it
/// ends in a letter with a letter next.
void _wordsWhole(WidgetTester tester) {
  final letter = RegExp(r'[A-Za-z0-9]');
  for (final text in tester.renderObjectList<RenderParagraph>(
    find.byType(RichText),
  )) {
    final words = text.text.toPlainText();
    for (var at = 1; at < words.length; at++) {
      if (!letter.hasMatch(words[at - 1]) || !letter.hasMatch(words[at])) {
        continue;
      }
      double top(int offset) =>
          text.getOffsetForCaret(TextPosition(offset: offset), Rect.zero).dy;
      expect(top(at - 1), top(at), reason: 'broken inside a word: "$words"');
    }
  }
}

/// What the field in [box] holds is all inside it.
void _numberWhole(WidgetTester tester, Finder box) {
  final field = tester.renderObject<RenderEditable>(
    find
        .descendant(
          of: box,
          matching: find.byElementPredicate(
            (element) => element.renderObject is RenderEditable,
          ),
        )
        .first,
  );
  final end = field.getLocalRectForCaret(
    TextPosition(offset: field.text!.toPlainText().length),
  );
  final start = field.getLocalRectForCaret(const TextPosition(offset: 0));
  expect(start.left, greaterThanOrEqualTo(0));
  expect(end.left, lessThanOrEqualTo(field.size.width));
}

void main() {
  setUpAll(loadAppFonts);

  for (final scale in [1.0, 1.25, 1.5]) {
    group('text at $scale', () {
      testWidgets('dialogs keep their words whole', (tester) async {
        final asks = <void Function(BuildContext)>[
          (c) => confirmAction(
            c,
            title: 'Delete tournament “Rook against bishop”?',
            message: 'Its games go to the tournament trash.',
            confirm: 'Delete',
          ).ignore(),
          (c) => showNameDialog(
            c,
            title: 'New repertoire',
            label: 'Repertoire name',
            confirm: 'Create',
          ).ignore(),
          (c) => showChoiceDialog(
            c,
            title: 'Move line to',
            options: [for (var i = 0; i < 30; i++) 'Repertoire number $i'],
            label: (it) => it,
            hint: 'Search',
            empty: 'None',
          ).ignore(),
          (c) => showBoardEditor(c, initial: Fen.initial).ignore(),
          (c) => showNewChapterDialog(c).ignore(),
          (c) => repertoire
              .showNewChapterDialog(
                c,
                title: 'New chapter in Classical with 6.Bd3',
                starts: const [
                  (label: 'Board position', moves: ['e4', 'e5', 'Nf3', 'Nc6']),
                  (label: 'Outer chapter', moves: ['e4', 'e5']),
                  (label: 'Initial position', moves: []),
                ],
              )
              .ignore(),
          (c) => tournamentSetup(
            c,
            engines: const [],
            position: Fen.initial,
          ).ignore(),
        ];
        for (final ask in asks) {
          await _open(tester, scale, ask);
          expect(tester.takeException(), isNull);
          _wordsWhole(tester);
          Navigator.of(tester.element(find.byType(AlertDialog))).pop();
          await tester.pumpAndSettle();
        }
      });

      testWidgets('every settings place', (tester) async {
        final store = SettingsStore();
        final account = LichessAccountState(
          login: ScriptedLogin(),
          read: () async => null,
          write: (_) async => true,
        );
        addTearDown(store.dispose);
        addTearDown(account.dispose);
        final groups = settingGroups(
          store: store,
          coresAvailable: 22,
          account: account,
          openLogFolder: () {},
          openLicences: () {},
          copyDiagnostics: () {},
        );
        await _pump(
          tester,
          scale,
          SettingsDialog(store: store, groups: () => groups),
        );
        for (final group in groups) {
          await tester.ensureVisible(find.text(group.name).first);
          await tester.tap(find.text(group.name).first);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: group.name);
          _wordsWhole(tester);
          for (final type in [NumberField, ChoiceField]) {
            for (final box in find.byType(type).evaluate()) {
              _numberWhole(tester, find.byWidget(box.widget));
            }
          }
        }
      });

      testWidgets('a crosstable of three, with its statistics', (tester) async {
        await _pump(
          tester,
          scale,
          TournamentStandingsTable(tournament: _three, statistics: true),
        );
        expect(tester.takeException(), isNull);
        _wordsWhole(tester);
      });

      testWidgets('the game counter shows a long file’s number whole', (
        tester,
      ) async {
        await _pump(
          tester,
          scale,
          GameStepper(at: 1812, total: 18210, onShow: (_) {}),
        );
        _numberWhole(tester, find.byType(GameStepper));
      });

      testWidgets('result bars and years of the explorer', (tester) async {
        await _pump(
          tester,
          scale,
          Column(
            children: [
              const ExplorerColumns(
                move: Text('Nxf7'),
                games: Text('8.8k · 91%', style: monoText),
                bar: ResultBar(white: 40, draws: 35, black: 25),
              ),
              ExplorerGameRow(
                names: PlayerNames(const []),
                game: const ExplorerGame(
                  id: 'a',
                  white: 'White',
                  black: 'Black',
                  result: '1-0',
                  year: 2026,
                ),
                onTap: () {},
              ),
            ],
          ),
        );
        expect(tester.takeException(), isNull);
        _wordsWhole(tester);
        final bar = tester.getRect(find.byType(ResultBar));
        for (final share in ['40%', '35%', '25%']) {
          final words = tester.renderObject<RenderBox>(find.text(share));
          expect(
            words.size.height,
            greaterThanOrEqualTo(12 * scale),
            reason: 'the height of the figures',
          );
          expect(bar.height, greaterThanOrEqualTo(12 * scale));
        }
        final games = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text('8.8k · 91%'),
            matching: find.byType(RichText),
          ),
        );
        expect(games.size.height, lessThan(24 * scale), reason: 'one line');
      });
    });
  }

  testWidgets('fields taller than the window scroll beside a scrollbar, the '
      'first one\'s name whole; with room for all there is no bar', (
    tester,
  ) async {
    Future<void> fields(int count) => _pump(
      tester,
      1,
      Center(
        child: SizedBox(
          width: dialogNarrow,
          height: 200,
          child: DialogFields(
            child: Column(
              children: [
                for (var i = 0; i < count; i++)
                  TextField(
                    decoration: InputDecoration(labelText: 'Field $i'),
                    autofocus: i == 0,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await fields(2);
    await tester.pumpAndSettle();
    final wide = tester.getSize(find.byType(TextField).first).width;
    expect(wide, dialogNarrow);

    await fields(9);
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byType(DialogFields));
    expect(
      tester.getRect(find.text('Field 0')).top,
      greaterThanOrEqualTo(box.top),
    );
    expect(
      tester.getRect(find.byType(TextField).first).right,
      lessThan(box.right),
      reason: 'the bar is beside the fields, not over them',
    );
    expect(
      tester.widget<Scrollbar>(find.byType(Scrollbar)).thumbVisibility,
      isTrue,
    );
  });

  testWidgets('Settings uses a tall window, and shows every place in it', (
    tester,
  ) async {
    final store = SettingsStore();
    addTearDown(store.dispose);
    final groups = [
      for (var i = 0; i < 11; i++) SettingGroup('Place $i', const []),
    ];
    await _pump(tester, 1, SettingsDialog(store: store, groups: () => groups));
    final dialog = tester.getRect(find.byType(Material).at(1));
    expect(dialog.height, lessThanOrEqualTo(_window.height));
    expect(
      tester.getRect(find.text('Place 10')).bottom,
      lessThan(_window.height),
    );
    expect(
      tester.getRect(find.text('Place 10')).bottom,
      lessThan(dialog.bottom),
    );
  });
}

final _three = Tournament({
  'id': 'club',
  'config': {
    'name': 'Club match',
    'engines': [
      for (final name in ['Stockfish A', 'Stockfish B', 'Berserk'])
        TournamentEngine.bundled(name).json,
    ],
  },
  'games': [
    {'whiteIndex': 0, 'blackIndex': 1, 'result': 'whiteWins'},
    {'whiteIndex': 1, 'blackIndex': 2, 'result': 'draw'},
    {'whiteIndex': 2, 'blackIndex': 0, 'result': 'whiteWins'},
  ],
});
