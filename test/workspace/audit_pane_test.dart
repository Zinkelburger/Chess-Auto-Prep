import 'dart:io';

import 'package:chess_auto_prep/chess/audit/chapter_audit.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/move_policy.dart';
import 'package:chess_auto_prep/net/remote_queue.dart';
import 'package:chess_auto_prep/storage/audit_store.dart';
import 'package:chess_auto_prep/storage/eval_cache.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/longest_fit.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/ui/toggle_chip.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/book/replies.dart';
import 'package:chess_auto_prep/workspace/review/audit_pane.dart';
import 'package:chess_auto_prep/workspace/review/chapter_audit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/app_fonts.dart';
import '../support/audit_fixture.dart';
import '../support/book_moves_fixture.dart';
import '../support/scripted_engine.dart';
import '../support/session_fixture.dart';

void main() {
  late SessionFixture fixture;
  late EngineAnalysis analysis;
  late EngineJobs jobs;
  late SettingsStore settings;
  late AuditStore store;
  late EvalCache cache;
  late ChapterAudit audit;
  late BookOver book;

  ChapterAudit auditOver(RemoteQueue lookups) => ChapterAudit(
    session: fixture.session,
    jobs: jobs,
    launch: () async => Started(TableEngine(auditTable())),
    evalCache: () => cache,
    store: () => store,
    model: ReplyModel(
      models: const OpponentModels.same(AuditShares()),
      settings: settings,
    ),
    settings: settings,
    book: book.moves,
    lookups: lookups,
  );

  setUp(() async {
    fixture = await openSession(auditChapter);
    analysis = EngineAnalysis(
      fixture.session,
      () async => Started(ScriptedEngine()),
    );
    settings = SettingsStore();
    store = AuditStore.inMemory();
    cache = EvalCache.inMemory();
    jobs = EngineJobs(analysis);
    book = BookOver(fixture.session);
    audit = auditOver(RemoteQueue.none());
  });

  tearDown(() {
    audit.dispose();
    book.dispose();
    jobs.dispose();
    analysis.dispose();
    settings.dispose();
    store.close();
    cache.close();
    fixture.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    double textScale = 1,
    double? width,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: SizedBox(
              width: width,
              child: AuditPane(audit: audit, session: fixture.session),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> runAudit(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Audit'));
    await tester.runAsync(() async {
      while (audit.running) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pump();
  }

  testWidgets('Audit lists what it found; a row goes to its position and × '
      'puts it aside until Restore', (tester) async {
    await pump(tester);
    await runAudit(tester);
    expect(find.text('Checked 4 positions · 2 findings'), findsOneWidget);
    expect(find.textContaining('Strong reply'), findsOneWidget);
    expect(find.textContaining('Mistake'), findsOneWidget);
    expect(find.textContaining('loses 1.3 · best Nf3'), findsOneWidget);

    await tester.tap(find.textContaining('Mistake'));
    await tester.pump();
    expect(fixture.session.cursor.fen, after('e2e4 c7c5'));

    await tester.tap(find.byTooltip('Hide this finding').last);
    await tester.pump();
    expect(find.textContaining('Strong reply'), findsNothing);
    expect(find.text('1 dismissed'), findsOneWidget);
    await tester.tap(find.text('Restore'));
    await tester.pump();
    expect(find.textContaining('Strong reply'), findsOneWidget);
    expect(find.text('1 dismissed'), findsNothing);
  });

  testWidgets('beside the moves in a small window every fact shown is whole, '
      'and the others are on hover', (tester) async {
    await tester.runAsync(loadAppFonts);
    await pump(tester, width: 210);
    await runAudit(tester);
    expect(find.text('Checked 4 · 2 findings'), findsOneWidget);
    expect(find.byTooltip('Checked 4 positions · 2 findings'), findsOneWidget);
    for (final text in tester.renderObjectList<RenderParagraph>(
      find.descendant(
        of: find.byType(LongestFit),
        matching: find.byType(RichText),
      ),
    )) {
      expect(text.didExceedMaxLines, isFalse, reason: text.text.toPlainText());
    }
    expect(find.byTooltip(RegExp('no answer')), findsOneWidget);
    expect(find.textContaining('loses 1.3 · best Nf3'), findsOneWidget);
  });

  testWidgets('with larger text each finding keeps both lines whole', (
    tester,
  ) async {
    await pump(tester, textScale: 1.5);
    await runAudit(tester);
    expect(find.textContaining('Mistake'), findsOneWidget);
    expect(find.textContaining('loses 1.3 · best Nf3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('in a low pane the controls and the findings scroll as one', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final scale in [1.0, 2.0]) {
      await tester.binding.setSurfaceSize(const Size(320, 60));
      await pump(tester, textScale: scale);
      expect(tester.takeException(), isNull, reason: 'at $scale');
    }
    await pump(tester);
    await runAudit(tester);
    await tester.ensureVisible(find.textContaining('Mistake'));
    await tester.pump();
    expect(find.textContaining('Mistake').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a dismissal that cannot be saved says it lasts only until '
      'the app closes', (tester) async {
    final support = Directory.systemTemp.createTempSync('audit_pane');
    addTearDown(() => support.deleteSync(recursive: true));
    File(
      '${support.path}/audit_dismissed.db',
    ).writeAsStringSync('not a database, not even close to one');
    store.close();
    store = AuditStore.open(support);
    await pump(tester);
    await runAudit(tester);
    const warning =
        'Could not save the dismissals; they last until you audit again.';
    expect(find.text(warning), findsNothing);
    await tester.tap(find.byTooltip('Hide this finding').last);
    await tester.pump();
    expect(find.textContaining('Strong reply'), findsNothing);
    expect(find.text(warning), findsOneWidget);
  });

  testWidgets('a run that is not complete says so and offers to finish, '
      'though every position was checked', (tester) async {
    audit.dispose();
    audit = auditOver(
      RemoteQueue(MockClient((_) async => http.Response('', 503))),
    );
    await pump(tester);
    await tester.tap(find.widgetWithText(ToggleChip, 'ChessDB'));
    await tester.pump();
    await runAudit(tester);
    expect((audit.state as AuditDone).complete, isFalse);
    expect(
      find.text(
        'Checked 4 positions · 2 findings · ChessDB stopped answering · '
        'Audit again to finish',
      ),
      findsOneWidget,
    );
  });

  test('a missed mate or a mate walked into is said as a mate, never as '
      'pawns', () {
    WeakMove weak(int best, int played) => WeakMove(
      fen: after('e2e4 c7c5'),
      sans: const ['e4', 'c5'],
      san: 'Nc3',
      uci: 'b1c3',
      reach: null,
      best: Eval(best),
      played: Eval(played),
      bestSan: 'Nf3',
    );
    expect(auditFacts(weak(9997, 40)).join(' · '), 'misses mate · best Nf3');
    expect(auditFacts(weak(40, -9996)).join(' · '), 'allows mate · best Nf3');
    expect(auditFacts(weak(40, -90)).join(' · '), 'loses 1.3 · best Nf3');
  });
}
