import 'package:flutter/material.dart';

import 'file_names.dart';
import 'form_dialog.dart';
import 'problem_line.dart';
import 'theme.dart';

/// One more control under the name field, for a dialog that asks for a little
/// more than a name — the side a new repertoire plays.
///
/// It is given a way to ask the dialog to rebuild, so the caller keeps the
/// value its control collects and does not write the name field, its
/// validation and its buttons again to do it.
typedef NameDialogExtra =
    Widget Function(BuildContext context, VoidCallback changed);

/// Asks for a name and answers the trimmed one, or null when the user backed
/// out. A name the filesystem would refuse never leaves this dialog, unless
/// [validator] says what this name must be instead — a chapter name, say,
/// which is no file. [extraProblem] says what [extra] still needs, under it,
/// once the name will do.
Future<String?> showNameDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String confirm,
  String initial = '',
  NameDialogExtra? extra,
  String? Function()? extraProblem,
  String? Function(String name) validator = nameProblem,
}) => showDialog<String>(
  context: context,
  builder: (context) => _NameDialog(
    title: title,
    label: label,
    confirm: confirm,
    initial: initial,
    extra: extra,
    extraProblem: extraProblem,
    validator: validator,
  ),
);

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.label,
    required this.confirm,
    required this.initial,
    required this.extra,
    required this.extraProblem,
    required this.validator,
  });

  final String title;
  final String label;
  final String confirm;
  final String initial;
  final NameDialogExtra? extra;
  final String? Function()? extraProblem;
  final String? Function(String name) validator;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _field = TextEditingController(text: widget.initial);
  String? _problem;
  String? _extraProblem;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  /// The name is what the field holds without the spaces around it, which
  /// is what is checked and what is answered: a space typed at either end
  /// is neither refused nor kept.
  void _submit() {
    if (!mounted) return;
    final name = _field.text.trim();
    final problem = widget.validator(name);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    if (widget.extraProblem?.call() case final problem?) {
      setState(() => _extraProblem = problem);
      return;
    }
    Navigator.of(context).pop(name);
  }

  void _changed() {
    if (mounted) setState(() => _extraProblem = null);
  }

  @override
  Widget build(BuildContext context) {
    final extra = widget.extra;
    return FormDialog(
      title: widget.title,
      confirm: widget.confirm,
      onConfirm: _submit,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _field,
            autofocus: true,
            decoration: InputDecoration(
              labelText: widget.label,
              errorText: _problem,
            ),
            onChanged: (_) {
              if (mounted && _problem != null) {
                setState(() => _problem = null);
              }
            },
            // Also for an input method that submits without a key press.
            onSubmitted: (_) => _submit(),
          ),
          if (extra != null) ...[
            const SizedBox(height: Space.l),
            extra(context, _changed),
            if (widget.extraProblem != null) ProblemLine(_extraProblem),
          ],
        ],
      ),
    );
  }
}
