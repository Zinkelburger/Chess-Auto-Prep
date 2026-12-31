import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../diagnostics/log.dart';
import 'atomic_write.dart';
import 'chapter_files.dart';
import 'file_lock.dart';
import 'recovery_files.dart';
import 'recovery_quarantine.dart';

/// The order a repertoire's chapters are listed in, as the user put them:
/// `.chapter-order.json` in the repertoire's own folder, so it goes where the
/// folder goes.
///
/// It names chapters by their place below the folder and, in a course file,
/// their `[ChapterName]`. A chapter it does not name comes after the ones it
/// does, and a name no chapter has says nothing, so an order that is behind the
/// folder costs a place in the list and never a chapter.
final class ChapterOrder {
  const ChapterOrder(this.names);

  /// The chapters of [folder] in the order [chapters] stand.
  factory ChapterOrder.of(String folder, Iterable<ChapterRef> chapters) =>
      ChapterOrder([for (final ref in chapters) _nameOf(folder, ref)]);

  /// What the file holds; throws a [FormatException] for one that is no
  /// order this build can read.
  factory ChapterOrder.decode(String text) {
    final json = jsonDecode(text);
    if (json is! Map || json['version'] != 1 || json['chapters'] is! List) {
      throw const FormatException('not an order of chapters');
    }
    return ChapterOrder([
      for (final entry in json['chapters'] as List)
        if (entry case {'path': final String path})
          (
            path: path,
            section: switch (entry['section']) {
              final String section => section,
              _ => null,
            },
          ),
    ]);
  }

  static const fileName = '.chapter-order.json';

  final List<({String path, String? section})> names;

  static ({String path, String? section}) _nameOf(
    String folder,
    ChapterRef ref,
  ) => (
    path: p.split(p.relative(ref.path, from: folder)).join('/'),
    section: ref.section,
  );

  String encode() => const JsonEncoder.withIndent('  ').convert({
    'version': 1,
    'chapters': [
      for (final (:path, :section) in names)
        {'path': path, 'section': ?section},
    ],
  });

  /// [listed], the chapters of [folder], in this order; the ones it does not
  /// name follow as they came. A course file named whole stands for each of
  /// its chapters.
  List<ChapterRef> arrange(String folder, List<ChapterRef> listed) {
    final places = {for (final (at, name) in names.indexed) name: at};
    int placeOf(ChapterRef ref) {
      final name = _nameOf(folder, ref);
      return places[name] ??
          places[(path: name.path, section: null)] ??
          names.length;
    }

    final placed = [
      for (final (at, ref) in listed.indexed) (placeOf(ref), at, ref),
    ]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    return [for (final (_, _, ref) in placed) ref];
  }
}

/// The order kept in [folder], or null where there is none or it cannot be
/// read, which is logged: the chapters are then listed by name.
Future<ChapterOrder?> readChapterOrder(Directory folder) async {
  final file = File(p.join(folder.path, ChapterOrder.fileName));
  try {
    if (!await file.exists()) return null;
    return ChapterOrder.decode(await file.readAsString());
  } on Object catch (error) {
    log.w('read ${file.path}', error);
    return null;
  }
}

/// Keeps [order] in [folder], which is there already. A file that could not
/// be read is kept under [support] before it is written over.
Future<void> writeChapterOrder(
  Directory folder,
  ChapterOrder order, {
  required Directory support,
}) => withDirectoryLock(folder, () async {
  final file = File(p.join(folder.path, ChapterOrder.fileName));
  if (await file.exists() && await readChapterOrder(folder) == null) {
    await quarantineCopy(
      support,
      ChapterOrder.fileName,
      await file.readAsBytes(),
      'it is no order of chapters this build can read',
      requiredForWrite: true,
    );
  }
  await discardLeftoverStage(file.path);
  await replaceFile(file.path, utf8.encode(order.encode()));
});
