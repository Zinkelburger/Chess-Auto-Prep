import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/storage/backups.dart';
import 'package:chess_auto_prep/storage/version_age.dart';
import 'package:path/path.dart' as p;

/// Makes the versions listed in [folder] older by [by] of running time, as if
/// the newest had been kept that much later.
Future<void> letVersionsAge(Directory folder, Duration by) async {
  final file = File(p.join(folder.path, 'index.json'));
  final json = jsonDecode(await file.readAsString()) as Map<String, Object?>;
  final raw = (json['versions']! as List).cast<Map<String, Object?>>();
  final versions = aged([for (final v in raw) BackupVersion.fromJson(v)]);
  final newest = versions.removeLast();
  versions.add(
    newest.withAge(
      VersionAge(
        at: newest.age!.at.add(by),
        worked: newest.age!.worked + by,
        stretch: newest.age!.stretch,
        run: newest.age!.run,
        ran: newest.age!.ran,
      ),
    ),
  );
  json['versions'] = [
    for (final (at, entry) in raw.indexed)
      {...entry, 'age': versions[at].age!.toJson()},
  ];
  await file.writeAsString(jsonEncode(json));
}
