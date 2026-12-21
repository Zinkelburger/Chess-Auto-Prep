/// Command lists for model-based fuzzers: a random list of commands run one
/// after another against a real owner, which shrinks by leaving commands out.
library;

import '../props.dart';

/// [min] to [max] commands from [command]. A failing list shrinks by
/// halves, then by single commands anywhere in it, then command by command
/// with [command]'s own shrinker.
Generator<List<T>> commandLists<T>(
  Generator<T> command, {
  int min = 1,
  int max = 12,
}) => Generator(
  (r) => [for (var i = r.between(min, max); i > 0; i--) command.sample(r)],
  shrinker: (list) sync* {
    if (list.length > 3) {
      yield list.sublist(0, list.length ~/ 2);
      yield list.sublist(list.length ~/ 2);
    }
    if (list.length > 1) {
      for (var i = list.length - 1; i >= 0; i--) {
        yield [...list.take(i), ...list.skip(i + 1)];
      }
    }
    for (final (i, one) in list.indexed) {
      for (final smaller in command.shrink(one)) {
        yield [...list.take(i), smaller, ...list.skip(i + 1)];
      }
    }
  },
);
