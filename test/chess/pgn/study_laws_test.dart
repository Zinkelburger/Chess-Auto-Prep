/// The laws of a study's chapters, over random commands run one after
/// another on generated files ([_StudyCase]).
///
/// After every command: S1 the file written reads back as the games the edit
/// says it holds; S2 a chapter the edit did not name keeps every byte, and
/// one it did keeps its moves, notes and start; S3 the chapter on the board
/// stays the one it was; S4 what was asked for — a name, a side, a tag, a
/// place — is what the file says. S5 a chapter sent to Lichess reads back as
/// the same chapter. `CAP_PROP_RUNS` and `CAP_PROP_SEED` soak or replay any
/// of them.
library;

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edit.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_line.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/games_written.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:chess_auto_prep/chess/pgn/study.dart';
import 'package:chess_auto_prep/chess/pgn/study_cleanup.dart';
import 'package:chess_auto_prep/chess/pgn/study_edits.dart';
import 'package:chess_auto_prep/chess/pgn/study_lichess.dart';
import 'package:chess_auto_prep/chess/pgn/study_training.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../../support/gen/pgn_gen.dart';
import '../../support/gen/tree_gen.dart';
import '../../support/props.dart';

enum _Kind { append, rename, face, move, delete, tags, link, train, reset }

/// One command: [a] and [n] pick a chapter and what to do to it out of
/// whatever study it meets, so a shrunk study still takes it.
typedef _Command = ({_Kind kind, int a, int n});

final class _StudyCase {
  const _StudyCase(this.file, this.added, this.commands, {this.open = false});

  final ChapterSpec file;

  /// The file **Import chapters…** appends from.
  final ChapterSpec added;
  final List<_Command> commands;

  /// Whether the file's last comment is never closed.
  final bool open;

