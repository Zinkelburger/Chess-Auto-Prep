import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../diagnostics/log.dart';
import '../engines/analysis_launch.dart';
import '../features/databases/twic_download_dialog.dart';
import '../features/settings/bughouse_rows.dart';
import '../features/settings/lichess_login_dialog.dart';
import '../features/settings/setting_rows.dart';
import '../features/settings/update_prompt.dart';
import '../storage/chapter_files.dart';
import '../storage/diagnostic_report.dart';
import '../storage/pgn_file_picker.dart';
import '../ui/dialog_focus.dart';
import '../ui/move_notation.dart';
import '../ui/theme.dart';
import '../workspace/document/document_session.dart';
import '../workspace/document/save_copy.dart';
import '../workspace/document/session_results.dart';
import 'app_parts.dart';
import 'environment.dart';
import 'exit_guard.dart';
import 'native_desktop.dart';
import 'native_file_requests.dart';
import 'shell.dart';
import 'window_close.dart';
import 'window_input.dart';

/// The app on this machine: [AppParts] over the native environment, the
/// window's dialogs, and the way out.
class ChessAutoPrep extends StatefulWidget {
  const ChessAutoPrep({
    super.key,
    required this.documents,
    required this.support,
    required this.logFolder,
    required this.closeLog,
    this.cache,
  });

  /// The user's Documents directory; repertoires live under it.
  final Directory documents;

  /// Where downloaded updates wait to be installed; without it the app
  /// does not update itself.
  final Directory? cache;

  /// The app's own folder, where the engine is installed and the settings
  /// are kept.
  final Directory support;

  /// Where the log file is, for the settings page to open.
  final Directory logFolder;

  /// Flushes and closes the log file `main` opened. Called on the way
  /// out, after the engines, so their last words reach the file.
  final Future<void> Function() closeLog;

  @override
  State<ChessAutoPrep> createState() => _ChessAutoPrepState();
}

class _ChessAutoPrepState extends State<ChessAutoPrep> {
  /// The dialogs are raised over the app, not over this widget, which sits
  /// above the navigator that shows them.
  final _navigator = GlobalKey<NavigatorState>();

  late final _parts = AppParts(
    AppEnvironment.native(
      documents: widget.documents,
      support: widget.support,
      cache: widget.cache,
    ),
    question: DraftDialog(_navigator),
    input: DialogInput(_navigator),
    copyOnLeave: _copyOnLeave,
  );

  late final _quit = AppExit(
    guard: _parts.exit,
    navigatorKey: _navigator,
    prepare: _parts.prepareToClose,
    onCancelled: _parts.resumeAfterClose,
    beforeExit: _parts.finishForClose,
    stopEngines: _parts.env.stopEngines,
    closeLog: widget.closeLog,
  );
  late final AppLifecycleListener _lifecycle;
  late final _windowClose = WindowClose(_quit.leave);
  late final _desktopFiles = NativeFileRequests(
    open: (path) async {
      if (!_quit.closing.value) {
        await _parts.requests.openFile(ChapterRef.at(path));
      }
    },
  );

  /// Writes the words on screen beside the original, under a name the user
  /// gives, and answers what came of it; null when they gave none. The
  /// question on the way out points at this because it is the one way out
  /// that keeps them.
  ///
  /// The copy does not take the session over: the user answered this while
  /// going somewhere else, and the document they are going to is the one
  /// they asked for.
  Future<CopyResult?> _copyOnLeave(DocumentSession session) async {
    final context = _navigator.currentContext;
    if (context == null) return null;
    final source = CopySource(session);
    final name = await askCopyName(context);
    if (name == null) return null;
    if (!source.matches(session)) return copyOvertaken;
    return session.copyAside(name);
  }

  List<SettingGroup> _settingRows() => settingGroups(
    store: _parts.settings,
    coresAvailable: _parts.env.coresAvailable,
    analysisEngines: [
      for (final engine in [...?_parts.tournaments?.engines])
        if (analysesBoard(engine)) (engine.id, engine.name),
    ],
    account: _parts.account,
    openLogFolder: () => unawaited(openFolder(widget.logFolder)),
    openLicences: _openLicences,
    version: _version,
    copyDiagnostics: () => unawaited(_copyDiagnostics()),
    diagnostics: _diagnostics.value,
    updates: _parts.updates,
    bughouse: _bughouseRows(),
  );

