import 'dart:async';

import 'package:flutter/material.dart';

import '../../diagnostics/log.dart';
import '../../storage/backup_history.dart';
import '../../storage/backups.dart';
import '../../storage/chapter_files.dart';
import '../../storage/disk_usage.dart' show formatBytes;
import '../../ui/attempting.dart';
import '../../ui/dialog_content.dart';
import '../../ui/form_dialog.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/relative_time.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';

/// Picks an earlier version of [ref] to restore as a separate copy, its PGN
/// shown before anything happens; answers that PGN, or null.
///
/// The list is read before the dialog opens, so a file with no earlier
/// version gets a sentence and not a large dialog with nothing in it. A list
/// that could not be read is the dialog's to say and to try again.
Future<String?> showBackupHistory(
  BuildContext context,
  BackupHistory history,
  ChapterRef ref,
) async {
  List<BackupVersion>? versions;
  try {
    versions = await history.versions(ref);
  } on Object catch (error) {
    log.w('read version history', error);
  }
  if (!context.mounted) return null;
  return showDialog<String>(
    context: context,
    builder: (_) => versions != null && versions.isEmpty
        ? _NoHistory(ref)
        : _History(history: history, ref: ref, versions: versions),
  );
}

String _title(ChapterRef ref) => 'Version history · ${ref.fileName}';

/// What is kept, said once under the list and where there is none yet.
const _whatIsKept =
    'Every version from the last 2 hours is kept. Older ones thin out with '
    'age, down to one a week.';

class _NoHistory extends StatelessWidget {
  const _NoHistory(this.ref);

  final ChapterRef ref;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_title(ref)),
    content: DialogContent(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Space.s,
        children: [
          const Text('No earlier versions.'),
          Text(_whatIsKept, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    ),
    actions: [
      TextButton(
        autofocus: true,
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}

class _History extends StatefulWidget {
  const _History({
    required this.history,
    required this.ref,
    required this.versions,
  });
  final BackupHistory history;
  final ChapterRef ref;

  /// The versions kept, newest first; null when they could not be read.
  final List<BackupVersion>? versions;
  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> with Attempting<_History> {
  late List<BackupVersion>? _versions = widget.versions;
  BackupVersion? _selected;
  String? _text;

  @override
  void initState() {
    super.initState();
    if (_versions?.firstOrNull case final newest?) {
      unawaited(_select(newest));
    } else {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final versions = await attempt(
      'read version history',
      () => widget.history.versions(widget.ref),
      failure: 'Could not read the version history.',
    );
    if (versions == null) return;
    setState(() => _versions = versions);
    if (versions.firstOrNull case final newest?) await _select(newest);
  }

  Future<void> _select(BackupVersion version) async {
    setState(() {
      _selected = version;
      _text = null;
    });
    final text = await attempt(
      'read archived version',
      () => widget.history.text(widget.ref, version),
      failure: 'Could not read this version.',
    );
    if (text != null) {
      setState(() => _text = text);
    } else if (mounted) {
      await _checkStillKept(version);
    }
  }

  /// A save may thin the history out while the dialog shows it: then the list
  /// is read again, and says so when [version] has gone from it.
  Future<void> _checkStillKept(BackupVersion version) async {
    final unread = problem;
    final versions = await attempt(
      'read version history',
      () => widget.history.versions(widget.ref),
      failure: 'Could not read this version.',
    );
    if (versions == null) return;
    final kept = versions.any((v) => v.file == version.file);
    setState(() {
      _versions = versions;
      if (!kept) _selected = null;
      problem = kept ? unread : 'That version has since thinned out.';
    });
  }

  @override
  Widget build(BuildContext context) => FormDialog(
    title: _title(widget.ref),
    width: dialogWide,
    working: busy,
    canFail: true,
    problem: problem,
    problemAction: _versions == null && !busy
        ? OutlinedButton(
            onPressed: () => unawaited(_load()),
            child: const Text('Try again'),
          )
        : null,
    confirm: 'Restore as new repertoire',
    onConfirm: busy || _text == null
        ? null
        : () => Navigator.pop(context, _text),
    body: SizedBox(
      height: dialogListHeight * textScaleOf(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.m,
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.m,
              children: [
                SizedBox(
                  width: dialogSideListWidth * textScaleOf(context),
                  child: _list(_versions ?? const []),
                ),
                Expanded(child: _preview(context)),
              ],
            ),
          ),
          Text(_whatIsKept, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    ),
  );

  Widget _list(List<BackupVersion> versions) => ListView.builder(
    itemCount: versions.length,
    itemBuilder: (context, index) {
      final version = versions[index];
      return ListRow(
        selected: _selected?.file == version.file,
        height: twoLineRowHeight,
        onTap: busy ? null : () => unawaited(_select(version)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_when(versions, index)),
            Text(
              formatBytes(version.size),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      );
    },
  );

  /// When a version was kept, with seconds where the one over or under it
  /// is of the same minute.
  static String _when(List<BackupVersion> versions, int index) {
    final said = momentOf(versions[index].time);
    final twice = [
      if (index > 0) versions[index - 1],
      if (index + 1 < versions.length) versions[index + 1],
    ].any((near) => momentOf(near.time) == said);
    return momentOf(versions[index].time, seconds: twice);
  }

  /// The version's own words, on the reading card's black.
  Widget _preview(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(readingCardRadius),
      ),
      child: switch (_text) {
        final text? => SingleChildScrollView(
          key: ValueKey(_selected?.file),
          padding: const EdgeInsets.all(Space.m),
          child: SelectableText(text, style: monoText),
        ),
        null when _selected == null && !busy && _versions != null =>
          const ListMessage(
            'Select a version to preview its PGN.',
            inset: Space.m,
          ),
        null => null,
      },
    );
  }
}
