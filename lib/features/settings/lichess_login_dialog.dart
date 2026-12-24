import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/dialog_content.dart';
import '../../ui/listening_state.dart';
import '../../ui/theme.dart';
import 'lichess_account.dart';
import 'setting_controls.dart';
import 'setting_rows.dart';

/// The explorer's sign-in door, using the same account and browser flow as
/// Settings. Dismissing it cancels a pending browser login.
Future<bool> showLichessLogin(
  BuildContext context,
  LichessAccountState account,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _LoginDialog(account: account),
  );
  if (account.status is Connecting) await account.cancel();
  return result ?? false;
}

class _LoginDialog extends StatefulWidget {
  const _LoginDialog({required this.account});
  final LichessAccountState account;

  @override
  State<_LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<_LoginDialog>
    with ListeningState<_LoginDialog> {
  /// The account up when the dialog opened: a cancelled login goes back to
  /// it, which is no new sign-in.
  late final AccountStatus _before;

  @override
  Listenable listenableOf(_LoginDialog widget) => widget.account;
  @override
  void initState() {
    super.initState();
    _before = widget.account.status;
    // Start only once the dialog is in the navigator, including re-login
    // when the saved credential was rejected.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.account.logIn());
    });
  }

  @override
  void changed() {
    if (!mounted) return;
    final account = widget.account;
    final status = account.status;
    final fresh = !identical(status, _before);
    // Logging in again that failed is back at the same account, with why.
    final failed =
        !fresh &&
        account.problem != null &&
        account.problem != LichessAccountState.renewLogin;
    if (status is SignedIn && !failed) {
      Navigator.of(context).pop(fresh);
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    return AlertDialog(
      title: const Text('Log in to Lichess'),
      content: DialogContent(
        width: dialogMedium,
        child: SettingRowView(
          row: SettingRow(
            'Lichess',
            AccountSetting(account),
            hint: account.problem ?? accountHint(account.status),
            warn: account.problem != null,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
