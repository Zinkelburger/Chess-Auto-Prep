import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_sections.dart';
import 'package:chess_auto_prep/chess/pgn/line_id_pins.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:flutter_test/flutter_test.dart';

/// A file of two chapters whose games are interleaved, as training progress
/// already on disk knows it: games with an id header, without one, with one
/// another game has, and with no moves.
const keptCourse = '''
// Color: White

[Event "0"]
[ChapterName "Open"]

1. e4 e5 *

[Event "1"]
[ChapterName "Closed"]

1. d4 d5 2. c4 *

[Event "2"]
[ChapterName "Open"]
[LineID "mine"]

1. e4 c5 *

[Event "3"]
[ChapterName "Open"]
[LineID "mine"]

1. e4 e5 *

[Event "4"]
[ChapterName "Open"]

*

[Event "5"]
[ChapterName "Closed"]

1. d4 *

[Event "6"]
[ChapterName "Closed"]
[LineID "line_kept"]

1. e4 *

[Event "7"]
[ChapterName "Closed"]

1. Nf3 *
''';

/// The ids the lines of [keptCourse] are trained under, worked out away from
/// this code: `line_` and the first 22 characters of the base64url of
/// `<moves>|<place in the file>`, or of its SHA-256 when the id is taken.
///
/// Progress files name lines by these. One that changes loses its line's
/// schedule and history, so a failure here is never fixed by a new literal.
const keptIds = {
  'Open': ['line_ZTQgZTV8MA', 'mine', 'line_cdbe9a862e4099c94094f6'],
  'Closed': ['line_ZDQgZDUgYzR8MQ', 'line_ZDR8NQ', 'line_kept', 'line_TmYzfDc'],
};

void main() {
  test('every line of a file already trained keeps its id', () {
    final file = parseChapter(name: 'Course', text: keptCourse);
    expect(trainedIdsOf(file), [
      'line_ZTQgZTV8MA',
      'line_ZDQgZDUgYzR8MQ',
      'mine',
      'line_cdbe9a862e4099c94094f6',
      null,
      'line_ZDR8NQ',
      'line_kept',
      'line_TmYzfDc',
    ]);
    for (final MapEntry(key: chapter, value: ids) in keptIds.entries) {
      // Asked twice: what is remembered is what was worked out.
      for (var time = 0; time < 2; time++) {
        final lines = trainingLines(
          sectionView(file, chapter).chapter,
          source: 'course.pgn',
        );
        expect([for (final line in lines) line.key.id], ids);
      }
    }
  });

  test('ids follow the games of a version, not those of the one before', () {
    final file = parseChapter(name: 'Course', text: keptCourse);
    trainedIdsOf(file);
    final turned = withLines(file, file.lines.reversed.toList());
    // Nf3 is first now, and the header two games carry is claimed by the
    // other of them.
    expect(trainedIdsOf(turned).first, isNot('line_TmYzfDc'));
    expect(trainedIdsOf(turned)[4], 'mine');
    expect(trainedIdsOf(file)[2], 'mine');
  });
}
