import 'dart:async';
import 'dart:isolate';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/generation/finds.dart';
import '../../chess/generation/search_node.dart';
import '../../chess/pgn/tree_edit.dart' show positionOf;
import '../../diagnostics/log.dart';
import '../../storage/finds_store.dart';
import '../../storage/pending_writes.dart';
import 'find_tree.dart';

/// The kinds the Traps list shows one at a time.
enum FindGroup {
  traps('Traps', {FindKind.trap}),
  onlyMoves('Only moves', {FindKind.onlyMove, FindKind.theirOnlyMove}),
  practical('Practical', {FindKind.practical});

  const FindGroup(this.label, this.kinds);

  final String label;
  final Set<FindKind> kinds;
}

/// The traps after one move of a search, listed alone.
typedef FindFocus = ({String label, List<KeptFind> finds});

/// What the last search added to the finds.
sealed class FindsRecorded {
  const FindsRecorded();
}

final class FindsReading extends FindsRecorded {
  const FindsReading();
}

final class FindsUnsaved extends FindsRecorded {
  const FindsUnsaved(this.reason);
  final String reason;
}

final class FindsKept extends FindsRecorded {
  const FindsKept(this.count);

  final int count;
}

/// The positions every search has pointed out, kept between runs, and the
/// Traps list's view of them: the kinds it shows, the headings folded in it
/// and the find on the board.
///
/// A search hands its tree here when it stops ([record]); what the tree
/// holds is worked out off the window's isolate when it is big, then kept
/// in the store. The store is read the first time the list is shown.
final class Finds extends ChangeNotifier {
  Finds({
    required this._store,
    DateTime Function()? clock,
    PendingWrites? pendingWrites,
  }) : _pending = pendingWrites ?? PendingWrites(),
       _clock = clock ?? DateTime.now;

  /// Opens the store; asked once, when it is first needed.
  final FindsStore Function() _store;
  FindsStore? _opened;
  FindsStore get _db =>
      (_opened?.available ?? false) ? _opened! : _opened = _store();
  final PendingWrites _pending;
  PendingObligation<FindsRecorded>? _latest;

  /// Whether a save of positions failed and can be asked again; one still
  /// running is not a failure.
  bool get canRetry => _pending.unfinished(_store).any((entry) => entry.failed);
  final DateTime Function() _clock;

  List<KeptFind>? _all;
  List<KeptFind>? _shown;
  List<FindRow>? _rows;
  FindGroup _group = FindGroup.traps;
  FindFocus? _focus;
  final _closed = <String>{};
  Set<String>? _within;
  final _decidedAt = <int, String?>{};
  int? _selected;

  /// The id the next trap listed without being kept gets: no two have one.
  int _unkeptId = -1;
  FindsRecorded? _recorded;
  bool _disposed = false;

  /// Every find kept; empty until [load].
  List<KeptFind> get all => _all ?? const [];

  bool get loaded => _all != null;

  /// The kinds shown.
  FindGroup get group => _group;

  /// The traps of one move, while only those are listed.
  FindFocus? get focus => _focus;

  /// The find last opened, whose row is marked.
  int? get selected => _selected;

  /// What the last search added, once one has stopped.
  FindsRecorded? get recorded =>
      _recorded ??
      (canRetry
          ? const FindsUnsaved('Search positions have not been saved.')
          : null);

  /// Whether only the finds decided in [within]'s positions are shown.
  bool get narrowed => _within != null;

  /// The finds listed, the most worth knowing first: how often one comes up
  /// times how much it matters.
  List<KeptFind> get shown => _shown ??= _sorted(
    _focus?.finds.toList() ??
        [
          for (final kept in ofGroup)
            if (_within?.contains(_decided(kept)) ?? true) kept,
        ],
  );

  /// Every find of the kinds shown, wherever it comes up.
  Iterable<KeptFind> get ofGroup =>
      all.where((kept) => _group.kinds.contains(kept.find.kind));

  /// [shown] under the moves their lines share, without what is folded.
  List<FindRow> get rows => _rows ??= findTree(shown, closed: _closed);

