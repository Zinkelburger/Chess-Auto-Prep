import 'dart:io';

import 'package:chess_auto_prep/storage/unreadable.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('a file that opens has none; one that is gone, a folder and a name no '
      'file can have do', () async {
    final folder = Directory.systemTemp.createTempSync('unreadable-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File(p.join(folder.path, 'a.pgn'))..writeAsStringSync('*');
    expect(await whyUnreadable(file.path), isNull);
    expect(await whyUnreadable(p.join(folder.path, 'b.pgn')), isNotNull);
    expect(await whyUnreadable(folder.path), isNotNull);
    expect(await whyUnreadable('a\u0000b.pgn'), isNotNull);
  });
}