  /// Settings ▸ Bughouse's facts: the NVIDIA GPU and why the built-in
  /// build cannot run are asked the first time the page is built, once.
  BughouseFacts _bughouseRows() {
    final bughouse = _parts.env.bughouse;
    if (!_bughouseAsked) {
      _bughouseAsked = true;
      unawaited(() async {
        final (nvidia, problem) = await (
          bughouse.nvidia(),
          bughouse.builtInProblem(),
        ).wait;
        if (mounted) {
          _bughouseFacts.value = (
            nvidia: nvidia,
            known: true,
            problem: problem,
          );
        }
      }());
    }
    final facts = _bughouseFacts.value;
    return (
      gpu: bughouse.gpu,
      nvidia: facts.nvidia,
      nvidiaKnown: facts.known,
      builtInProblem: facts.problem,
      builtInNote: _builtInNote,
      pickExecutable: () =>
          pickExecutableFile(title: 'Choose a Hivemind executable'),
    );
  }

  bool _bughouseAsked = false;
  final _bughouseFacts =
      ValueNotifier<({String? nvidia, bool known, String? problem})>((
        nvidia: null,
        known: false,
        problem: null,
      ));

  /// What the built-in build runs on: the CPU, or Core ML on Apple Silicon.
  static String get _builtInNote => Abi.current() == Abi.macosArm64
      ? 'Ships with the app; uses Core ML on this Mac'
      : 'Ships with the app; runs on the CPU';

  /// The installed version, for Settings ▸ App and the licences; null
  /// until [AppUpdates.start] has read it, and when it cannot be.
  String? get _version => switch (_parts.updates?.version) {
    final version? when version.isNotEmpty => version,
    _ => null,
  };

  void _openLicences() {
    final context = _navigator.currentContext;
    if (context == null) return;
    showLicensePage(
      context: context,
      applicationName: 'Chess Auto Prep',
      applicationVersion: _version,
    );
  }

  final _dialogFocus = DialogFocus();
  final _diagnostics = ValueNotifier(DiagnosticCopyState.idle);
  late final _settingsAlso = Listenable.merge([
    _parts.account,
    // The registered engines the analysis can run.
    ?_parts.tournaments,
    _diagnostics,
    ?_parts.updates,
    _bughouseFacts,
    ?_parts.env.bughouse.gpu,
  ]);

  Future<void> _copyDiagnostics() async {
    if (_diagnostics.value == DiagnosticCopyState.copying) return;
    _diagnostics.value = DiagnosticCopyState.copying;
    try {
      final report = await DiagnosticReport(widget.logFolder).read();
      if (!mounted) return;
      await Clipboard.setData(ClipboardData(text: report));
      if (mounted) _diagnostics.value = DiagnosticCopyState.copied;
    } catch (error) {
      log.w('Copy diagnostics', error);
      if (mounted) _diagnostics.value = DiagnosticCopyState.failed;
    }
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onExitRequested: _quit.leave,
      onInactive: _parts.windowLeft,
      onHide: _parts.windowLeft,
    );
    unawaited(_windowClose.attach());
    unawaited(_start());
  }

  bool _ready = false;

  /// Settings never hold the window back: a file that cannot be read is
  /// moved aside and the defaults are used, so starting always ends here.
  Future<void> _start() async {
    await _parts.start();
    if (!mounted) return;
    setState(() => _ready = true);
    await _desktopFiles.start();
  }

  @override
  void dispose() {
    _desktopFiles.dispose();
    _windowClose.detach();
    _lifecycle.dispose();
    _quit.closing.dispose();
    _diagnostics.dispose();
    _bughouseFacts.dispose();
    _parts.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Chess Auto Prep',
      navigatorKey: _navigator,
      navigatorObservers: [_dialogFocus],
      theme: darkTheme(),
      debugShowCheckedModeBanner: false,
      // Above the navigator, so dialogs write moves the chosen way too.
      builder: (context, child) => ListenableBuilder(
        listenable: _parts.settings,
        builder: (context, _) => MoveNotation(
          figurines: _parts.settings.value.figurines,
          child: child!,
        ),
      ),
      home: ValueListenableBuilder<bool>(
        valueListenable: _quit.closing,
        builder: (context, closing, child) => AbsorbPointer(
          absorbing: closing,
          child: ExcludeFocus(excluding: closing, child: child!),
        ),
        child: !_ready
            ? _startup()
            : _withUpdatePrompt(
                Shell(
                  requests: _parts.requests,
                  workspace: _parts.workspace,
                  documents: _parts.documents,
                  training: _parts.training,
                  labs: _parts.labs,
                  players: _parts.players,
                  databases: _parts.databases,
                  tournaments: _parts.tournaments,
                  fullScreen: _parts.fullScreen,
                  settingRows: _settingRows,
                  settingsAlso: _settingsAlso,
                  onDownloadTwic: _downloadTwic,
                  onExplorerLogin: (context) =>
                      showLichessLogin(context, _parts.account),
                ),
              ),
      ),
    );
  }

  /// The shell, with the new-version question over it when the app updates.
  Widget _withUpdatePrompt(Widget shell) => switch (_parts.updates) {
    final updates? => UpdatePrompt(
      updates: updates,
      navigator: _navigator,
      closeApp: _windowClose.close,
      child: shell,
    ),
    null => shell,
  };

  Future<bool> _downloadTwic(BuildContext context) async {
    if (!_parts.databases.offersDownload) return false;
    await showTwicDownload(context, _parts.databases);
    await _parts.databases.refresh();
    return _parts.env.masterBook.available();
  }

  Widget _startup() =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}

