import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/audit/chapter_audit.dart';
import '../../chess/opponent_model.dart';
import '../../ui/app_icons.dart';
import '../../ui/list_row.dart';
import '../../ui/longest_fit.dart';
import '../../ui/problem_line.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import '../../ui/tool_button.dart';
import '../document/document_session.dart';
import 'chapter_audit.dart';

/// The Audit tab: the chapter's own moves checked against the engine.
///
/// A button starts the audit (Stop while it runs) and one quiet line says
/// how far it got. Under it, one row per finding, mistakes first: a
/// move of ours that loses, or a good reply of theirs the chapter never
/// answers. Clicking a row puts the board on the position before that
/// move, where the fix is played like any move; the × puts the finding
/// aside for this chapter.
class AuditPane extends StatefulWidget {
  const AuditPane({super.key, required this.audit, required this.session});

  final ChapterAudit audit;

  /// Followed so a finding the user has since fixed drops out at once.
  final DocumentSession session;

  @override
  State<AuditPane> createState() => _AuditPaneState();
}

class _AuditPaneState extends State<AuditPane> {
  /// Why the last press did nothing; cleared by the next.
  String? _problem;

  Future<void> _start() async {
    final problem = await widget.audit.start();
    if (!mounted) return;
    setState(() => _problem = problem);
  }

  @override
  Widget build(BuildContext context) {
    final audit = widget.audit;
    return ListenableBuilder(
      listenable: Listenable.merge([audit, widget.session]),
      builder: (context, _) {
        final findings = audit.findings;
        final pane = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _controls(context),
            _status(context, findings.length),
            const Divider(height: 1),
            Expanded(child: _list(context, findings)),
            if (audit.dismissalsNotKept) _notKept(context),
            if (audit.dismissedCount > 0) _dismissedRow(context),
          ],
        );
        final least = MediaQuery.textScalerOf(
          context,
        ).scale(auditPaneMinHeight);
        return LayoutBuilder(
          builder: (context, room) => room.maxHeight >= least
              ? pane
              : SingleChildScrollView(
                  child: SizedBox(height: least, child: pane),
                ),
        );
      },
    );
  }

  Widget _controls(BuildContext context) {
    final audit = widget.audit;
    final running = audit.state is AuditRunning;
    final stopping = switch (audit.state) {
      AuditRunning(:final stopping) => stopping,
      _ => false,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.s),
      child: Wrap(
        spacing: Space.s,
        runSpacing: Space.s,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (running)
            FilledButton.icon(
              onPressed: stopping ? null : audit.stop,
              icon: const Icon(AppIcons.stop, size: IconSize.action),
              label: const Text('Stop'),
            )
          else
            Tooltip(
              message: 'Check the chapter\'s moves and the replies it misses',
              child: FilledButton.icon(
                onPressed: audit.canStart ? () => unawaited(_start()) : null,
                icon: const Icon(AppIcons.run, size: IconSize.action),
                label: const Text('Audit'),
              ),
            ),
          ToggleChip(
            label: 'ChessDB',
            tooltip: 'Also ask ChessDB for good replies (sends positions)',
            selected: audit.askChessDb,
            onSelected: running
                ? null
                : (on) {
                    if (!mounted) return;
                    setState(() => audit.askChessDb = on);
                  },
          ),
        ],
      ),
    );
  }

  Widget _status(BuildContext context, int shown) {
    final theme = Theme.of(context);
    final found = shown == 1 ? '1 finding' : '$shown findings';
    // Each in fewer and fewer words, for the room there is.
    final (said, error) = switch (widget.audit.state) {
      _ when _problem != null => ([_problem!], true),
      AuditIdle() => (const [''], false),
      AuditRunning(:final checked, :final of, :final stopping) => (
        [
          '${stopping ? 'Stopping' : 'Checking'} · $checked of $of positions'
              ' · $found',
          '$checked of $of · $found',
        ],
        false,
      ),
      AuditDone(complete: true, :final of) => (
        [
          'Checked ${of == 1 ? '1 position' : '$of positions'} · $found',
          'Checked $of · $found',
          found,
        ],
        false,
      ),
      AuditDone(:final checked, :final of, :final chessDbDropped) => (
        [
          [
            checked < of
                ? 'Stopped at $checked of $of positions'
                : 'Checked ${of == 1 ? '1 position' : '$of positions'}',
            found,
            if (chessDbDropped) 'ChessDB stopped answering',
            'Audit again to finish',
          ].join(' · '),
          if (chessDbDropped)
            'ChessDB stopped · $found'
          else
            'Stopped at $checked of $of · $found',
          found,
        ],
        false,
      ),
      AuditFailed(:final reason) => ([reason], true),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s),
      child: Tooltip(
        message: said.first,
        child: LongestFit(
          choices: said,
          style: theme.textTheme.bodySmall?.copyWith(
            color: error ? theme.colorScheme.error : null,
          ),
        ),
      ),
    );
  }

  Widget _list(BuildContext context, List<AuditFinding> findings) {
    if (findings.isEmpty) {
      final words = switch (widget.audit.state) {
        AuditIdle() =>
          'Audit checks your moves and the good replies '
              'the chapter misses.',
        AuditRunning() => '',
        AuditDone() => 'Nothing found.',
        AuditFailed() => '',
      };
      return Padding(
        padding: const EdgeInsets.all(Space.m),
        child: Text(words, style: Theme.of(context).textTheme.bodySmall),
      );
    }
    return ListView.builder(
      itemCount: findings.length,
      itemExtent: rowExtent(context, twoLineRowHeight),
      itemBuilder: (context, index) {
        final finding = findings[index];
        return _FindingRow(
          key: ValueKey(finding.key),
          finding: finding,
          model: widget.audit.model,
          onOpen: () => widget.audit.goTo(finding),
          onDismiss: () => widget.audit.dismiss(finding),
        );
      },
    );
  }

  Widget _notKept(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: Space.m),
      child: ProblemLine(
        'Could not save the dismissals; they last until you audit again.',
      ),
    );
  }

  Widget _dismissedRow(BuildContext context) {
    final count = widget.audit.dismissedCount;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.m),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$count dismissed',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
          TextButton(
            onPressed: widget.audit.restoreDismissed,
            child: const Text('Restore'),
          ),
        ],
      ),
    );
  }
}

