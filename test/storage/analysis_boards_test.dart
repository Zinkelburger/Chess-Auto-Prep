import 'dart:io';

import 'package:chess_auto_prep/storage/analysis_boards.dart';
import 'package:chess_auto_prep/storage/recovery_quarantine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory support;
  setUp(() => support = Directory.systemTemp.createTempSync('boards'));
  tearDown(() => support.deleteSync(recursive: true));

  SavedBoard board(String id, {String text = '1. f4 {bird} *\n'}) => SavedBoard(
    id: id,
    name: 'Analysis 2',
    text: text,
    cursor: const [0, 1],
    black: true,
    asked: true,
  );

  File fileOf(String id) =>
      File(p.join(support.path, AnalysisBoardFiles.folder, '$id.json'));

  List<File> quarantined() {
    final folder = Directory(p.join(support.path, quarantineFolder));
    return folder.existsSync()
        ? folder.listSync(recursive: true).whereType<File>().toList()
        : const [];
  }

  test('a board comes back as it was, small or large', () async {
    expect(await AnalysisBoardFiles(support).all(), isEmpty);
    final long = '1. e4 {${'x' * 100 * 1024}} *\n';
    await AnalysisBoardFiles(support).keep(board('1-a'));
    await AnalysisBoardFiles(support).keep(board('2-b', text: long));
    final [first, second] = await AnalysisBoardFiles(support).all();
    expect((first.id, first.name), ('1-a', 'Analysis 2'));
    expect(first.text, '1. f4 {bird} *\n');
    expect(first.cursor, [0, 1]);
    expect((first.black, first.asked), (true, true));
    expect(second.text, long);
  });

  test('one kept again is replaced, one dropped is gone', () async {
    final boards = AnalysisBoardFiles(support);
    await boards.drop('1-a');
    await boards.keep(board('1-a'));
    await boards.keep(board('1-a', text: '1. d4 *\n'));
    expect((await boards.all()).single.text, '1. d4 *\n');
    await boards.drop('1-a');
    expect(await boards.all(), isEmpty);
  });

  test('a record that is no board is set aside, whole, and costs the others '
      'nothing', () async {
    final boards = AnalysisBoardFiles(support);
    for (final id in ['1-a', '2-b', '3-c', '4-d']) {
      await boards.keep(board(id));
    }
    fileOf('1-a').writeAsBytesSync([0xff, 0xfe, 0x41]);
    fileOf('2-b').writeAsStringSync('{"version":9}');
    fileOf('4-d').writeAsStringSync(
      fileOf('4-d').readAsStringSync().replaceFirst('4-d', '../4-d'),
    );
    expect((await boards.all()).map((board) => board.id), ['3-c']);
    expect(quarantined(), hasLength(3));
  });

  test('one that cannot be read just now stays where it is', () async {
    final boards = AnalysisBoardFiles(support);
    await boards.keep(board('1-a'));
    final path = fileOf('1-a').path;
    await Process.run('chmod', ['000', path]);
    addTearDown(() => Process.run('chmod', ['600', path]));
    expect(await boards.all(), isEmpty);
    expect(quarantined(), isEmpty);
    await Process.run('chmod', ['600', path]);
    expect(await boards.all(), hasLength(1));
  }, skip: Platform.isWindows ? 'chmod is POSIX' : false);
}
