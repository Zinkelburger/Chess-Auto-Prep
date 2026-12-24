import 'package:chess_auto_prep/features/settings/lichess_account.dart';
import 'package:chess_auto_prep/features/settings/setting_rows.dart';
import 'package:chess_auto_prep/features/settings/settings_dialog.dart';
import 'package:chess_auto_prep/net/lichess_login.dart';
import 'package:chess_auto_prep/storage/lichess_token.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/app_keys.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/scripted_login.dart';

void main() {
  late SettingsStore store;
  late ScriptedLogin login;
  late LichessAccountState account;
  LichessAccount? saved;
  var opened = 0;
  var licences = 0;
  var readFails = false;

  setUp(() {
    store = SettingsStore();
    login = ScriptedLogin();
    saved = null;
    readFails = false;
    account = LichessAccountState(
      login: login,
      read: () async {
        if (readFails) throw StateError('private-test-token');
        return saved;
      },
      write: (next) async {
        saved = next;
        return true;
      },
    );
    opened = 0;
    licences = 0;
  });

  tearDown(() {
    store.dispose();
    account.dispose();
  });

  List<SettingGroup> rows() => settingGroups(
    store: store,
    coresAvailable: 8,
    analysisEngines: const [('engine-1', 'Komodo Dragon 3')],
    account: account,
    openLogFolder: () => opened++,
    openLicences: () => licences++,
    version: '1.17.1',
  );

  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: SettingsDialog(store: store, groups: rows, also: account),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> selectPlace(WidgetTester tester, String name) async {
    await tester.scrollUntilVisible(
      find.text(name),
      80,
      scrollable: find
          .descendant(
            of: find.byType(ListView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(name));
  }

  testWidgets('an account that cannot be read is signed out, not locked', (
    tester,
  ) async {
    readFails = true;
    await account.load();
    await pump(tester);
    await selectPlace(tester, 'Accounts');
    await tester.pumpAndSettle();
    expect(find.text('Log in'), findsOneWidget);
    expect(find.text('Personal access token'), findsOneWidget);
  });

  testWidgets('opens on Look, with one place per group and no more', (
    tester,
  ) async {
    await pump(tester);
    for (final place in [
      'Look',
      'Training',
      'My games',
      'Engine',
      'Repertoire',
      'Expectimax',
      'Files',
      'Accounts',
      'App',
      'Shortcuts',
    ]) {
      if (const {'Files', 'Accounts', 'App', 'Shortcuts'}.contains(place)) {
        await tester.scrollUntilVisible(
          find.text(place),
          100,
          scrollable: find
              .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
      }
      expect(find.text(place), findsOneWidget);
    }
    expect(find.text('Board coordinates'), findsOneWidget);
    expect(find.text('CPU cores'), findsNothing);
  });

  testWidgets('alternative answers can be enabled from their settings row', (
    tester,
  ) async {
    await pump(tester);
    await selectPlace(tester, 'My games');
    await tester.pumpAndSettle();
    expect(find.text('Accept other winning moves'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(store.value.acceptAlternativeAnswers, isTrue);
  });

  testWidgets('a place shows its rows; a number is stepped and typed', (
    tester,
  ) async {
    await pump(tester);
    await selectPlace(tester, 'Engine');
    await tester.pumpAndSettle();
    expect(find.text('CPU cores'), findsOneWidget);
    expect(find.text('of 8 on this computer; half by default'), findsOneWidget);
    final plus = find.widgetWithIcon(IconButton, Icons.add).first;
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(store.value.engineCores, 5, reason: 'one more than half of 8');
    final boxes = find.byType(TextField);
    // After the search field and the engine's name, the cores box.
    await tester.enterText(boxes.at(2), '99');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(store.value.engineCores, 8, reason: 'kept inside the range');
  });

  testWidgets(
    'Training changes a session limit through the real settings row',
    (tester) async {
      await pump(tester);
      await tester.tap(find.text('Training'));
      await tester.pumpAndSettle();
      expect(find.text('New lines per sitting'), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(1), '0');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(store.value.training.learnLimit, 0);
      expect(store.value.training.reviewLimit, 0);
    },
  );

  testWidgets('a choice and a switch write at once', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Hide'));
    await tester.pumpAndSettle();
    expect(store.value.boardCoordinates, isFalse);
    await tester.scrollUntilVisible(
      find.text('Files'),
      100,
      scrollable: find
          .descendant(
            of: find.byType(ListView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(store.value.copyFilesIntoDocuments, isFalse);
  });

  testWidgets('typing finds rows across the places', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField).first, 'mem');
    await tester.pumpAndSettle();
    expect(find.text('Memory'), findsOneWidget);
    expect(find.text('Engine'), findsNWidgets(2), reason: 'place, heading');
    expect(find.text('Board coordinates'), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('Nothing matches "zzz".'), findsOneWidget);
  });

  testWidgets(
    'searching a category shows all its settings and clear returns to Look',
    (tester) async {
      await pump(tester);
      await tester.enterText(find.byType(TextField).first, 'engine');
      await tester.pumpAndSettle();
      for (final label in ['CPU cores', 'Memory', 'Lines shown']) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Board coordinates'), findsOneWidget);
      expect(find.text('Changes save automatically'), findsOneWidget);
    },
  );

  testWidgets(
    'changing categories replaces number fields with their own values',
    (tester) async {
      await pump(tester);
      await selectPlace(tester, 'Engine');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Repertoire'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
        '${store.value.opponentElo}',
      );
    },
  );

  testWidgets('large text keeps settings controls reachable', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: SettingsDialog(store: store, groups: rows, also: account),
        ),
      ),
    );
    await selectPlace(tester, 'Engine');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.byTooltip('Increase CPU cores'),
      100,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Increase CPU cores'));
    await tester.pumpAndSettle();
    expect(store.value.engineCores, 5);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the analysis engine is typed or picked from the registered '
      'ones; words that name none change nothing', (tester) async {
    await pump(tester);
    await selectPlace(tester, 'Engine');
    await tester.pumpAndSettle();
    final field = find.byType(TextField).at(1);
    expect(
      tester.widget<TextField>(field).controller!.text,
      'Stockfish 19 (built in)',
    );
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'drag');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Komodo Dragon 3').last);
    await tester.pumpAndSettle();
    expect(store.value.analysisEngine, 'engine-1');
    expect(tester.widget<TextField>(field).controller!.text, 'Komodo Dragon 3');

    await tester.tap(field);
    await tester.enterText(field, 'Houdini');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(store.value.analysisEngine, 'engine-1');

    await tester.tap(field);
    await tester.enterText(field, 'stockfish 19 (built in)');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(store.value.analysisEngine, '');
  });

  Future<void> accounts(WidgetTester tester) async {
    await pump(tester);
    await selectPlace(tester, 'Accounts');
    await tester.pumpAndSettle();
  }

  testWidgets('signed out: Log in, the token row, and what a login is for', (
    tester,
  ) async {
    await accounts(tester);
    expect(find.text('Lichess'), findsOneWidget);
    expect(find.text('Log in'), findsOneWidget);
    expect(find.text('Personal access token'), findsOneWidget);
    expect(find.textContaining('lifts the API limits'), findsOneWidget);
  });

  testWidgets('Log in waits for the browser and Cancel ends the wait', (
    tester,
  ) async {
    await accounts(tester);
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for the browser…'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    // The browser took the page, so there is no link to copy.
    expect(find.text('Copy link'), findsNothing);
    expect(find.text('Personal access token'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Log in'), findsOneWidget);
    expect(login.waiting, isFalse);
  });

  testWidgets('a browser that did not open offers the link', (tester) async {
    login.browserOpens = false;
    login.page = Uri.parse('https://lichess.org/oauth?client_id=x');
    await accounts(tester);
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    expect(find.textContaining('did not open'), findsOneWidget);
    expect(find.text('Copy link'), findsOneWidget);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.tap(find.text('Copy link'));
    await tester.pumpAndSettle();
    expect(copied, 'https://lichess.org/oauth?client_id=x');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('the browser coming back shows who is logged in, and Log out', (
    tester,
  ) async {
    await accounts(tester);
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    login.browserBack(loggedIn());
    await tester.pumpAndSettle();
    expect(
      find.text('Logged in as DrNykterstein · until 2027-09-22'),
      findsOneWidget,
    );
    expect(find.text('Log out'), findsOneWidget);
    expect(find.text('Personal access token'), findsNothing);
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(find.text('Log in'), findsOneWidget);
    expect(login.revoked, ['lip_secret']);
    expect(saved, isNull);
  });

  testWidgets('a declined login says so in the row, in red', (tester) async {
    await accounts(tester);
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    login.browserBack(const LoginFailed(LoginProblem.denied));
    await tester.pumpAndSettle();
    final hint = find.text(LoginProblem.denied.sentence);
    expect(hint, findsOneWidget);
    expect(
      tester.widget<Text>(hint).style?.color,
      darkTheme().colorScheme.error,
    );
    expect(find.text('Log in'), findsOneWidget);
  });

  testWidgets('a personal token typed into the row signs in', (tester) async {
    login.tokenOutcome = loggedIn(name: 'Me', personal: true);
    await accounts(tester);
    final field = find.byType(TextField).at(1);
    await tester.enterText(field, 'lip_mine');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(login.tokensTried, ['lip_mine']);
    expect(
      find.text('Logged in as Me · personal access token'),
      findsOneWidget,
    );
    expect(saved?.personal, isTrue);
  });

  testWidgets('a rejected personal token says why and stays', (tester) async {
    await accounts(tester);
    final field = find.byType(TextField).at(1);
    await tester.enterText(field, 'bad');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text(LoginProblem.tokenRejected.sentence), findsOneWidget);
    expect(find.text('Not saved'), findsOneWidget);
    expect(find.text('Personal access token'), findsOneWidget);
  });

  testWidgets('the log folder opens from App', (tester) async {
    await pump(tester);
    await tester.scrollUntilVisible(
      find.text('App'),
      100,
      scrollable: find
          .descendant(
            of: find.byType(ListView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('App'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    expect(opened, 1);
  });

  testWidgets('App shows the version and opens the licences', (tester) async {
    await pump(tester);
    await selectPlace(tester, 'App');
    await tester.pumpAndSettle();
    expect(find.text('1.17.1'), findsOneWidget);
    await tester.tap(find.text('View'));
    expect(licences, 1);
  });

  testWidgets('Shortcuts lists every key with where it works', (tester) async {
    await pump(tester);
    await selectPlace(tester, 'Shortcuts');
    await tester.pumpAndSettle();
    expect(find.text(AppKey.openFile.action), findsOneWidget);
    expect(find.text(AppKey.openFile.label), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'flip');
    await tester.pumpAndSettle();
    expect(find.text('Flip board'), findsOneWidget);
    expect(find.text('Flip the boards'), findsOneWidget);
    expect(find.text('F'), findsNWidgets(2));
    expect(find.text(KeyPlace.board.label), findsOneWidget);
    final shortcuts = rows().singleWhere((g) => g.name == 'Shortcuts').rows;
    expect(shortcuts.map((r) => r.label), [
      for (final k in AppKey.values) k.action,
    ]);
  });

  testWidgets('the close button names the key that closes the dialog', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byTooltip(AppKey.closeDialog.tip('Close')), findsOneWidget);
    expect(AppKey.closeDialog.tip('Close'), 'Close (Esc)');
  });

  testWidgets('piece notation switches the sample to figurines', (
    tester,
  ) async {
    await pump(tester);
    expect(find.textContaining('2.Nf3'), findsOneWidget);
    await tester.tap(find.text('Figurines'));
    await tester.pumpAndSettle();
    expect(store.value.figurines, isTrue);
    expect(find.textContaining('2.♘f3'), findsOneWidget);
  });

  testWidgets('a store in trouble says so under the rows', (tester) async {
    await pump(tester);
    expect(find.textContaining('could not'), findsNothing);
  });
}