/// One finding: the move, what kind, and the numbers that make it one.
class _FindingRow extends StatelessWidget {
  const _FindingRow({
    super.key,
    required this.finding,
    required this.model,
    required this.onOpen,
    required this.onDismiss,
  });

  final AuditFinding finding;

  /// The opponent model a reply's share is from.
  final OpponentModel model;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return RowLine(
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.only(left: Space.m, right: Space.xs),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: auditMoveText(finding),
                            style: monoText.copyWith(color: scheme.onSurface),
                          ),
                          TextSpan(text: '  ${auditKind(finding)}'),
                        ],
                      ),
                      style: theme.textTheme.bodyMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    _numbers(theme.textTheme.labelSmall),
                  ],
                ),
              ),
              ToolButton(
                icon: AppIcons.close,
                tooltip: 'Hide this finding',
                onPressed: onDismiss,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// As many of the numbers as fit, whole; all of them on hover.
  Widget _numbers(TextStyle? style) {
    final facts = auditFacts(finding, model: model);
    return Tooltip(
      message: facts.join(' · '),
      child: LongestFit(
        choices: [
          for (var n = facts.length; n > 0; n--) facts.take(n).join(' · '),
        ],
        style: style,
      ),
    );
  }
}

String auditKind(AuditFinding finding) => switch (finding) {
  WeakMove(:final mistake) => mistake ? 'Mistake' : 'Inaccuracy',
  StrongReply() => 'Strong reply',
};

/// The move, numbered, a weak move of ours marked `?` (`?!` for an
/// inaccuracy): `12.Nf3?`, `9…Nd4`.
String auditMoveText(AuditFinding finding) {
  final mark = switch (finding) {
    WeakMove(:final mistake) => mistake ? '?' : '?!',
    StrongReply() => '',
  };
  final fen = finding.fen;
  return '${fen.fullMove}${fen.whiteToMove ? '.' : '…'}${finding.san}$mark';
}

/// What is at stake and how often it comes up, what matters most first: a
/// reply's share is under the name of the [model] that gave it. A mate is said
/// as one, never as pawns.
List<String> auditFacts(
  AuditFinding finding, {
  OpponentModel model = OpponentModel.maia,
}) {
  final reach = finding.reach;
  return [
    ...switch (finding) {
      WeakMove(:final missesMate, :final allowsMate, :final lossCp) => [
        missesMate
            ? 'misses mate'
            : allowsMate
            ? 'allows mate'
            : 'loses ${_pawns(lossCp!)}',
        'best ${finding.bestSan}',
      ],
      StrongReply(:final mates, :final behindCp, :final share) => [
        mates
            ? 'mates'
            : behindCp == 0
            ? 'their best'
            : '${_pawns(behindCp!)} below their best',
        if (share != null) '${model.label} ${(share * 100).round()}%',
      ],
    },
    if (reach != null) _reach(reach),
    if (finding is StrongReply) ...[
      'no answer',
      if (finding.fromChessDb) 'ChessDB',
    ],
  ];
}

String _pawns(int cp) => (cp / 100).toStringAsFixed(1);

String _reach(double reach) {
  if (reach >= 0.995) return 'always';
  final onceIn = reach <= 0 ? 0 : (1 / reach).round();
  return onceIn < 1 || onceIn > 9999 ? 'rarely' : '1 in $onceIn';
}
