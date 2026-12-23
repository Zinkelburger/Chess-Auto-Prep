/// Command lists for the document laws: a file, the part of it that is up,
/// and what a user, the disk and other writers do to it, as plain data.
///
/// Like an edit of `edit_gen.dart`, a command is ratios and a number, never a
/// path: it picks a move, a game or a chapter of whatever document it meets,
/// so a list with commands taken out still runs.
library;

import '../props.dart';
import 'edit_gen.dart';

enum DocCommand {
  play(12),
  comment(8),
  glyph(3),
  marker(2),
  draw(3),
  eraseShapes(1),
  deleteFrom(2),
  promote(2),
  mainLine(1),
  renameLine(1),
  deleteLine(1),
  setSide(1),
  renameSection(1),
  moveToSection(1),
  removeSection(1),
  navigate(4),
  flip(1),
  showGame(3),
  openPart(4),
  undo(7),
  redo(5),
  undoRedo(3),
  undoElsewhere(4),
  redoThenRetry(2),
  retryElsewhere(2),
  refusedNote(2),
  offTheBoard(3),
  read(4),
  edit(3),
  keep(2),
  discard(1),
  visitAnother(2),
  relocate(1),
  outsideEdit(1),
  failSave(2),
  loseSave(1),
  copyOut(1),
  copiedOut(2),
  settle(4),
  retry(2),
  reload(1);

  const DocCommand(this.weight);

  /// How often a list holds it.
  final int weight;
}

/// One command: [a] and [b], in `[0, 1)`, and [n] pick what it is about.
/// Unless it [waits], the next one comes before anything is written.
final class DocStep {
  const DocStep(
    this.command, {
    this.a = 0,
    this.b = 0,
    this.n = 0,
    this.waits = true,
  });

  final DocCommand command;
  final double a;
  final double b;
  final int n;
  final bool waits;

  @override
  String toString() =>
      'DocStep(DocCommand.${command.name}, a: ${a.toStringAsFixed(3)}, '
      'b: ${b.toStringAsFixed(3)}, n: $n${waits ? '' : ', waits: false'})';
}

/// A file, the part of it opened first ([focus], [pick]) and [steps].
final class DocCase {
  const DocCase(
    this.file,
    this.steps, {
    this.focus = Focus.file,
    this.pick = 0,
  });

  final FileSource file;
  final Focus focus;
  final int pick;
  final List<DocStep> steps;

  @override
  String toString() =>
      'DocCase($focus#$pick\n    ${steps.join(',\n    ')}\n'
      '    $file)';
}

final _commands = frequency([
  for (final command in DocCommand.values)
    (command.weight, Generator((r) => command)),
]);

final Generator<DocCase> docCases = Generator(
  (r) => DocCase(
    sampleFile(r),
    [
      for (var i = r.between(1, 24); i > 0; i--)
        DocStep(
          _commands.sample(r),
          a: r.nextDouble(),
          b: r.nextDouble(),
          n: r.nextInt(1 << 16),
          waits: r.chance(80),
        ),
    ],
    focus: r.pick(Focus.values),
    pick: r.nextInt(1 << 16),
  ),
  shrinker: _shrunk,
);

Iterable<DocCase> _shrunk(DocCase c) sync* {
  DocCase having(List<DocStep> steps) =>
      DocCase(c.file, steps, focus: c.focus, pick: c.pick);
  final steps = c.steps;
  for (var size = steps.length ~/ 2; size > 0; size ~/= 2) {
    for (var at = 0; at + size <= steps.length; at += size) {
      yield having([...steps.take(at), ...steps.skip(at + size)]);
    }
  }
  for (final file in shrunkFile(c.file)) {
    yield DocCase(file, steps, focus: c.focus, pick: c.pick);
  }
}
