import 'package:chess_auto_prep/storage/saved_place.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the first game of a file is a place; a negative one is not', () {
    expect(SavedPlace.fromJson({'mode': 'viewer', 'game': 0})?.game, 0);
    expect(SavedPlace.fromJson({'mode': 'viewer', 'game': -1})?.game, isNull);
  });

  test('the player under analysis is kept by id; an empty one is none', () {
    const place = SavedPlace(mode: 'playerAnalysis', player: 'alex');
    expect(SavedPlace.fromJson(place.toJson()), place);
    const looked = SavedPlace(mode: 'builder', board: 'b', passing: true);
    expect(SavedPlace.fromJson(looked.toJson()), looked);
    expect(looked, isNot(const SavedPlace(mode: 'builder', board: 'b')));
    expect(
      SavedPlace.fromJson({'mode': 'playerAnalysis', 'player': ''})?.player,
      isNull,
    );
  });
}
