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

  test('saves of a large file hold one whole text between them, and each '
      'gives back its own', () {
    const games = 100 * 1000;
    // Every save replaces a text that differs from the next in one place.
    String version(int n) =>
        '${'a note\n' * games}edit ${'#' * n}\n${'a game\n' * games}';
    final history = UndoHistory();
    for (var n = 0; n < 6; n++) {
      history.keep(
        Receipt(
          committed: Revision('v${n + 1}'),
          before: version(n),
          beforeRevision: Revision('v$n'),
        ),
        const WholeDocument(),
      );
    }
    // The newest of a pile holds its text whole and each other shares with
    // the one above it: with any other receipt it would keep that one alive.
    void expectShared(List<KeptSave> pile) {
      for (final (n, save) in pile.indexed) {
        expect(
          save.receipt.sharesWith,
          n == pile.length - 1 ? isNull : same(pile[n + 1].receipt),
        );
      }
    }

    void checkBoth(int taken) {
      final (:saves, :undone) = history.takeAll();
      expect(saves, hasLength(6 - taken));
      expectShared(saves);
      expectShared(undone);
      for (final (n, save) in saves.indexed) {
        expect(save.receipt.beforeLength, version(n).length);
        expect(save.receipt.before == version(n), isTrue, reason: 'save $n');
      }
      for (final (n, save) in undone.indexed) {
        expect(
          save.receipt.before == version(6 - n),
          isTrue,
          reason: '$n back',
        );
      }
      history.putBack(saves, undone);
    }

    checkBoth(0);
    for (var n = 5; n >= 0; n--) {
      final newest = history.newest!.receipt;
      expect(newest.before == version(n), isTrue);
      // Taking it back writes that text over the one after it.
      history.tookBack(
        newest,
        Receipt(
          committed: Revision('v$n'),
          before: version(n + 1),
          beforeRevision: Revision('v${n + 1}'),
        ),
      );
      checkBoth(6 - n);
    }
    expect(history.newestUndone!.receipt.before == version(1), isTrue);
  });
}
