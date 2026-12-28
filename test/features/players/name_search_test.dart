// The search behind the Name box: asked once the typing rests, from three
// letters or six digits, the overtaken answers dropped, and nobody found
// told from nobody reached.
import 'dart:async';

import 'package:chess_auto_prep/chess/players/found_player.dart';
import 'package:chess_auto_prep/features/players/name_search.dart';
import 'package:flutter_test/flutter_test.dart';

PlayersFound _found(List<String> names, {List<String> unreached = const []}) =>
    (
      players: [for (final name in names) FoundPlayer(name: name)],
      unreached: unreached,
    );

void main() {
  late Map<String, StreamController<PlayersFound>> asked;
  late NameSearch search;

  setUp(() {
    asked = {};
    search = NameSearch(
      (typed) => (asked[typed] = StreamController<PlayersFound>()).stream,
    );
  });
  tearDown(() => search.dispose());

  List<String> names() => [for (final p in search.players) p.name];
  const rest = Duration(milliseconds: 400);

  testWidgets('asks once, when the typing rests, and only for enough', (
    tester,
  ) async {
    for (final typed in ['Hi', ' Hi ', '12641', '']) {
      search.typed(typed);
      await tester.pump(rest);
    }
    expect(asked, isEmpty);
    for (final typed in ['Hik', 'Hika', 'Hikar']) {
      search.typed(typed);
      await tester.pump(rest ~/ 2);
    }
    await tester.pump(rest);
    search.typed('126412');
    await tester.pump(rest);
    expect(asked.keys, ['Hikar', '126412']);
  });

  testWidgets('drops an answer overtaken by what was typed after', (
    tester,
  ) async {
    search.typed('Ann');
    await tester.pump(rest);
    search.typed('Bea');
    asked['Ann']!.add(_found(['Ann Arbor']));
    await tester.pump();
    expect(names(), isEmpty);
    await tester.pump(rest);
    asked['Bea']!.add(_found(['Bea Lu']));
    await tester.pump();
    expect(names(), ['Bea Lu']);
    asked['Bea']!.add(_found(['Bea Lu', 'Beatrix Kim']));
    await tester.pump();
    expect(names(), hasLength(2));
    // Those that still fit stay while the longer name is asked for.
    search.typed('Beat');
    expect(names(), ['Beatrix Kim']);
    search.clear();
    expect(names(), isEmpty);
  });

  testWidgets('says why there is nobody', (tester) async {
    Future<String?> after(PlayersFound found) async {
      search.typed('Zed');
      expect(search.message, isNull);
      await tester.pump(rest);
      asked['Zed']!.add(found);
      await tester.pump();
      return search.message;
    }

    expect(await after(_found([])), 'Nobody found at US Chess or FIDE.');
    expect(
      await after(_found([], unreached: ['FIDE'])),
      'FIDE could not be reached.',
    );
    expect(
      await after(_found([], unreached: ['US Chess', 'FIDE'])),
      'US Chess and FIDE could not be reached.',
    );
    expect(await after(_found(['Zed'], unreached: ['FIDE'])), isNull);
  });

  testWidgets('with nowhere to ask, finds nobody and says nothing', (
    tester,
  ) async {
    final nowhere = NameSearch(null)..typed('Hikaru');
    addTearDown(nowhere.dispose);
    await tester.pump(rest);
    expect(nowhere.players, isEmpty);
    expect(nowhere.message, isNull);
  });
}
