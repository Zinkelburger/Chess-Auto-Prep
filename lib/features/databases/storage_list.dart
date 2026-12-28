import 'dart:async';

import 'package:flutter/material.dart';

import '../../storage/disk_usage.dart';
import '../../ui/app_icons.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/list_row.dart';
import '../../ui/problem_line.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'database_library.dart';

/// Shows what the app keeps on disk, measured. It is for the day the disk
/// fills up, so it is a row of the File menu and nothing on the page.
Future<void> showStorage(BuildContext context, DatabaseLibrary library) =>
    showDialog<void>(
      context: context,
      builder: (_) => _StorageDialog(library: library),
    );

int _total(List<StoreUsage> stores) =>
    stores.fold(0, (sum, store) => sum + store.bytes);

class _StorageDialog extends StatelessWidget {
  const _StorageDialog({required this.library});
  final DatabaseLibrary library;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      final muted = Theme.of(context).colorScheme.onSurfaceVariant;
      return AlertDialog(
        title: Text(
          library.measuring && library.storage.isEmpty
              ? 'Storage · measuring…'
              : 'Storage · ${formatBytes(_total(library.storage))}',
        ),
        content: SizedBox(
          width: dialogMedium,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final store in library.storage)
                if (store.bytes > 0)
                  RowLine(
                    key: ValueKey('store-${store.name}'),
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Tooltip(
                        message: store.path,
                        child: Text(store.name),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            formatBytes(store.bytes),
                            style: TextStyle(color: muted),
                          ),
                          if (store.removable)
                            ToolButton(
                              icon: AppIcons.delete,
                              tooltip: 'Delete ${store.name}',
                              onPressed: library.removing != null
                                  ? null
                                  : () => unawaited(_remove(context, store)),
                            ),
                        ],
                      ),
                    ),
                  ),
              if (library.problem case final problem?) ProblemLine(problem),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );

  Future<void> _remove(BuildContext context, StoreUsage store) async {
    final sure = await confirmAction(
      context,
      title: 'Delete “${store.name}”?',
      message: store.name.startsWith('Leftover')
          ? 'A copy left beside a database the app rebuilds. '
                'Deleting it frees ${formatBytes(store.bytes)}.'
          : 'Frees ${formatBytes(store.bytes)}. Download TWIC and import '
                'the PGN files again to get the games back; the PGN files '
                'themselves are not touched.',
      confirm: 'Delete',
    );
    if (sure) await library.remove(store);
  }
}