  String get text => '${renderChapter(file).text}${open ? ' {left open' : ''}';

  _StudyCase copyWith({
    ChapterSpec? file,
    ChapterSpec? added,
    List<_Command>? commands,
    bool? open,
  }) => _StudyCase(
    file ?? this.file,
    added ?? this.added,
    commands ?? this.commands,
    open: open ?? this.open,
  );

  @override
  String toString() =>
      '$commands on\n$text\nappending from\n${renderChapter(added).text}';
}

final _files = chapterSpecs(maxPlies: 4);

final Generator<_StudyCase> _studyCases = Generator(
  (r) => _StudyCase(_files.sample(r), _files.sample(r), [
    for (var i = r.between(1, 6); i > 0; i--)
      (kind: r.pick(_Kind.values), a: r.nextInt(12), n: r.nextInt(60)),
  ], open: r.chance(10)),
  shrinker: (c) sync* {
    for (var i = 0; i < c.commands.length && c.commands.length > 1; i++) {
      yield c.copyWith(commands: [...c.commands]..removeAt(i));
    }
    if (c.open) yield c.copyWith(open: false);
    yield* _files.shrink(c.file).map((file) => c.copyWith(file: file));
    yield* _files.shrink(c.added).map((file) => c.copyWith(added: file));
  },
);

const _names = ['Najdorf: 6.Bg5', 'the "real" one', r'a\b', '½ → [∞]', '?'];
const _study = 'My: study';

ChapterEdit _run(Chapter chapter, _Command command, List<ChapterDraft> drafts) {
  final (:kind, :a, :n) = command;
  final count = chapter.lines.length;
  final at = count == 0 ? 0 : a % count;
  return switch (kind) {
    _Kind.append => addChapters(chapter, study: _study, drafts: drafts),
    _Kind.rename => renameChapter(
      chapter,
      study: _study,
      index: at,
      name: _names[n % _names.length],
    ),
    _Kind.face => setChapterOrientation(
      chapter,
      study: _study,
      index: at,
      orientation: n.isEven ? Side.white : Side.black,
    ),
    _Kind.move => moveChapter(
      chapter,
      index: at,
      by: count == 0 ? 0 : n % count - at,
    ),
    _Kind.delete => deleteChapter(chapter, index: at),
    _Kind.tags => editStudyTags(chapter, at, {
      'White': _names[n % _names.length],
      if (n.isEven) 'Result': '1-0',
      if (n % 3 == 0) 'Event': 'Tata Steel',
    }),
    _Kind.link => withStudyTag(chapter, chapterUrlTag, {at: 'x/$n'}),
    _Kind.train => setStudyTrainingSides(chapter, {
      at: n.isEven ? Side.white : Side.black,
    }),
    _Kind.reset => resetStudyChapter(
      chapter,
      at,
      treeRoots[n % treeRoots.length],
    ),
  };
}

/// The chapters of [file] as **Import chapters…** appends them, every other
/// one as **Add to study** adds what is on a board: its moves and no tags.
List<ChapterDraft> _drafts(Chapter file) {
  final study = studyNameIn(file.lines);
  return [
    for (final (index, line) in file.lines.indexed)
      if (line.isWhole)
        ChapterDraft(
          name: studyChapterName(line, index: index, study: study),
          orientation: studyOrientation(line),
          moves: line.tree!,
          tags: index.isEven ? line.tags : const [],
          result: line.terminator,
          keepChapterUrl: true,
        ),
  ];
}

void _check(Chapter before, ChapterEdited edit, _Command command) {
  final after = edit.chapter;
  final back = parseChapter(
    name: after.name,
    text: writeChapter(after),
    game: after.game,
  );
  expect(
    back.lines.map((line) => line.text),
    after.lines.map((line) => line.text),
    reason: 'S1 the file does not read back as its chapters',
  );
  final GamesArranged(:order, :rewritten) = edit.games;
  expect(order, hasLength(after.lines.length));
  for (final (place, from) in order.indexed) {
    if (from == null) continue;
    final (was, now) = (before.lines[from], back.lines[place]);
    if (!rewritten.contains(from)) {
      expect(now.text, was.text, reason: 'S2 chapter $from was not to change');
      continue;
    }
    if (command.kind == _Kind.reset) continue;
    expect(treeDifference(now.tree!, was.tree!), isNull, reason: 'S2 $from');
  }
  if (command.kind != _Kind.append && before.game != null) {
    final showing = order.indexOf(before.game);
    if (showing >= 0) expect(after.game, showing, reason: 'S3');
  }
  _checkAsked(before, back, edit.games, command);
}

void _checkAsked(
  Chapter before,
  Chapter after,
  GamesArranged games,
  _Command command,
) {
  final (:kind, :a, :n) = command;
  final count = before.lines.length;
  if (count == 0 || kind == _Kind.append) return;
  final at = a % count;
  final place = games.order.indexOf(at);
  if (kind == _Kind.delete) {
    expect(place, -1);
    expect(after.lines, hasLength(count - 1));
    return;
  }
  final line = after.lines[place];
  switch (kind) {
    case _Kind.rename:
      expect(tagValue(line.tags, 'ChapterName'), _names[n % _names.length]);
      expect(studyOrientation(line), studyOrientation(before.lines[at]));
    case _Kind.face:
      expect(studyOrientation(line), n.isEven ? Side.white : Side.black);
      expect(
        studyChapterName(line, index: place, study: _study),
        studyChapterName(before.lines[at], index: at, study: _study),
      );
    case _Kind.move:
      expect(place, n % count);
      expect(games.order.nonNulls.toList()..remove(at), [
        for (var i = 0; i < count; i++)
          if (i != at) i,
      ]);
    case _Kind.tags:
      expect(tagValue(line.tags, 'White'), _names[n % _names.length]);
      if (n.isEven) expect((line.result, line.terminator), ('1-0', '1-0'));
      if (n % 3 == 0) expect(tagValue(line.tags, 'Event'), 'Tata Steel');
    case _Kind.link:
      expect(tagValue(line.tags, chapterUrlTag), 'x/$n');
    case _Kind.train:
      expect(studyTrainingSide(line), n.isEven ? Side.white : Side.black);
    case _Kind.reset:
      expect(line.tree!.rootFen, treeRoots[n % treeRoots.length]);
      expect(line.tree!.isEmpty, isTrue);
    case _Kind.append || _Kind.delete:
      break;
  }
}

/// The chapters appended are the ones the file held, after the ones there.
void _checkAppended(Chapter before, Chapter after, List<ChapterDraft> drafts) {
  final back = parseChapter(name: 'Study', text: writeChapter(after));
  expect(back.lines, hasLength(before.lines.length + drafts.length));
  for (final (index, draft) in drafts.indexed) {
    final line = back.lines[before.lines.length + index];
    expect(line.isWhole, isTrue);
    expect(treeDifference(line.tree!, draft.moves), isNull);
    expect(studyOrientation(line), draft.orientation);
    expect(tagValue(line.tags, 'StudyName'), _study);
    expect(tagValue(line.tags, 'ChapterName'), draft.name.trim());
    expect(line.terminator, draft.result ?? '*');
    for (final tag in draft.tags.whereType<PgnTag>()) {
      if (studyOwnedTags.contains(tag.key)) continue;
      expect(tagValue(line.tags, tag.key), tagValue(draft.tags, tag.key));
    }
  }
}

void main() {
  forAll('S1-S4 commands on a study', _studyCases, (c) {
    final drafts = _drafts(
      parseChapter(name: 'Added', text: renderChapter(c.added).text),
    );
    var chapter = parseChapter(name: 'Study', text: c.text, game: 0);
    for (final command in c.commands) {
      if (command.kind == _Kind.append && drafts.isEmpty) continue;
      final edit = _run(chapter, command, drafts);
      if (edit is! ChapterEdited) continue;
      _check(chapter, edit, command);
      if (command.kind == _Kind.append) {
        _checkAppended(chapter, edit.chapter, drafts);
      }
      chapter = edit.chapter;
    }
  });

  forAll('S5 a chapter sent to Lichess is the same chapter', _files, (spec) {
    final chapter = parseChapter(name: 'Study', text: renderChapter(spec).text);
    for (final line in chapter.lines) {
      final pgn = lichessChapterPgn(line);
      expect(pgn == null, !line.isWhole);
      if (pgn == null) continue;
      _checkSent(line, readGame(pgn), pgn);
    }
  });
}

void _checkSent(ChapterLine line, GameRead sent, String pgn) {
  expect(sent.issues, isEmpty, reason: pgn);
  expect(treeDifference(sent.tree!, line.tree!), isNull, reason: pgn);
  expect(sent.terminator, line.terminator ?? '*');
  final tags = {
    for (final tag in sent.tags.whereType<PgnTag>()) tag.key: tag.value,
  };
  for (final MapEntry(:key, :value) in tags.entries) {
    if (key == 'SetUp') continue;
    expect(
      key == 'FEN' ? Fen(value).position : value,
      key == 'FEN'
          ? line.tree!.rootFen.position
          : tagValue(line.tags, key)?.trim(),
    );
  }
  for (final key in lichessChapterTags) {
    final value = tagValue(line.tags, key)?.trim() ?? '';
    if (value.isEmpty || value == '?' || key == 'Event') continue;
    expect(tags[key], value, reason: '$key was not sent');
  }
}