  /// Shows only the finds whose move is played from one of [positions],
  /// four FEN fields each — a chapter's, so the list is what comes up in
  /// it; null shows them all.
  void within(Set<String>? positions) {
    final held = _within;
    if (positions == null
        ? held == null
        : held != null &&
              held.length == positions.length &&
              held.containsAll(positions)) {
      return;
    }
    _within = positions;
    _changed();
  }

  /// Whether the move of any find of the kinds shown is played from one of
  /// [positions].
  bool anyWithin(Set<String> positions) =>
      ofGroup.any((kept) => positions.contains(_decided(kept)));

  /// The position the find's move is played from, four fields; null when
  /// its line cannot be played from its root.
  String? _decided(KeptFind kept) => _decidedAt.putIfAbsent(kept.id, () {
    var position = positionOf(kept.rootFen);
    for (final san in kept.find.sans.take(kept.find.keyPly)) {
      final move = position?.parseSan(san);
      if (move == null) return null;
      position = position!.play(move);
    }
    return position == null ? null : Fen(position.fen).position;
  });

  /// Reads the store once; later calls do nothing.
  void load() {
    if (_all != null) return;
    _all = _db.all();
    _changed();
  }

  void show(FindGroup group) {
    if (group == _group) return;
    _group = group;
    _changed();
  }

  /// Lists only [traps], the ones a search made for [side] holds after one
  /// move, called [label]: each as it was kept, where it was already.
  void showOnly(
    String label,
    List<Find> traps, {
    required Side side,
    required Fen rootFen,
    required int elo,
  }) {
    load();
    final kept = _keptTraps(side);
    final now = _clock();
    _group = FindGroup.traps;
    _focus = (
      label: label,
      finds: [
        for (final trap in traps)
          KeptFind(
            // The search may still be running, with nothing kept of it yet.
            id: kept[trap.fen.position] ?? _unkeptId--,
            find: trap,
            side: side,
            rootFen: rootFen,
            elo: elo,
            foundAt: now,
          ),
      ],
    );
    _closed.clear();
    _changed();
  }

  /// The traps kept for [side], by where each stands.
  Map<String, int> _keptTraps(Side side) => {
    for (final kept in all)
      if (kept.find.kind == FindKind.trap && kept.side == side)
        kept.find.fen.position: kept.id,
  };

  /// The traps of one move that were listed before their search had stopped
  /// are kept now: each goes on as the kept one, the one open among them.
  void _followKept() {
    final focus = _focus;
    if (focus == null) return;
    final ids = {for (final side in Side.values) side: _keptTraps(side)};
    KeptFind follow(KeptFind listed) {
      final id = listed.id >= 0
          ? null
          : ids[listed.side]![listed.find.fen.position];
      if (id == null) return listed;
      if (_selected == listed.id) _selected = id;
      return KeptFind(
        id: id,
        find: listed.find,
        side: listed.side,
        rootFen: listed.rootFen,
        elo: listed.elo,
        foundAt: listed.foundAt,
      );
    }

    _focus = (
      label: focus.label,
      finds: [for (final listed in focus.finds) follow(listed)],
    );
  }

  /// Lists what every search found again.
  void showEvery() {
    if (_focus == null) return;
    _focus = null;
    _changed();
  }

  /// Folds what is under [heading], or lists it again.
  void fold(FindHeading heading) {
    if (!_closed.remove(heading.id)) _closed.add(heading.id);
    _changed();
  }

  void select(int id) {
    if (_selected == id) return;
    _selected = id;
    notifyListeners();
  }

  /// The find [by] rows from the one on the board in the list as shown,
  /// headings passed over: the first when none is; null past either end.
  KeptFind? step(int by) {
    final list = [
      for (final row in rows)
        if (row case FindEntry(:final kept)) kept,
    ];
    if (list.isEmpty) return null;
    final at = list.indexWhere((kept) => kept.id == _selected);
    final next = at < 0 ? (by > 0 ? 0 : list.length - 1) : at + by;
    return next < 0 || next >= list.length ? null : list[next];
  }

