import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_players.dart';

/// A master games database a test scripts: the parts it does not script
/// count [counted] games and find nothing left to index.
abstract class ScriptedCorpus implements MasterCorpus {
  /// What [count] answers; a test that pages sets it.
  int counted = 0;

  /// Every filter counted, in order.
  final counts = <CorpusFilter>[];

  @override
  Future<CorpusResult<int>> count(
    String path,
    CorpusFilter filter, {
    Future<void>? cancel,
  }) async {
    counts.add(filter);
    return CorpusRead(counted);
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
  Future<CorpusResult<({int indexed, int left})>> indexShapes(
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
