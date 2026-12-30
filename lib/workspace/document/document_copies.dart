import 'package:path/path.dart' as p;

import '../../chess/pgn/chapter.dart';
import '../../storage/document_ref.dart';
import '../../storage/pending_writes.dart';
import '../../storage/pgn_document_store.dart' as store;
import '../../ui/file_names.dart';
import 'session_results.dart';

/// Writes a document's words into new files beside it: Save a copy, and the
/// unsaved edits a crash left behind. A copy never touches the document or
/// its save state.
final class DocumentCopies {
  DocumentCopies(this._store, {this.pendingWrites});

  final store.PgnDocumentStore _store;
  final PendingWrites? pendingWrites;

  /// Copies accepted and not known to be written, by where they were made,
  /// where they go and what they hold: asking for the same one again retries
  /// it rather than starting another.
  final _unsettled =
      <
        (DocumentRef, DocumentRef, String),
        PendingObligation<store.CreateResult>
      >{};

  /// Writes [chapter] into a new file next to [beside], or in the folder
  /// [into] when given, under [name].
  ///
  /// This is the one way out of a document that can take no more words — a
  /// save the store stopped, a file this app may not write, a conflict the
  /// user does not want to lose their draft to. It replaces nothing: the
  /// name being taken is a result, never permission to overwrite.
  ///
  /// [name] is what the user typed, and a chapter's own name suggests it, so
  /// it can hold anything: what a file cannot be called is replaced
  /// ([importedName]), and the copy is always one file, never a folder of
  /// its own. The answer names the file written.
  Future<CopyResult> write(
    Chapter chapter, {
    required DocumentRef beside,
    required String name,
    String? into,
  }) async {
    final base = p.extension(name) == '.pgn' ? p.withoutExtension(name) : name;
    final original = p.basenameWithoutExtension(beside.path);
    final file = '${importedName(base, fallback: '$original copy')}.pgn';
    final target = DocumentRef(p.join(into ?? p.dirname(beside.path), file));
    final text = writeChapter(chapter);
    final pending = pendingWrites;
    final store.CreateResult result;
    if (pending == null) {
      result = await _store.create(target, text);
    } else {
      // The name has been accepted: this publication now outlives its dialog
      // or navigation request. A name dialog still awaiting input registers
      // nothing. Only retrying this exact source snapshot and destination
      // may clear its failed outcome; an unrelated successful copy may not.
      final key = (beside, target, text);
      final operation = _unsettled.putIfAbsent(key, () {
        var uncertain = false;
        return pending.accept(
          resource: this,
          label: 'Copy $file',
          work: () async {
            try {
              final result = await _store.create(target, text);
              if (result is store.IoFailure) uncertain = true;
              return result;
            } on Object {
              uncertain = true;
              rethrow;
            }
          },
          problem: (value) => switch (value) {
            store.Created() => null,
            // A first collision confirms that this command wrote nothing.
            // After an uncertain result, existence cannot prove our copy won.
            store.Collision() when !uncertain => null,
            store.Collision() =>
              'A file named $file already exists; the copy was not confirmed.',
            store.IoFailure(:final detail) => detail,
          },
        );
      });
      result = await operation.run();
      if (operation.committed) _unsettled.remove(key);
    }
    return switch (result) {
      store.Created() => CopySaved(
        file,
        of: (beside: beside, chapter: chapter),
      ),
      store.Collision() => const CopyNameTaken(),
      store.IoFailure(:final detail) => CopyFailed(detail),
    };
  }
}
