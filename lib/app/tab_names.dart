/// What each tab of a row is called, given its [ways] of being called, the
/// shortest first: the shortest, but where two would read alike each says the
/// next longer way it has, until they differ or have no more to say.
List<String> tabNames(List<List<String>> ways) {
  final said = List.filled(ways.length, 0);
  String name(int tab) => ways[tab][said[tab]];
  while (true) {
    final alike = <String, List<int>>{};
    for (var tab = 0; tab < ways.length; tab++) {
      (alike[name(tab)] ??= []).add(tab);
    }
    var longer = false;
    for (final same in alike.values.where((same) => same.length > 1)) {
      for (final tab in same) {
        if (said[tab] + 1 == ways[tab].length) continue;
        said[tab]++;
        longer = true;
      }
    }
    if (!longer) return [for (var tab = 0; tab < ways.length; tab++) name(tab)];
  }
}
