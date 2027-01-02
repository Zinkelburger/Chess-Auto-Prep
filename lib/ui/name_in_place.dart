import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// Lets the name on a list row be typed over where it stands: a double click
/// puts it in a field, Enter or a click elsewhere keeps what was typed, and
/// Esc leaves the name as it was.
///
/// [row] draws the row. It is given what a double click does, for
/// `ListRow.onDoubleTap`, and the field to show instead of the name while it
/// is being typed.
class NameInPlace extends StatefulWidget {
  const NameInPlace({
    super.key,
    required this.name,
    required this.problem,
    required this.onRename,
    required this.row,
    this.asked = false,
    this.onDone,
  });

  /// Whether the host asks for the name to be typed over, where it saw the
  /// double click itself, and what it is told once the field is gone.
  final bool asked;
  final VoidCallback? onDone;

  final String name;

  /// What is wrong with a name typed, or null for one that will do.
  final String? Function(String name) problem;

  /// Takes the new name, trimmed; null for a name that stays as it is.
  final ValueChanged<String>? onRename;

  final Widget Function(
    BuildContext context, {
    VoidCallback? edit,
    Widget? field,
  })
  row;

  @override
  State<NameInPlace> createState() => _NameInPlaceState();
}

class _NameInPlaceState extends State<NameInPlace> {
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _editing = widget.asked;
  }

  @override
  void didUpdateWidget(NameInPlace old) {
    super.didUpdateWidget(old);
    if (widget.asked && !old.asked) _editing = true;
  }

  void _edit() {
    if (mounted) setState(() => _editing = true);
  }

  void _done(String? name) {
    if (!mounted || !_editing) return;
    setState(() => _editing = false);
    widget.onDone?.call();
    if (name != null && name != widget.name) widget.onRename?.call(name);
  }

  @override
  Widget build(BuildContext context) => widget.row(
    context,
    edit: widget.onRename == null || _editing ? null : _edit,
    field: _editing && widget.onRename != null
        ? _NameField(name: widget.name, problem: widget.problem, onDone: _done)
        : null,
  );
}

class _NameField extends StatefulWidget {
  const _NameField({
    required this.name,
    required this.problem,
    required this.onDone,
  });

  final String name;
  final String? Function(String name) problem;

  /// The name typed, or null to leave it as it was.
  final ValueChanged<String?> onDone;

  @override
  State<_NameField> createState() => _NameFieldState();
}

class _NameFieldState extends State<_NameField> {
  late final _text = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.name,
      selection: TextSelection(baseOffset: 0, extentOffset: widget.name.length),
    ),
  );
  final _focus = FocusNode();
  String? _problem;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_left);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.removeListener(_left);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  /// Clicked away from: a name that will do is kept, one that will not is
  /// dropped, for there is no field left to say why in.
  void _left() {
    if (_focus.hasFocus) return;
    final name = _text.text.trim();
    widget.onDone(widget.problem(name) == null ? name : null);
  }

  void _enter(String text) {
    final name = text.trim();
    final problem = widget.problem(name);
    if (problem == null) return widget.onDone(name);
    setState(() => _problem = problem);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final edge = OutlineInputBorder(
      borderSide: BorderSide(
        color: _problem == null ? scheme.primary : scheme.error,
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            widget.onDone(null),
      },
      child: Tooltip(
        message: _problem ?? '',
        child: TextField(
          controller: _text,
          focusNode: _focus,
          style: DefaultTextStyle.of(context).style,
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: Space.xs,
              vertical: Space.xs,
            ),
            enabledBorder: edge,
            focusedBorder: edge,
            // Read out, and in the tooltip: a row has no line to say it on.
            semanticCounterText: _problem,
          ),
          onChanged: (_) {
            if (_problem != null) setState(() => _problem = null);
          },
          onEditingComplete: () {},
          onSubmitted: _enter,
        ),
      ),
    );
  }
}
