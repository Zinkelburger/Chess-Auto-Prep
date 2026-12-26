import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/game_filter.dart';
import '../../ui/app_icons.dart';
import '../../ui/listening_state.dart';
import '../../ui/search_field.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import '../../workspace/explorer/filter_rules.dart';
import 'database_library.dart';

/// [rules] with the player box's rule at their head, blank where nobody is
/// named. The box is always the first rule, so that a rule on a player
/// written in a row of its own never moves into it while it is typed.
GameFilter _withPlayer(GameFilter rules) => switch (rules.rules) {
  [HeaderRule(field: playerField, rule: FilterRule.contains), ...] => rules,
  final others => rules.copyWith(rules: [const HeaderRule(), ...others]),
};

/// Who the games are searched for; empty when nobody is named.
String searchedPlayer(DatabaseLibrary library) =>
    _withPlayer(library.filter.rules).rules.first.value;

/// How many rules besides the player narrow the games or order them.
int _filters(DatabaseLibrary library) =>
    _withPlayer(
      library.filter.rules,
    ).rules.skip(1).where((rule) => !rule.isBlank).length +
    (library.filter.strongestFirst ? 1 : 0);

/// The box the games of a player are found with, and the button that opens
/// the rest of the rules ([SearchRules]).
class PlayerSearch extends StatefulWidget {
  const PlayerSearch({
    super.key,
    required this.library,
    required this.open,
    required this.onOpen,
  });

  final DatabaseLibrary library;

  /// Whether the rules are open.
  final bool open;
  final VoidCallback onOpen;

  @override
  State<PlayerSearch> createState() => _PlayerSearchState();
}

class _PlayerSearchState extends State<PlayerSearch>
    with ListeningState<PlayerSearch> {
  late final _name = TextEditingController(
    text: searchedPlayer(widget.library),
  );

  @override
  Listenable listenableOf(PlayerSearch widget) => widget.library;

  /// The box says who is searched for, whoever changed it: an import and the
  /// explorer put rules of their own in place. Typing is told at once, so
  /// the two never differ under the caret.
  @override
  void changed() {
    final searched = searchedPlayer(widget.library);
    if (_name.text != searched) _name.text = searched;
  }

  void _typed(String name) {
    final rules = _withPlayer(widget.library.filter.rules);
    widget.library.editRules(
      rules.copyWith(
        rules: [
          HeaderRule(value: name),
          ...rules.rules.skip(1),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filters = _filters(widget.library);
    return Row(
      children: [
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: databasePlayerWidth),
            child: SearchField(
              controller: _name,
              label: 'Player',
              hint:
                  'Games of a player with either colour, by surname. '
                  'Write ; between several.',
              onChanged: _typed,
            ),
          ),
        ),
        const SizedBox(width: Space.s),
        TextButton.icon(
          icon: Icon(
            widget.open ? AppIcons.expanded : AppIcons.filter,
            size: IconSize.action,
          ),
          onPressed: widget.onOpen,
          label: Text(filters == 0 ? 'Filters' : 'Filters ($filters)'),
        ),
      ],
    );
  }
}

/// Every rule but the player's, and the order of the list.
class SearchRules extends StatelessWidget {
  const SearchRules({super.key, required this.library});
  final DatabaseLibrary library;

  /// The headers the database does not keep.
  static const _unkept = {'Opening'};

  @override
  Widget build(BuildContext context) {
    final filter = library.filter;
    return FilterRules(
      filter: _withPlayer(filter.rules),
      held: 1,
      blank: const HeaderRule(field: 'Date', rule: FilterRule.atLeast),
      fields: [
        for (final MapEntry(:key, :value) in filterFields.entries)
          if (!_unkept.contains(key)) value,
      ],
      valuesOf: (_) => const [],
      onEdit: library.editRules,
      onApply: (rules) => unawaited(library.applyRules(rules)),
      between: [
        ToggleChip(
          label: 'Strongest first',
          selected: filter.strongestFirst,
          onSelected: (value) => unawaited(
            library.search(filter.copyWith(strongestFirst: value, offset: 0)),
          ),
        ),
      ],
    );
  }
}
