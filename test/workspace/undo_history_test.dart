import 'dart:convert';

import 'package:chess_auto_prep/storage/compound_commit.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/document/undo_history.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

Receipt _receipt(int n, {String? before}) => Receipt(
  committed: Revision('r$n'),
  before: before ?? 'text $n',
  // Not the save below it, so no undo repoints that one.
  beforeRevision: Revision('elsewhere $n'),
);

/// The saves [history] can still take back, the newest first.
List<String> _kept(UndoHistory history) {
  final kept = <String>[];
  for (var newest = history.newest; newest != null; newest = history.newest) {
    kept.add(newest.receipt.committed.contentHash);
    history.tookBack(newest.receipt, _receipt(999));
  }
  return kept;
}

void main() {
  test('undo takes back the last hundred saves; the oldest go first', () {
    final history = UndoHistory();
    for (var n = 0; n <= 100; n++) {
      history.keep(_receipt(n), const WholeDocument());
    }
    final kept = _kept(history);
    expect(kept, hasLength(100));
    expect(kept.last, 'r1');
  });

  test('it reaches the version each save replaced, in both files of an edit '
      'of two', () {
    final history = UndoHistory()
      ..keep(_receipt(1), const WholeDocument())
      ..keep(
        Receipt(
          committed: const Revision('r2'),
          before: 'text 2',
          beforeRevision: const Revision('first'),
          compound: CompoundCommit.pair(
            id: 'move',
            primary: const CompoundDocument(
              path: 'a.pgn',
              before: 'text 2',
              after: 'after 2',
            ),
            secondary: const CompoundDocument(
              path: 'b.pgn',
              before: 'other',
              after: 'after',
            ),
          ),
        ),
        const WholeDocument(),
      );
    expect(history.reach, {
      'elsewhere 1',
      'first',
      sha256.convert(utf8.encode('other')).toString(),
    });
    history.tookBack(history.newest!.receipt, _receipt(3));
    expect(history.reach, {'elsewhere 1', 'elsewhere 3'});
    history.clear();
    expect(history.reach, isEmpty);
  });

  test('a large file keeps as many as fit in the room for them, and never '
      'fewer than twenty', () {
    // Each save keeps the whole text it replaced.
    int keptOf(int length) {
      final history = UndoHistory();
      final text = 'x' * length;
      for (var n = 0; n < 150; n++) {
        history.keep(_receipt(n, before: text), const WholeDocument());
      }
      return _kept(history).length;
    }

    expect(keptOf(500 * 1000), 100);
    expect(keptOf(1000 * 1000), 50);
    expect(keptOf(5000 * 1000), 20);
  });
}
