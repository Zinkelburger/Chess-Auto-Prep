import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_icons.dart';
import 'listening_state.dart';
import 'text_scale.dart';
import 'theme.dart';

/// A number typed into a box, or stepped with − and +. Enter or leaving
/// the box takes what was typed, kept inside the row's range.
class NumberField extends StatefulWidget {
  const NumberField({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.step = 1,
    this.unit,
  });

  final String label;

  final int value;
  final int min;
  final int max;
  final int step;

  /// Written in the box after the number: `256 MB`.
  final String? unit;
  final ValueChanged<int> onChanged;

  @override
  State<NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<NumberField>
    with ListeningState<NumberField> {
  late final _box = TextEditingController(text: '${widget.value}');
  final _focus = FocusNode();

  @override
  Listenable listenableOf(NumberField widget) => _focus;

  @override
  void didUpdateWidget(NumberField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !_focus.hasFocus) {
      _box.text = '${widget.value}';
    }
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
    if (!_focus.hasFocus) _typed(_box.text);
  }

  void _typed(String text) {
    if (!mounted) return;
    final typed = int.tryParse(text.trim());
    final next = (typed ?? widget.value).clamp(widget.min, widget.max);
    _box.text = '$next';
    if (next != widget.value) widget.onChanged(next);
  }

  void _step(int by) {
    if (!mounted) return;
    final next = (widget.value + by).clamp(widget.min, widget.max);
    if (next != widget.value) widget.onChanged(next);
  }

  /// Wide enough for the largest number the box takes, with its unit, at
  /// the player's text size: a number is never cut.
  double _boxWidth(BuildContext context) {
    final characters = ['${widget.max}', ?widget.unit].join(' ').length;
    return max(
          settingNumberWidth,
          characters * monoCharacterWidth + 2 * Space.s,
        ) *
        textScaleOf(context);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(AppIcons.decrease, size: IconSize.menu),
          tooltip: 'Decrease ${widget.label}',
          onPressed: widget.value > widget.min
              ? () => _step(-widget.step)
              : null,
          visualDensity: VisualDensity.compact,
        ),
        SizedBox(
          width: _boxWidth(context),
          child: Semantics(
            label: widget.label,
            child: TextField(
              controller: _box,
              focusNode: _focus,
              textAlign: TextAlign.center,
              style: monoText.copyWith(color: text.bodyMedium?.color),
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onSubmitted: _typed,
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: Space.xs,
                  vertical: Space.xs,
                ),
                border: const OutlineInputBorder(),
                suffixText: widget.unit,
                suffixStyle: monoText.copyWith(color: text.bodySmall?.color),
              ),
            ),
          ),
        ),
        IconButton(
          icon: const Icon(AppIcons.increase, size: IconSize.menu),
          tooltip: 'Increase ${widget.label}',
          onPressed: widget.value < widget.max
              ? () => _step(widget.step)
              : null,
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }
}
