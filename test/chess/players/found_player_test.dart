// Who US Chess and FIDE have for a typed name: a person in both once, the
// closest and strongest first, and names as they are written elsewhere.
import 'package:chess_auto_prep/chess/players/found_player.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a register’s name is turned round and put in small letters', () {
    const names = {
      'HIKARU NAKAMURA': 'Hikaru Nakamura',
      'Nakamura, Hikaru': 'Hikaru Nakamura',
      'Nakamura da Silva,Rafael': 'Rafael Nakamura da Silva',
      'Erigaisi Arjun': 'Erigaisi Arjun',
      "JOHN A  O'BRIEN Jr.": "John A O'Brien Jr.",
      'IO NAKAMURA-DANGERFIELD': 'Io Nakamura-Dangerfield',
      'IAN MCDONALD III': 'Ian McDonald III',
      'JOHN (JACK) ÖSTLUND': 'John (Jack) Östlund',
      'Carissa Yip': 'Carissa Yip',
      'magnus Paul carlsen': 'Magnus Paul Carlsen',
      'Jorden van Foreest': 'Jorden van Foreest',
    };
    for (final MapEntry(:key, :value) in names.entries) {
      expect(registerName(key), value);
    }
  });

  test('one person in both registers is one row, under FIDE’s name and with '
      'the US Chess rating', () {
    final found = joinFound(
      'alice lee',
      const [
        FoundPlayer(
          name: 'Alice Teresa Lee',
          title: 'IM',
          usChessRating: 2565,
          usChessId: '16059648',
          fideId: 30941822,
          place: 'MN',
        ),
        FoundPlayer(name: 'Alice Lee', usChessId: '15027353', place: 'CA'),
      ],
      const [
        FoundPlayer(
          name: 'Alice Lee',
          title: 'IM',
          fideRating: 2400,
          fideId: 30941822,
          place: 'USA',
        ),
      ],
    );
    expect(found, hasLength(2));
    expect(found.first.name, 'Alice Lee');
    expect(found.first.rating, 2565);
    expect(found.first.title, 'IM');
    expect(found.first.facts, 'US Chess 16059648 · FIDE 30941822 · MN');
    expect(found.last.facts, 'US Chess 15027353 · CA');
    expect(found.last.rating, isNull);
  });

  test('those the words fit come first, the strongest first, and the rest '
      'only where nobody fits', () {
    const nakamura = FoundPlayer(
      name: 'Hikaru Nakamura',
      fideRating: 2792,
      fideId: 2016192,
    );
    const oka = FoundPlayer(
      name: 'Hikaru Oka',
      fideRating: 2421,
      fideId: 3227367,
    );
    const asuka = FoundPlayer(name: 'Asuka Nakamura', usChessRating: 2151);
    const nakam = FoundPlayer(name: 'Jo Nakam', usChessRating: 900);
    List<String> names(String typed) => [
      for (final player in joinFound(
        typed,
        const [asuka, nakam],
        const [oka, nakamura],
      ))
        player.name,
    ];
    expect(names('nakamura, hik'), ['Hikaru Nakamura']);
    expect(names('nakam'), ['Jo Nakam', 'Hikaru Nakamura', 'Asuka Nakamura']);
    expect(names('nakamrua'), [
      'Hikaru Nakamura',
      'Hikaru Oka',
      'Asuka Nakamura',
      'Jo Nakam',
    ]);
  });
}
