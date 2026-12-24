import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/attempting.dart';
import '../../ui/choice_field.dart';
import '../../ui/field_row.dart';
import '../../ui/listening_state.dart';
import '../../ui/number_field.dart';
import '../../ui/segments.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import 'lichess_account.dart';
import 'setting_rows.dart';

/// One row: the label, its hint under it when there is one, and the
/// control on the right. The same height whatever the control, so a
/// column of rows reads as a table.
class SettingRowView extends StatelessWidget {
  const SettingRowView({super.key, required this.row});

  final SettingRow row;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final label = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(row.label, style: text.bodyMedium),
        if (row.hint case final hint?) ...[
          const SizedBox(height: Space.xs),
          Text(
            hint,
            style: row.warn
                ? text.labelSmall?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  )
                : text.labelSmall,
          ),
        ],
      ],
    );
    final control = NamedByRow(
      child: Semantics(label: row.label, child: _control(context, row.control)),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: settingRowHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (row.below ||
                constraints.maxWidth <
                    settingInlineWidth *
                        MediaQuery.textScalerOf(context).scale(1)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label,
                  const SizedBox(height: Space.s),
                  control,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: label),
                const SizedBox(width: Space.l),
                control,
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _control(BuildContext context, SettingControl control) =>
      switch (control) {
        ChoiceSetting() => _Choice(control),
        TypedChoiceSetting() => SizedBox(
          width: settingChoiceWidth * textScaleOf(context),
          child: ChoiceField(
            text: control.text,
            options: [for (final (_, label) in control.options) label],
            hint: 'Engine',
            onSubmitted: control.pick,
          ),
        ),
        NumberSetting() => NumberField(
          label: row.label,
          value: control.value,
          min: control.min,
          max: control.max,
          step: control.step,
          unit: control.unit,
          onChanged: control.onChanged,
        ),
        ToggleSetting(:final value, :final onChanged) => Transform.scale(
          scale: 0.75,
          child: Switch(value: value, onChanged: onChanged),
        ),
        SecretSetting() => _Secret(control),
        ActionSetting(:final label, :final run) => _button(label, run),
        ShownSetting(:final text) => Text(text, style: monoText),
        AccountSetting(:final account) => _Account(account),
      };
}

Widget _button(String label, VoidCallback? run) => OutlinedButton(
  onPressed: run,
  style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
  child: Text(label),
);

/// The one button the account needs now: Log in, Cancel (with Copy link
/// when the browser did not open), Log out; a word while Lichess is asked.
class _Account extends StatelessWidget {
  const _Account(this.account);

  final LichessAccountState account;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return switch (account.status) {
      SignedOut() => _button('Log in', () => unawaited(account.logIn())),
      Connecting(:final page, :final browserOpened) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (page != null && !browserOpened) ...[
            _button('Copy link', () {
              unawaited(Clipboard.setData(ClipboardData(text: '$page')));
            }),
            const SizedBox(width: Space.s),
          ],
          _button('Cancel', () => unawaited(account.cancel())),
        ],
      ),
      Checking() => Text('Checking…', style: text.bodySmall),
      SigningOut() => Text('Logging out…', style: text.bodySmall),
      SignedIn() => _button('Log out', () => unawaited(account.logOut())),
    };
  }
}

class _Choice extends StatelessWidget {
  const _Choice(this.setting);

  final ChoiceSetting<Object> setting;

  @override
  Widget build(BuildContext context) => Segments<Object>(
    segments: [
      for (final (value, label) in setting.options)
        ButtonSegment(value: value, label: Text(label)),
    ],
    selected: setting.value,
    onChanged: (chosen) => setting.pick(chosen),
  );
}

/// A token: dots while it is typed, written when the field is left, and a
/// word after it saying whether it was kept.
class _Secret extends StatefulWidget {
  const _Secret(this.setting);

  final SecretSetting setting;

  @override
  State<_Secret> createState() => _SecretState();
}

class _SecretState extends State<_Secret>
    with Attempting<_Secret>, ListeningState<_Secret> {
  final _box = TextEditingController();
  final _focus = FocusNode();
  String _given = '';
  String? _said;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  Listenable listenableOf(_Secret widget) => _focus;

  Future<void> _load() async {
    final value = await widget.setting.load() ?? '';
    if (!mounted) return;
    setState(() {
      _given = value;
      _box.text = value;
    });
  }

  @override
  void dispose() {
    stopListening();
    _focus.dispose();
    _box.dispose();
    super.dispose();
  }

  @override
  void changed() {
    if (!_focus.hasFocus) unawaited(_save(_box.text));
  }

  /// Enter and leaving the field both land here, often for the same
  /// value one after the other; one write goes out.
  Future<void> _save(String value) async {
    if (busy || value.trim() == _given.trim()) return;
    setState(() => _said = null);
    final kept = await attempt(
      'save a secret setting',
      () => widget.setting.save(value),
      failure: 'Not saved',
    );
    if (kept == null) return;
    setState(() {
      if (kept) _given = value;
      _said = kept
          ? (value.trim().isEmpty ? 'Signed out' : 'Saved')
          : 'Not saved';
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: settingSecretWidth * textScaleOf(context),
          child: TextField(
            controller: _box,
            focusNode: _focus,
            obscureText: true,
            style: text.bodyMedium,
            onSubmitted: (value) => unawaited(_save(value)),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: Space.s,
                vertical: Space.xs,
              ),
              border: OutlineInputBorder(),
            ),
          ),
        ),
        if (problem ?? _said case final said?) ...[
          const SizedBox(width: Space.s),
          Text(said, style: text.bodySmall),
        ],
      ],
    );
  }
}
