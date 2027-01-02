// Adding and editing a player: found by name at US Chess and FIDE and
// filled in with one pick, by the mouse or the keys; typed by hand all the
// same; usernames that become chips; and what an edit leaves as it was.
import 'dart:async';

import 'package:chess_auto_prep/chess/players/found_player.dart';
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/features/players/edit_player.dart';
import 'package:chess_auto_prep/features/players/players.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:chess_auto_prep/storage/player_files.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The directory in memory, whose saves can be made to fail.
final class _Store implements PlayerStore {
  final inner = MemoryPlayers();
  Object? failSaves;
  @override
  Future<PlayerDirectory> read() => inner.read();
  @override
  Future<void> savePlayer(Player player, {Player? expected}) async {
    if (failSaves case final thrown?) throw thrown;
    await inner.savePlayer(player, expected: expected);
  }

  @override
  Future<void> saveGroup(PlayerGroup group, {PlayerGroup? expected}) =>
      inner.saveGroup(group, expected: expected);
  @override
  Future<void> removePlayer(Player player) => inner.removePlayer(player);
  @override
  Future<void> removeGroup(PlayerGroup group) => inner.removeGroup(group);
}

const _hikaru = FoundPlayer(
  name: 'Hikaru Nakamura',
  title: 'GM',
  usChessRating: 2846,
  fideRating: 2792,
  usChessId: '12641216',
  fideId: 2016192,
  place: 'NY',
);
const _asuka = FoundPlayer(
  name: 'Asuka Nakamura',
  fideRating: 2155,
  fideId: 2012774,
  place: 'USA',
);