/// The way out of the app: what the user typed reaches the disk — or they
/// say to close without it — then the engines are quit, the polite path
/// where a killed app relies on the pipes instead, and the log is closed
/// last so their final words are in it.
///
/// The window can be asked to close again while the first answer is still
/// being worked out: a second click on the close button, or one made while
/// the question about the unsaved words is up. Every request gets that one
/// answer, so the engines are never stopped under a dialog and the log is
/// never closed twice. A request that ended with the window staying open is
/// forgotten, so the next click asks again.
final class AppExit {
  AppExit({
    required this._guard,
    this.navigatorKey,
    this.prepare,
    this.onCancelled,
    this.beforeExit,
    required this._stopEngines,
    required this._closeLog,
  });

  final void Function()? prepare;
  final void Function()? onCancelled;

  /// Runs once the close is going ahead, before the engines stop: what is
  /// only worth doing when the window really goes.
  final Future<void> Function()? beforeExit;
  final GlobalKey<NavigatorState>? navigatorKey;
  final closing = ValueNotifier(false);
  final ExitGuard _guard;
  final Future<void> Function() _stopEngines;
  final Future<void> Function() _closeLog;

  /// The answer being worked out for a close that was asked for already.
  Future<AppExitResponse>? _leaving;

  /// Whether the window may close, with the engines and the log shut when
  /// it may.
  Future<AppExitResponse> leave() => _leaving ??= _leaveOnce().whenComplete(() {
    if (!closing.value) _leaving = null;
  });

  Future<AppExitResponse> _leaveOnce() async {
    final focus = FocusManager.instance.primaryFocus;
    focus?.unfocus();
    closing.value = true;
    _guard.cancelNavigation();
    final barrier = _blockInput();
    var exited = false;
    try {
      prepare?.call();
      if (!await _draftIsSettled()) return AppExitResponse.cancel;
      try {
        await beforeExit?.call();
      } on Object catch (error) {
        // Nothing done on the way out decides whether the window closes.
        log.w('finish before closing', error);
      }
      await _stopEngines();
      log.i('exit');
      // A log that cannot be written never decides whether the window closes.
      try {
        await _closeLog().timeout(const Duration(seconds: 2));
      } on Object catch (error) {
        log.w('close log', error);
      }
      exited = true;
      return AppExitResponse.exit;
    } finally {
      if (!exited) {
        if (barrier?.isActive ?? false) {
          barrier!.navigator?.removeRoute(barrier);
        }
        closing.value = false;
        onCancelled?.call();
        if (focus?.context != null && focus!.canRequestFocus) {
          focus.requestFocus();
        }
      }
    }
  }

  /// Cover existing routes too, including an open settings or name dialog.
  /// The exit decision is pushed above this route and remains interactive.
  /// Removing this exact route on cancellation preserves the underlying draft.
  RawDialogRoute<void>? _blockInput() {
    final navigator = navigatorKey?.currentState;
    if (navigator == null) return null;
    final barrier = RawDialogRoute<void>(
      barrierDismissible: false,
      barrierColor: null,
      transitionDuration: Duration.zero,
      requestFocus: true,
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
      pageBuilder: (context, animation, secondaryAnimation) => PopScope(
        canPop: false,
        child: Focus(
          autofocus: true,
          onKeyEvent: (_, _) => KeyEventResult.handled,
          child: const SizedBox.expand(),
        ),
      ),
    );
    unawaited(navigator.push(barrier));
    return barrier;
  }

  /// Words in a field the user never left are committed the way clicking
  /// elsewhere commits them, by taking the focus away; the focus change is
  /// applied in a microtask, so the edit is only made a turn later. Then the
  /// file is waited for, because the window closes next — but not for ever,
  /// which is [ExitGuard]'s job.
  Future<bool> _draftIsSettled() async {
    await Future<void>.delayed(Duration.zero);
    return _guard.mayClose();
  }
}
