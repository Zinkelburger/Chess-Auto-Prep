import 'package:chess_auto_prep/ui/searched_scroll.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('what a search finds shows from its start, and clearing it goes '
      'back to where the list was', (tester) async {
    final scroll = SearchedScroll();
    addTearDown(scroll.dispose);
    var words = '';
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            final rows = [
              for (var i = 0; i < 400; i++)
                if ('row $i'.contains(words)) 'row $i',
            ];
            return rows.isEmpty
                ? const SizedBox()
                : ListView.builder(
                    controller: scroll.controller,
                    itemExtent: 30,
                    itemCount: rows.length,
                    itemBuilder: (_, at) => Text(rows[at]),
                  );
          },
        ),
      ),
    );
    Future<void> search(String typed) async {
      rebuild(() => words = typed);
      scroll.searched(typed);
      await tester.pumpAndSettle();
    }

    scroll.controller.jumpTo(9000);
    await tester.pumpAndSettle();
    await search('row');
    expect(find.text('row 0').hitTestable(), findsOneWidget);
    scroll.controller.jumpTo(600);
    // More typed, nothing found, then fewer letters: each from the start.
    await search('row 3');
    expect(find.text('row 3').hitTestable(), findsOneWidget);
    await search('none');
    await search('');
    expect(find.text('row 300').hitTestable(), findsOneWidget);
  });
}
