// The About tab of the person open: notes that save themselves, the accounts
// known and suggested, their groups, their studies and their PGN files, each
// with the way to open it and to take it off them.
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/features/players/person_about.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/players_fixture.dart';
import '../../support/scripted_store.dart';
import '../../support/window_fixture.dart';

const _games =
    '[White "Alex"]\n[Black "Bob"]\n[Result "1-0"]\n\n1. e4 e5 1-0\n';

void main() {
  late WindowFixture w;
  const ref = DocumentRef('/collections/alex.pgn');
  final studies = <Player>[], links = <Player>[];
  final linked = <(String, String?)>[];
  var imports = 0;

  setUp(() {
    studies.clear();
    links.clear();
    linked.clear();
    imports = 0;
    w = WindowFixture();
    w.store.documents[ref] = Opened(_games, scriptedRevision(_games));
  });
  tearDown(() => w.dispose());

  Player now(Player player) => w.parts.players.directory.withId(player.id)!;

  Future<void> show(WidgetTester tester, Player player) async {
    await tester.runAsync(() async {
      await w.parts.players.directory.save(player);
      await w.parts.players.analysis.select(player);
    });
    await tester.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: PersonAbout(
            analysis: w.parts.players.analysis,
            person: personActions(
              w,
              onStudy: studies.add,
              onLink: links.add,
              onLinkedStudy: (path, chapter) => linked.add((path, chapter)),
            ),
            onImport: () => imports++,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('notes typed are kept once the typing rests', (tester) async {
    final alex = Player.create('Alex').edited({'notes': 'Old'});
    await show(tester, alex);
    expect(find.text('Old'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Plays the French');
    await tester.pump(const Duration(milliseconds: 100));
    expect(now(alex).text('notes'), 'Old');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(now(alex).text('notes'), 'Plays the French');
    expect(find.text('Plays the French'), findsOneWidget);
  });

  testWidgets('Tab typed in the notes is one more character, and the keys '
      'stay there', (tester) async {
    final alex = Player.create('Alex');
    await show(tester, alex);
    await tester.enterText(find.byType(TextField), 'French');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(now(alex).text('notes'), 'French\t');
    final box = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(box.focusNode.hasFocus, isTrue);
  });

  testWidgets('notes are kept at once when the tab goes, and another '
      'person’s are their own', (tester) async {
    final alex = Player.create('Alex');
    final bea = Player.create('Bea').edited({'notes': 'Plays d4'});
    await show(tester, alex);
    await tester.enterText(find.byType(TextField), 'Plays the French');
    await tester.runAsync(() async {
      await w.parts.players.directory.save(bea);
      await w.parts.players.analysis.select(bea);
    });
    await tester.pumpAndSettle();
    expect(now(alex).text('notes'), 'Plays the French');
    expect(find.text('Plays d4'), findsOneWidget);
    expect(find.text('Plays the French'), findsNothing);
  });

  testWidgets('says the accounts and IDs known, and links a suggested one', (
    tester,
  ) async {
    final alex = Player.create('Alex').edited({
      'lichess': 'alexk',
      'uscf_id': '12345678',
      'fide_id': 1503014,
      'lookup': {
        'candidates': [
          {'site': 'chesscom', 'username': 'akim', 'evidence': 'Same club'},
        ],
      },
    });
    await show(tester, alex);
    for (final text in [
      'Lichess',
      'alexk',
      'US Chess',
      '12345678',
      'FIDE',
      '1503014',
      'Chess.com akim',
      'Same club',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    await tester.tap(find.text('Use'));
    await tester.pumpAndSettle();
    expect(now(alex).text('chesscom'), 'akim');
    expect(find.text('Chess.com'), findsOneWidget);
    expect(find.text('Suggested'), findsNothing);
  });

  testWidgets('their groups: stepped through, ticked as prepared, joined and '
      'left', (tester) async {
    final alex = Player.create('Alex');
    final directory = w.parts.players.directory;
    final club = PlayerGroup.create('Club Open').member(alex.id);
    final spring = PlayerGroup.create('Spring');
    await tester.runAsync(() async {
      await directory.saveGroup(club);
      await directory.saveGroup(spring);
    });
    await show(tester, alex);
    expect(find.text('Spring'), findsNothing);
    await tester.tap(find.text('Club Open'));
    await tester.pumpAndSettle();
    expect(directory.groupId, club.id);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(directory.group!.prepared(alex.id), isTrue);

    await tester.tap(find.text('Add to group'));
    await tester.pumpAndSettle();
    final dialog = find.byType(Dialog);
    expect(
      find.descendant(of: dialog, matching: find.text('Club Open')),
      findsNothing,
    );
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Spring')),
    );
    await tester.pumpAndSettle();
    expect(directory.groups.where((g) => g.contains(alex.id)), hasLength(2));
    expect(find.text('Add to group'), findsNothing);

    await tester.tap(find.byTooltip('Remove from Spring'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(
      directory.groups.where((g) => g.contains(alex.id)).single.name,
      'Club Open',
    );
  });

  testWidgets('with no groups at all there is no word of them', (tester) async {
    await show(tester, Player.create('Alex'));
    expect(find.text('Groups'), findsNothing);
  });

  testWidgets('their studies open and are unlinked, the prep study only once '
      'there is one', (tester) async {
    final alex = Player.create('Alex').edited({
      'studies': [
        {'path': '/studies/najdorf.pgn', 'chapter': 'Main line'},
      ],
    });
    await show(tester, alex);
    await tester.tap(find.text('Prep study'));
    expect(studies.single.id, alex.id);
    expect(find.byTooltip('Unlink prep study'), findsNothing);
    await tester.tap(find.text('Link study'));
    expect(links.single.id, alex.id);
    await tester.tap(find.text('najdorf · Main line'));
    expect(linked.single, ('/studies/najdorf.pgn', 'Main line'));
    await tester.tap(find.byTooltip('Unlink study'));
    await tester.pumpAndSettle();
    expect(now(alex).studies, isEmpty);

    final before = now(alex);
    await tester.runAsync(
      () => w.parts.players.directory.save(
        before.edited({'prep_file': '/studies/Prep – Alex.pgn'}),
        expected: before,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Unlink prep study'));
    await tester.pumpAndSettle();
    expect(now(alex).text('prep_file'), isEmpty);
  });

  testWidgets('their PGN files are added and unlinked, never deleted', (
    tester,
  ) async {
    final alex = Player.create('Alex').edited({
      'pgn_files': [ref.path],
    });
    await show(tester, alex);
    await tester.tap(find.text('Add PGN'));
    expect(imports, 1);
    await tester.tap(find.byTooltip('Unlink alex.pgn'));
    await tester.pumpAndSettle();
    expect(now(alex).files, isEmpty);
    expect(w.store.documents, contains(ref));
  });

  testWidgets('another name their games are under is added and removed', (
    tester,
  ) async {
    final alex = Player.create('Alexandra').edited({
      'pgn_files': [ref.path],
    });
    await show(tester, alex);
    await tester.tap(find.text('Add name'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Alex');
    await tester.tap(find.widgetWithText(FilledButton, 'Add name'));
    await tester.pumpAndSettle();
    expect(now(alex).strings('aliases'), ['Alex']);
    await tester.tap(find.byTooltip('Remove Alex'));
    await tester.pumpAndSettle();
    expect(now(alex).strings('aliases'), isEmpty);
  });
}