  void remove(int id) {
    if (id >= 0) _db.remove(id);
    if (_focus case (:final label, :final finds)?) {
      _focus = (
        label: label,
        finds: [
          for (final kept in finds)
            if (kept.id != id) kept,
        ],
      );
    }
    _all = [
      for (final kept in all)
        if (kept.id != id) kept,
    ];
    if (_selected == id) _selected = null;
    _changed();
  }

  /// Works out the finds of a stopped search's [tree] and keeps them. The
  /// tree starts where the board stood, [prefix] from [rootFen].
  Future<FindsRecorded> record(
    SearchNode tree, {
    required Fen rootFen,
    required List<String> prefix,
    required Side side,
    required int elo,
  }) {
    if (_disposed) {
      return Future.value(const FindsUnsaved('The search owner is closed.'));
    }
    final acceptedAt = _clock();
    final acceptedPrefix = List<String>.unmodifiable(prefix);
    List<Find>? lines;
    final entry = _pending.accept<FindsRecorded>(
      resource: _store,
      label: 'Search positions',
      work: () async {
        try {
          lines ??= [
            for (final find in await _findsIn(tree)) find.after(acceptedPrefix),
          ];
          final kept = _db.keep(
            lines!,
            side: side,
            rootFen: rootFen,
            elo: elo,
            at: acceptedAt,
          );
          return kept
              ? FindsKept(lines!.length)
              : const FindsUnsaved(
                  'Search positions could not be saved. Retry saving them.',
                );
        } on Object catch (error) {
          log.w('keep search positions', error);
          return const FindsUnsaved(
            'Search positions could not be saved. Retry saving them.',
          );
        }
      },
      problem: (result) => result is FindsUnsaved ? result.reason : null,
      blocked: () =>
          const FindsUnsaved('An earlier search still needs saving.'),
    );
    _latest = entry;
    _recorded = const FindsReading();
    notifyListeners();
    return _record(entry);
  }

  Future<FindsRecorded> _record(PendingObligation<FindsRecorded> entry) async {
    final result = await entry.run();
    if (!_disposed && identical(_latest, entry)) _adopt(result);
    return result;
  }

  /// Retry accepted batches in order; their frozen timestamps and payloads
  /// belong to the app registry even after this list is replaced.
  Future<bool> retry() async {
    final entries = _pending.unfinished(_store);
    await _pending.retry(_store);
    if (_disposed) return !canRetry;
    if (entries.isNotEmpty) {
      final result = entries.last.result;
      if (result is FindsRecorded) _adopt(result);
    }
    return !canRetry;
  }

  void _adopt(FindsRecorded result) {
    _recorded = result;
    if (result is FindsKept && _all != null) {
      _all = _db.all();
      // A find's line may be another now, and a number one gave up is used
      // again.
      _decidedAt.clear();
      _followKept();
    }
    _changed();
  }

  static List<KeptFind> _sorted(List<KeptFind> list) => list
    ..sort((a, b) {
      final order = b.find.worth.compareTo(a.find.worth);
      return order != 0 ? order : a.id.compareTo(b.id);
    });

  void _changed() {
    _shown = null;
    _rows = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// A tree with more nodes than this is read for finds on another isolate.
const _offThreadFrom = 2000;

Future<List<Find>> _findsIn(SearchNode tree) {
  List<Find> work() => findsOf(tree);
  return _count(tree, _offThreadFrom) < _offThreadFrom
      ? Future.value(work())
      : Isolate.run(work);
}

/// The nodes of [node], counted no further than [upTo].
int _count(SearchNode node, int upTo) {
  var n = 0;
  final stack = [node];
  while (stack.isNotEmpty && n < upTo) {
    n++;
    switch (stack.removeLast()) {
      case OurNode(:final candidates):
        stack.addAll(candidates.map((c) => c.child));
      case OpponentNode(:final replies):
        stack.addAll(replies.map((r) => r.child));
      default:
    }
  }
  return n;
}
