import 'package:chess_auto_prep/chess/explorer_answer.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';
import 'package:chess_auto_prep/storage/master_players.dart';

/// A master games database a test scripts: the parts it does not script
/// count [counted] games and find nothing left to index.
abstract class ScriptedCorpus implements MasterCorpus {
  /// What [count] answers; a test that pages sets it.
  int counted = 0;

  /// Every filter counted, in order.
  final counts = <CorpusFilter>[];

  /// What [reaching] answers for a position: a [Fen.position] and what the
  /// games that get there played.
  final positions = <String, CorpusPosition>{};

  /// Every position looked for, in order.
  final reached = <Fen>[];

  @override
  Future<CorpusResult<CorpusPosition>> reaching(
    String path,
    Fen position, {
    Future<void>? cancel,
  }) async {
    reached.add(position);
    return CorpusRead(
      positions[position.position] ??
          (games: PositionGames.none, answer: ExplorerAnswer.empty),
    );
  }

  @override
  Future<CorpusResult<CorpusCount>> count(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async {
    counts.add(filter);
    return CorpusRead((games: counted, answer: among?.answer()));
  }

  @override
  Future<CorpusResult<List<MasterPerson>>> people(
    String path,
    List<String> names, {
    int? fide,
  }) async => const CorpusRead([]);

  @override
  Future<CorpusResult<List<String>>> gamesOf(
    String path,
    List<MasterName> people,
  ) async => const CorpusRead([]);

  @override
  Future<CorpusResult<({int indexed, int left})>> indexGames(
    String path,
  ) async => const CorpusRead((indexed: 0, left: 0));
}

/// The value [filter]'s rule on [field] holds; empty when it has none.
String ruleValue(CorpusFilter filter, String field) {
  for (final rule in filter.rules.active) {
    if (rule.field == field) return rule.value;
  }
  return '';
}
