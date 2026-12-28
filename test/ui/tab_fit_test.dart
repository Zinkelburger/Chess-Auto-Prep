// How wide each tab of a row is: whole while they fit, then all cut to one
// most, and never under the least.
import 'package:chess_auto_prep/ui/tab_fit.dart';
import 'package:flutter_test/flutter_test.dart';

double sum(List<double> widths) => widths.fold(0, (a, b) => a + b);

void main() {
  test('all of them whole while they fit', () {
    expect(fitTabs([80, 120], room: 200, least: 60), [80, 120]);
  });

  test('the long ones give way first, and evenly', () {
    expect(fitTabs([60, 200, 180], room: 300, least: 100), [60, 120, 120]);
  });

  test('cut to whole pixels, within the room', () {
    final widths = fitTabs([150, 150, 150], room: 400, least: 100);
    expect(widths, [133, 133, 133]);
    expect(sum(widths), lessThanOrEqualTo(400));
  });

  test('none goes under the least, though they are then too many', () {
    final widths = fitTabs([60, 200, 180], room: 200, least: 112);
    expect(widths, [60, 112, 112]);
    expect(sum(widths), greaterThan(200));
  });

  test('with no least none is cut', () {
    expect(fitTabs([90, 90], room: 100), [90, 90]);
  });

  test('no tabs and no room are nothing to fit', () {
    expect(fitTabs([], room: 0, least: 10), isEmpty);
    expect(fitTabs([50], room: 0, least: 10), [10]);
  });
}
