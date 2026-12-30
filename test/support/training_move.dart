import 'dart:io';

import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/training_records.dart';
import 'package:path/path.dart' as p;

/// Moves the training records naming [from] to [to] by the plan a relocation
/// makes, without the chapter, its journal or its locks: the files then hold
/// what the plan says.
Future<RepointResult> repointed(
  TrainingRecords records,
  DocumentRef from,
  DocumentRef to,
) async {
  final TrainingRepointPlan plan;
  try {
    plan = await records.plan(from, to);
  } on Malformed catch (failure) {
    return failure;
  } on IoFailure catch (failure) {
    return failure;
  }
  final changed = plan.files.where((file) => file.changed);
  if (changed.isEmpty) return const NothingToRepoint();
  for (final file in changed) {
    await File(
      p.join(records.documents.path, file.name),
    ).writeAsString(file.after!);
  }
  return Repointed(plan.rowsChanged);
}