void main() {
  late _Store store;
  late Players owner;
  late PlayersFound found;

  /// Answers that come one after the other, in place of [found].
  Stream<PlayersFound>? answers;
  final asked = <String>[];

  setUp(() {
    asked.clear();
    answers = null;
    found = (players: const [_hikaru, _asuka], unreached: const []);
    store = _Store();
    owner = Players(
      store,
      PendingWrites(),
      findPlayers: (typed) {
        asked.add(typed);
        return answers ?? Stream.value(found);
      },
    );
  });
  tearDown(() => owner.dispose());

  Player? answer;
  var answered = false;

  Future<void> show(
    WidgetTester tester, {
    Player? player,
    String name = '',
  }) async {
    answer = null;
    answered = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                answer = await editPlayer(
                  context,
                  owner,
                  player: player,
                  name: name,
                );
                answered = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// Presses [label] and lets the save it starts finish.
  Future<void> commit(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(FilledButton, label));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Finder box(String label) => find.widgetWithText(TextFormField, label);
  Finder accounts(String site) => find.descendant(
    of: find.widgetWithText(InputDecorator, site),
    matching: find.byType(TextField),
  );
  String text(WidgetTester tester, String label) =>
      tester.widget<TextFormField>(box(label)).controller!.text;
  Future<void> type(WidgetTester tester, String name) async {
    await tester.enterText(box('Name'), name);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  }

  Player saved() => store.inner.players.values.single;
  Future<Player> kept(WidgetTester tester, Map<String, Object?> fields) async {
    await tester.runAsync(
      () => owner.save(Player.create('Alex').edited(fields)),
    );
    return owner.players.single;
  }

  testWidgets('a pick fills the name, both IDs and the rating, and the dialog '
      'does not move for the list', (tester) async {
    await show(tester);
    final before = tester.getRect(find.byType(Dialog).last);
    await type(tester, 'nakamura');
    expect(asked, ['nakamura']);
    expect(find.text('Hikaru Nakamura'), findsOneWidget);
    expect(find.text('GM'), findsOneWidget);
    expect(find.text('US Chess 12641216 · FIDE 2016192 · NY'), findsOneWidget);
    expect(tester.getRect(find.byType(Dialog).last), before);

    await tester.tap(find.text('Hikaru Nakamura'));
    await tester.pumpAndSettle();
    expect(text(tester, 'Name'), 'Hikaru Nakamura');
    expect(text(tester, 'US Chess ID'), '12641216');
    expect(text(tester, 'FIDE ID'), '2016192');
    expect(text(tester, 'Rating'), '2846');
    expect(find.text('Asuka Nakamura'), findsNothing);
    // The keys are in the first account box, which is what comes next.
    tester.testTextInput.enterText('hikaru');
    await tester.pumpAndSettle();
    await commit(tester, 'Add');
    expect(answer!.id, saved().id);
    expect(saved().fields['uscf_id'], '12641216');
    expect(saved().fields['fide_id'], 2016192);
    expect(saved().fields['rating'], 2846);
    expect(saved().fields['chesscom'], 'hikaru');
  });

  testWidgets('the arrows and Enter pick, Escape puts only the list away, and '
      'another pick leaves nothing of the one before', (tester) async {
    await show(tester);
    await type(tester, 'nakamura');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(answered, isFalse);
    expect(text(tester, 'US Chess ID'), '12641216');

    await type(tester, 'asuka naka');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Asuka Nakamura'), findsNothing);
    expect(find.text('Add player'), findsOneWidget);
    await type(tester, 'asuka nakam');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(text(tester, 'Name'), 'Asuka Nakamura');
    expect(text(tester, 'US Chess ID'), '');
    expect(text(tester, 'FIDE ID'), '2012774');
    expect(text(tester, 'Rating'), '2155');
  });

  testWidgets('whoever is walked to stays so when FIDE answers after US '
      'Chess', (tester) async {
    final answering = StreamController<PlayersFound>();
    addTearDown(answering.close);
    answers = answering.stream;
    await show(tester);
    await type(tester, 'nakamura');
    const member = FoundPlayer(
      name: 'Christopher Hikaru Nakamura',
      usChessRating: 2846,
      usChessId: '12641216',
      fideId: 2016192,
      place: 'NY',
    );
    answering.add((players: const [member], unreached: const []));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    answering.add((players: const [_asuka, _hikaru], unreached: const []));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(answered, isFalse);
    expect(text(tester, 'Name'), 'Hikaru Nakamura');
    expect(text(tester, 'US Chess ID'), '12641216');
  });

  testWidgets('Enter with nobody walked to adds the name as it was typed', (
    tester,
  ) async {
    await show(tester);
    await type(tester, 'Naka');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(answered, isTrue);
    expect(saved().name, 'Naka');
    expect(saved().text('fide_id'), isEmpty);
  });

  testWidgets('with nobody found, one line says so and typing goes on', (
    tester,
  ) async {
    found = (players: const [], unreached: const ['US Chess', 'FIDE']);
    await show(tester);
    await type(tester, 'Alex Kim');
    expect(
      find.text('US Chess and FIDE could not be reached.'),
      findsOneWidget,
    );
    await tester.enterText(accounts('Lichess'), 'alexk');
    await tester.enterText(box('US Chess ID'), '12345678');
    await tester.enterText(box('Rating'), '1850');
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be reached'), findsNothing);
    await commit(tester, 'Add');
    expect(saved().name, 'Alex Kim');
    expect(saved().fields['lichess'], 'alexk');
    expect(saved().fields['uscf_id'], '12345678');
    expect(saved().fields['rating'], 1850);
    expect(saved().fields['pgn_files'], isEmpty);
  });

  testWidgets('a name given to start with is looked for at once', (
    tester,
  ) async {
    await show(tester, name: 'Naka');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(text(tester, 'Name'), 'Naka');
    expect(find.text('Hikaru Nakamura'), findsOneWidget);
  });

  testWidgets('asks for a name and for numbers in digits', (tester) async {
    await show(tester);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a name.'), findsOneWidget);
    await tester.enterText(box('Name'), 'Al');
    for (final label in ['US Chess ID', 'FIDE ID', 'Rating']) {
      await tester.enterText(box(label), '12a');
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(find.text('Use digits only.'), findsOneWidget, reason: label);
      await tester.enterText(box(label), '');
    }
    for (final label in ['FIDE ID', 'Rating']) {
      await tester.enterText(box(label), '9' * 20);
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(find.text('Use 10 digits at most.'), findsOneWidget);
      await tester.enterText(box(label), '');
    }
    await commit(tester, 'Add');
    expect(answered, isTrue);
  });

  group('usernames', () {
    testWidgets('one is only typed; a comma or a space makes a chip of it and '
        'the box takes another', (tester) async {
      await show(tester, name: 'Al');
      await tester.enterText(accounts('Chess.com'), 'alexk');
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsNothing);
      await tester.enterText(accounts('Chess.com'), 'alexk,');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(InputChip, 'alexk'), findsOneWidget);
      await tester.enterText(accounts('Chess.com'), 'ALEXK alex2 alex3');
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsNWidgets(2));
      await tester.tap(find.byTooltip('Remove alexk'));
      await tester.pumpAndSettle();
      await commit(tester, 'Add');
      expect(saved().fields['chesscom'], 'alex2, alex3');
      expect(saved().fields.containsKey('lichess'), isFalse);
    });

    testWidgets('a profile’s address is its username', (tester) async {
      await show(tester, name: 'Al');
      await tester.enterText(
        accounts('Chess.com'),
        'https://www.chess.com/member/hikaru',
      );
      await tester.enterText(
        accounts('Lichess'),
        'https://lichess.org/@/alexk, @alex2',
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(accounts('Chess.com')).controller!.text,
        'hikaru',
      );
      await commit(tester, 'Add');
      expect(saved().fields['chesscom'], 'hikaru');
      expect(saved().fields['lichess'], 'alexk, alex2');
    });

    testWidgets('what is no username is refused in the box', (tester) async {
      await show(tester, name: 'Al');
      await tester.enterText(accounts('Lichess'), 'https://example.com/al');
      await commit(tester, 'Add');
      expect(answered, isFalse);
      expect(find.text('Not a Lichess username.'), findsOneWidget);
      await tester.enterText(accounts('Lichess'), 'al');
      await commit(tester, 'Add');
      expect(saved().fields['lichess'], 'al');
    });

    testWidgets('several kept are chips, and Backspace takes the last one back '
        'to be typed on', (tester) async {
      final alex = await kept(tester, {'lichess': 'alexk, alex2'});
      await show(tester, player: alex);
      expect(find.byType(InputChip), findsNWidgets(2));
      await tester.tap(accounts('Lichess'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsOneWidget);
      expect(
        tester.widget<TextField>(accounts('Lichess')).controller!.text,
        'alex2',
      );
      await commit(tester, 'Save');
      expect(saved().fields['lichess'], 'alexk, alex2');
    });
  });

  testWidgets('a pick while editing leaves the accounts alone', (tester) async {
    final alex = await kept(tester, {'lichess': 'alexk', 'chesscom': 'akim'});
    await show(tester, player: alex);
    expect(find.text('Edit Alex'), findsOneWidget);
    expect(asked, isEmpty);
    await type(tester, 'Hikaru');
    await tester.tap(find.text('Hikaru Nakamura'));
    await tester.pumpAndSettle();
    await commit(tester, 'Save');
    expect(saved().name, 'Hikaru Nakamura');
    expect(saved().fields['fide_id'], 2016192);
    expect(saved().fields['lichess'], 'alexk');
    expect(saved().fields['chesscom'], 'akim');
  });

  testWidgets('an edit writes what was changed, drops a PGN file taken off, '
      'and keeps the rest of the record as it was', (tester) async {
    final alex = await kept(tester, {
      'uscf_id': 12345678,
      'notes': 'old',
      'lichess': 'odd!name',
      'pgn_files': ['/games/a.pgn', '/games/b.pgn', 7],
      'aliases': ['A.', 3],
    });
    await show(tester, player: alex);
    expect(find.text('Prep notes'), findsNothing);
    expect(find.text('Names used in PGN files'), findsNothing);
    tester
        .widget<InputChip>(find.widgetWithText(InputChip, 'b.pgn'))
        .onDeleted!();
    await tester.enterText(box('Rating'), '1900');
    await commit(tester, 'Save');
    expect(saved().fields['pgn_files'], ['/games/a.pgn', 7]);
    expect(saved().fields['aliases'], ['A.', 3]);
    expect(saved().fields['uscf_id'], 12345678);
    expect(saved().fields['notes'], 'old');
    expect(saved().fields['lichess'], 'odd!name');
    expect(saved().fields['rating'], 1900);
  });

  testWidgets('a save that fails stays open and says why', (tester) async {
    store.failSaves = StateError('disk');
    await show(tester, name: 'Al');
    await commit(tester, 'Add');
    expect(answered, isFalse);
    expect(find.text('Could not save.'), findsOneWidget);
    expect(find.text('Add player'), findsOneWidget);
  });
}
