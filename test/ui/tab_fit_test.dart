// Which tabs a full row shows and how wide: whole while they fit, then the
// others give way, then fewer of them, the chosen one always there.
import 'dart:math';

import 'package:chess_auto_prep/ui/tab_fit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tabs that fit are as wide as their names', () {
    final fit = fitTabs([80, 120], selected: 1, room: 200, more: 40);
    expect(fit.widths, [80, 120]);
  });

  test('the others shrink evenly, the longest first', () {
    final fit = fitTabs(
      [200, 100, 200, 200],
      selected: 3,
      room: 580,
      more: 40,
      least: 100,
    );
    expect(fit.first, 0);
    expect(fit.widths, [140, 100, 140, 200]);
  });

  test('past their least, fewer are shown around the chosen one', () {
    final fit = fitTabs(
      List.filled(8, 200.0),
      selected: 7,
      room: 600,
      more: 40,
      least: 100,
    );
    expect(fit.first, 4);
    expect(fit.widths.last, 200);
    expect(fit.widths, hasLength(4));
    expect(fit.widths.reduce((a, b) => a + b), 560);
  });

  test('names never cut short go whole behind the button', () {
    final fit = fitTabs([100, 80, 80, 60], selected: 0, room: 240, more: 40);
    expect(fit.first, 0);
    expect(fit.widths, [100, 80]);
  });

  test('picking a tab in sight leaves the row where it is', () {
    TabFit at(int selected, int from) => fitTabs(
      List.filled(10, 100.0),
      selected: selected,
      room: 440,
      more: 40,
      from: from,
    );
    final first = at(5, 0).first;
    expect(first, 2);
    for (var i = first; i < first + 4; i++) {
      expect(at(i, first).first, first);
    }
  });

  test('any row: the chosen tab is in it, and nothing spills', () {
    final random = Random(3);
    for (var i = 0; i < 5000; i++) {
      final natural = [
        for (var n = 1 + random.nextInt(12); n > 0; n--)
          40.0 + random.nextInt(180),
      ];
      final selected = random.nextInt(natural.length);
      final room = 60.0 + random.nextInt(1200);
      final least = random.nextBool() ? null : 112.0;
      final fit = fitTabs(
        natural,
        selected: selected,
        room: room,
        more: 44,
        least: least,
        from: random.nextInt(natural.length),
      );
      final end = fit.first + fit.widths.length;
      final why = '$natural $selected $room $least $fit';
      expect(selected, inInclusiveRange(fit.first, end - 1), reason: why);
      final used = fit.widths.fold(0.0, (sum, width) => sum + width);
      final button = fit.widths.length == natural.length ? 0 : 44;
      expect(used + button, lessThanOrEqualTo(room + 0.001), reason: why);
      for (final (at, width) in fit.widths.indexed) {
        expect(width, lessThanOrEqualTo(natural[fit.first + at]), reason: why);
      }
    }
  });
}
