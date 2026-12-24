// The tabs of the last run come back at launch, in their order, and only the
// file last on the board is read.
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/saved_place.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';
import '../support/viewer_fixture.dart';
import '../support/window_fixture.dart';

void main() {
  final three = collectionRef('three');
  final kidTab = SavedPlace(mode: Mode.repertoires.name, path: kidMain.path);
  final benkoTab = SavedPlace(
    mode: Mode.repertoires.name,
    path: benkoMain.path,
  );
  final threeTab = SavedPlace(
    mode: Mode.pgnViewer.name,
    path: three.path,
    game: 1,
  );

  /// A launch after a run left with [settings]; [disk] changes what is on
  /// the disk by then.
  Future<WindowFixture> launch(
    Settings settings, {
    void Function(WindowFixture)? disk,
  }) async {
    final w = WindowFixture(settings: SettingsStore(initial: settings));
    addTearDown(w.dispose);
    w.store.documents[three] = Opened(
      threeGameFile,
      scriptedRevision(threeGameFile),
    );
    disk?.call(w);
    await w.parts.start();
    await w.parts.resumed;
    await pumpEventQueue();
    return w;
  }

  List<String> titles(WindowFixture w) {
    final tabs = w.requests.documents.tabs;
    return [for (final id in tabs.open) tabs.tabOf(id).title];
  }

  test('they come back in order, read when picked', () async {
    final w = await launch(
      Settings(openTabs: [kidTab, benkoTab, threeTab], lastPlace: benkoTab),
    );
    expect(titles(w), ['KID · Main', 'benko · Main', 'Viewer · three']);
    expect(w.session.source, benkoMain);
    // KID is read all the same, as a chapter of the book in use.
    expect(w.store.opened, isNot(contains(three)));

    await w.requests.documents.select(three);
    expect(w.requests.mode, Mode.pgnViewer);
    expect(w.session.source, three);
    expect(w.session.game, 1);
    expect(titles(w), ['KID · Main', 'benko · Main', 'Viewer · three']);
  });

  test('a chapter for Black comes up from the black side', () async {
    final w = await launch(
      Settings(openTabs: [kidTab, benkoTab], lastPlace: benkoTab),
    );
    await w.requests.documents.select(kidMain);
    expect(w.session.orientation, Side.black);
  });

  test('a file gone or unreadable since is left out, with nothing said, and '
      'is not kept', () async {
    final w = await launch(
      Settings(openTabs: [kidTab, threeTab, benkoTab], lastPlace: benkoTab),
      disk: (w) => w.store.documents
        ..remove(three)
        ..[kidMain] = const Unreadable('no permission'),
    );
    expect(titles(w), ['benko · Main']);
    expect(w.requests.status, isNull);
    expect(w.settings.value.openTabs, [benkoTab]);
  });

  test('the file last on the board gone, the empty board is up', () async {
    final w = await launch(
      Settings(openTabs: [kidTab, benkoTab], lastPlace: benkoTab),
      disk: (w) => w.store.documents.remove(benkoMain),
    );
    expect(titles(w), ['KID · Main', 'Repertoires · Analysis']);
    expect(w.session.isScratch, isTrue);
    expect(w.requests.status, isNull);
  });

  test('left on an analysis board, it opens on an empty one', () async {
    final w = await launch(
      Settings(
        openTabs: [threeTab],
        lastPlace: SavedPlace(mode: Mode.pgnViewer.name),
      ),
    );
    expect(w.requests.mode, Mode.pgnViewer);
    expect(w.session.isScratch, isTrue);
    expect(titles(w), ['Viewer · three', 'Viewer · Analysis']);
  });

  test('going to a mode brings up its tab of the last run', () async {
    final w = await launch(
      Settings(openTabs: [threeTab, benkoTab], lastPlace: benkoTab),
    );
    w.requests.switchTo(Mode.pgnViewer);
    await pumpEventQueue();
    expect(w.session.source, three);
  });

  test('tabs opened, moved and closed are kept for the next launch', () async {
    final w = await launch(const Settings());
    await w.requests.open(kidMain);
    await w.requests.openFile(three, game: 1);
    await pumpEventQueue();
    expect(w.settings.value.openTabs, [kidTab, threeTab]);
    w.requests.documents.tabs.move(three, before: kidMain);
    expect(w.settings.value.openTabs, [threeTab, kidTab]);
    await w.requests.documents.close(kidMain);
    expect(w.settings.value.openTabs, [threeTab]);
  });
}
