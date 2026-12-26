import 'package:flutter/material.dart';

import '../../chess/game_filter.dart';
import '../../ui/app_icons.dart';
import '../../ui/choice_field.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';

/// A game filter's rules, as the PGN Viewer's Filter tab and the Databases
/// page both show them: one Field / Rule / Value row per rule starting with
/// a blank one, `Add rule`, whatever [between] adds, and `All` / `Any` once
/// there are two.
///
/// Typing a value is [onEdit], which the owner applies once it rests;
/// adding and removing a rule and turning all to any are [onApply], which
/// apply at once.
///
/// The first [held] rules have a control of their own elsewhere on the page:
/// they get no row here, and keep their places in what is handed on.
class FilterRules extends StatelessWidget {
  const FilterRules({
    super.key,
    required this.filter,
    required this.fields,
    required this.valuesOf,
    required this.onEdit,
    required this.onApply,
    this.between = const [],
    this.held = 0,
    this.blank = const HeaderRule(),
  });

  final GameFilter filter;
  final int held;

  /// The rule a new row starts as.
  final HeaderRule blank;

  /// What the field box offers, as people call each ([fieldLabel]).
  final List<String> fields;

  /// The values the games hold for a field, where they are known; a field
  /// with a fixed list ([fixedValuesOf]) never asks.
  final List<String> Function(String field) valuesOf;
  final ValueChanged<GameFilter> onEdit;
  final ValueChanged<GameFilter> onApply;
  final List<Widget> between;

  @override
  Widget build(BuildContext context) {
    assert(filter.rules.length >= held, 'the held rules are always there');
    final rules = filter.rules.length > held
        ? filter.rules
        : [...filter.rules, blank];
    final asked = rules.skip(held).length;
    final elsewhere = rules.take(held).any((rule) => !rule.isBlank);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, rule) in rules.indexed.skip(held))
          _RuleRow(
            key: ValueKey(index),
            rule: rule,
            fields: fields,
            values: fixedValuesOf(rule.field) ?? valuesOf(rule.field),
            onChanged: (changed) =>
                onEdit(filter.copyWith(rules: [...rules]..[index] = changed)),
            onRemove: () =>
                onApply(filter.copyWith(rules: [...rules]..removeAt(index))),
          ),
        const SizedBox(height: Space.s),
        Wrap(
          spacing: Space.s,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              onPressed: () =>
                  onApply(filter.copyWith(rules: [...rules, blank])),
              icon: const Icon(AppIcons.add, size: IconSize.action),
              label: const Text('Add rule'),
            ),
            ...between,
            if (asked > 1 || elsewhere)
              Segments<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('All')),
                  ButtonSegment(value: true, label: Text('Any')),
                ],
                selected: filter.any,
                onChanged: (any) => onApply(filter.copyWith(any: any)),
              ),
          ],
        ),
      ],
    );
  }
}

/// One rule: its field, how it compares and the value on one line when the
/// pane has room for the three, else the value under the other two; and a
/// button that removes it.
class _RuleRow extends StatefulWidget {
  const _RuleRow({
    super.key,
    required this.rule,
    required this.fields,
    required this.values,
    required this.onChanged,
    required this.onRemove,
  });

  final HeaderRule rule;
  final List<String> fields;
  final List<String> values;
  final ValueChanged<HeaderRule> onChanged;
  final VoidCallback onRemove;

  @override
  State<_RuleRow> createState() => _RuleRowState();
}

class _RuleRowState extends State<_RuleRow> {
  /// Keeps the value box, with its focus and what is being typed, when the
  /// row lays out another way or the field gains or loses its hover help.
  final _valueBox = GlobalKey();

  /// Another field keeps the rule when it still says something and the row
  /// already holds a value; a row being set up takes the field's own.
  void _field(String typed) {
    final rule = widget.rule;
    final field = _fieldNamed(typed);
    if (field == rule.field) return;
    final keep = !rule.isBlank && rulesOf(field).contains(rule.rule);
    widget.onChanged(
      rule.copyWith(field: field, rule: keep ? null : defaultRuleOf(field)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rule = widget.rule;
    final field = ChoiceField(
      text: fieldLabel(rule.field),
      options: widget.fields,
      hint: 'Field',
      onChanged: _field,
    );
    final how = ChoiceField(
      text: rule.rule.label,
      options: [for (final r in rulesOf(rule.field)) r.label],
      hint: 'Rule',
      onChanged: (typed) {
        if (_ruleNamed(typed) case final named?) {
          widget.onChanged(rule.copyWith(rule: named));
        }
      },
    );
    final box = ChoiceField(
      key: _valueBox,
      text: rule.value,
      options: widget.values,
      hint: 'Value',
      onChanged: (typed) => widget.onChanged(rule.copyWith(value: typed)),
    );
    final help = valueHelpOf(rule.field);
    final value = help == null ? box : Tooltip(message: help, child: box);
    final remove = ToolButton(
      icon: AppIcons.remove,
      tooltip: 'Remove this rule',
      size: IconSize.menu,
      onPressed: widget.onRemove,
    );
    return LayoutBuilder(
      builder: (context, constraints) => Padding(
        padding: const EdgeInsets.only(top: Space.s),
        child: constraints.maxWidth >= filterRowWidth
            ? Row(
                spacing: Space.xs,
                children: [
                  SizedBox(width: filterFieldWidth, child: field),
                  SizedBox(width: filterRuleWidth, child: how),
                  Expanded(child: value),
                  remove,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.xs,
                children: [
                  Row(
                    spacing: Space.xs,
                    children: [
                      Expanded(child: field),
                      SizedBox(width: filterRuleWidth, child: how),
                      remove,
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(
                      right: IconSize.action + Space.m,
                    ),
                    child: value,
                  ),
                ],
              ),
      ),
    );
  }
}

/// The header [typed] names: a usual field by what people call it, else
/// the header as typed.
String _fieldNamed(String typed) {
  final wanted = typed.trim().toLowerCase();
  for (final MapEntry(:key, :value) in filterFields.entries) {
    if (value.toLowerCase() == wanted || key.toLowerCase() == wanted) {
      return key;
    }
  }
  return typed.trim();
}

/// The rule [typed] names, by its label, its name or `>=` / `<=`; null
/// while it names none.
FilterRule? _ruleNamed(String typed) {
  final wanted = typed.trim().toLowerCase();
  for (final rule in FilterRule.values) {
    if (rule.label == wanted || rule.name.toLowerCase() == wanted) return rule;
  }
  return switch (wanted) {
    '>=' || 'at least' => FilterRule.atLeast,
    '<=' || 'at most' => FilterRule.atMost,
    _ => null,
  };
}
