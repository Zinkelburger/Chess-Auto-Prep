import 'package:flutter/material.dart';

import '../../chess/pgn/game_text.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';

/// What a scoresheet says above its moves, as it is typed: who played, where,
/// when and how it ended.
final class NewGameTags {
  /// [event] is where the last game of the study was played; [now] is the day
  /// the date starts on.
  NewGameTags({String event = '', DateTime? now})
    : event = TextEditingController(text: event),
      date = TextEditingController(text: _written(now ?? DateTime.now()));

  final white = TextEditingController();
  final black = TextEditingController();
  final TextEditingController event;
  final TextEditingController date;
  final round = TextEditingController();

  /// As a PGN has it; `*` for none.
  String result = '*';

  static String _written(DateTime day) => [
    '${day.year}'.padLeft(4, '0'),
    '${day.month}'.padLeft(2, '0'),
    '${day.day}'.padLeft(2, '0'),
  ].join('.');

  static final _date = RegExp(r'^(\d{4})[.\-/](\d{1,2})[.\-/](\d{1,2})$');

  /// The date typed as a PGN has it, `2026.07.03`; empty for none, null for
  /// what is no day.
  String? get day {
    final typed = date.text.trim();
    if (typed.isEmpty) return '';
    final match = _date.firstMatch(typed);
    if (match == null) return null;
    final [year, month, dayOf] = [
      for (var i = 1; i <= 3; i++) int.parse(match.group(i)!),
    ];
    final read = DateTime(year, month, dayOf);
    return read.month == month && read.day == dayOf ? _written(read) : null;
  }

  /// Why no game can be made of this yet, or null.
  String? get problem {
    if (white.text.trim().isEmpty || black.text.trim().isEmpty) {
      return 'Type both players.';
    }
    if (day == null) {
      return 'Write the date as year.month.day, or leave it empty.';
    }
    return null;
  }

  String get name => '${white.text.trim()} – ${black.text.trim()}';

  /// The game's own tags, the event first: a file is cut into games there.
  List<PgnHeader> get tags => [
    PgnTag('Event', event.text.trim().isEmpty ? '?' : event.text.trim()),
    if (day case final day? when day.isNotEmpty) PgnTag('Date', day),
    if (round.text.trim() case final round when round.isNotEmpty)
      PgnTag('Round', round),
    PgnTag('White', white.text.trim()),
    PgnTag('Black', black.text.trim()),
    PgnTag('Result', result),
  ];

  void dispose() {
    for (final field in [white, black, event, date, round]) {
      field.dispose();
    }
  }
}

/// The fields of [game], in the order a scoresheet has them.
class NewGameFields extends StatelessWidget {
  const NewGameFields(this.game, {super.key, required this.onChanged});

  final NewGameTags game;

  /// Something was typed or chosen.
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    Widget field(
      String label,
      TextEditingController controller, {
      bool first = false,
    }) => TextField(
      controller: controller,
      autofocus: first,
      decoration: InputDecoration(labelText: label),
      onChanged: (_) => onChanged(),
    );
    Widget pair(Widget left, Widget right) => Row(
      children: [
        Expanded(child: left),
        const SizedBox(width: Space.s),
        Expanded(child: right),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        pair(
          field('White', game.white, first: true),
          field('Black', game.black),
        ),
        const SizedBox(height: Space.m),
        field('Event', game.event),
        const SizedBox(height: Space.m),
        pair(field('Date', game.date), field('Round', game.round)),
        const SizedBox(height: Space.l),
        Text('Result', style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: Space.xs),
        Segments<String>(
          segments: const [
            ButtonSegment(value: '1-0', label: Text('1-0')),
            ButtonSegment(value: '1/2-1/2', label: Text('½-½')),
            ButtonSegment(value: '0-1', label: Text('0-1')),
            ButtonSegment(value: '*', label: Text('None')),
          ],
          selected: game.result,
          onChanged: (chosen) {
            game.result = chosen;
            onChanged();
          },
        ),
      ],
    );
  }
}
