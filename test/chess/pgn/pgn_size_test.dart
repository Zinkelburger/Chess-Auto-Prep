import 'dart:io';

import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../../support/pgn_round_trip.dart';

/// Four plies that put the pieces back, so any number of them is a legal
/// game and the position never runs out of moves.
const _shuffle = ['Nf3', 'Nf6', 'Ng1', 'Ng8'];

/// A game of [plies] legal moves on one line.
String longGame(int plies) {
  final buffer = StringBuffer();
  for (var i = 0; i < plies; i++) {
    if (i.isEven) buffer.write('${i ~/ 2 + 1}. ');
    buffer.write('${_shuffle[i % 4]} ');
  }
  return (buffer..write('*')).toString();
}

/// One game whose movetext is a single line of at least [bytes] characters,
/// most of it inside comments, which is the shape that made the old reader
/// quadratic.
String longLine(int bytes) {
  final padding = 'a note that says nothing in particular. ' * 20;
  final buffer = StringBuffer('[Event "One long line"]\n\n');
  for (var i = 0; buffer.length < bytes; i++) {
    if (i.isEven) buffer.write('${i ~/ 2 + 1}. ');
    buffer.write('${_shuffle[i % 4]} {$padding} ');
  }
  return (buffer..write('*')).toString();
}

/// A chapter of [games] games, each a short repertoire line.
String bigChapter(int games) {
  final buffer = StringBuffer('// Big\n// Color: White\n\n');
  for (var i = 0; i < games; i++) {
    buffer.write(
      '[Event "Big: Repertoire for White"]\n'
      '[White "Me"]\n'
      '[Black "Training"]\n'
      '[Result "*"]\n'
      '[LineID "line_$i"]\n'
      '[CumProb "0.${i % 100}"]\n'
      '\n'
      '1. d4 d5 2. c4 e6 {[%eval 0.21] [%clk 0:29:41]} 3. cxd5 exd5 '
      '(3... Nf6 \$6 {Rarely played.} 4. dxe6) 4. Nc3 Nf6 5. Bg5 Be7 *\n\n',
    );
  }
  return buffer.toString();
}

/// Timings go to the console: the numbers are the point of these tests and
/// nobody reads a measurement that only shows up on a failure.
void reportTiming(String line) => stdout.writeln('  $line');

void main() {
  test('a game of two thousand plies reads and writes without the stack', () {
    final game = longGame(2000);
    final clock = Stopwatch()..start();
    final read = readGame(game);
    clock.stop();
    expect(read.issues, isEmpty);
    expect(written(read), game);
    reportTiming('2000 plies: ${clock.elapsedMilliseconds}ms');
    expect(clock.elapsed.inSeconds, lessThan(5));
  });

  test('variations nested three hundred deep do not blow the stack', () {
    // A ply where nobody moved is legal in every position, so the nesting
    // can go as deep as the test likes without running out of moves.
    const depth = 300;
    final game = StringBuffer('1. -- ');
    for (var i = 0; i < depth; i++) {
      game.write('(-- -- ');
    }
    game
      ..write(')' * depth)
      ..write(' *');
    final read = readGame(game.toString());
    expect(read.issues, isEmpty);
    expect(read.tree!.children, hasLength(2));
    expect(() => written(read), returnsNormally);
  });

  test('a megabyte on one line is read in linear time', () {
    final game = longLine(1024 * 1024);
    expect(game.length, greaterThan(1024 * 1024));
    final clock = Stopwatch()..start();
    final read = readGame(game);
    clock.stop();
    expect(read.issues, isEmpty);
    expect(written(read), game);
    reportTiming('1 MB on one line: ${clock.elapsedMilliseconds}ms');
    expect(clock.elapsed.inSeconds, lessThan(5));
  });

  test('a page of prose among the moves is placed in linear time', () {
    // A comment that lost its opening brace: every word of it is an issue,
    // each with its line, and there are two hundred thousand of them.
    final game = '1. e4 ${'words nobody can play\n' * 50000} *';
    final clock = Stopwatch()..start();
    final read = readGame(game);
    clock.stop();
    expect(read.issues, hasLength(200000));
    expect((read.issues.last.line, read.issues.last.column), (50000, 18));
    reportTiming('200000 issues: ${clock.elapsedMilliseconds}ms');
    expect(clock.elapsed.inSeconds, lessThan(5));
  });

  test('a five megabyte chapter is read in one pass', () {
    // About 250 bytes a game, so this is roughly twenty thousand games.
    final text = bigChapter(22000);
    expect(text.length, greaterThan(5 * 1024 * 1024));
    final clock = Stopwatch()..start();
    final chapter = parseChapter(name: 'Big', text: text);
    clock.stop();
    expect(chapter.lines, hasLength(22000));
    expect(chapter.issues, isEmpty);
    expect(writeChapter(chapter), text);
    reportTiming('5 MB chapter: ${clock.elapsedMilliseconds}ms');
    expect(clock.elapsed.inSeconds, lessThan(30));
  });

  test('a large chapter is read on another isolate, the same', () async {
    final text = bigChapter(2000);
    expect(text.length, greaterThan(readOffThreadFrom));
    final read = await readChapter(name: 'Big', text: text);
    expect(read.lines, hasLength(2000));
    expect(read.issues, isEmpty);
    expect(writeChapter(read), text);
    expect(read.side, parseChapter(name: 'Big', text: text).side);
  });

  test('the side is read off the heading without reading the games', () {
    expect(
      chapterSide('// Main\n// Color: Black\n\n[Event "x"]\n'),
      Side.black,
    );
    expect(chapterSide('// Color: White\n'), Side.white);
    expect(chapterSide('[Event "x"]\n// Color: Black\n'), Side.white);
    expect(chapterSide(''), Side.white);
  });

  test('the side is found wherever it sits above the first game', () {
    // Whatever a file carries above its games — a note somebody typed, a tag
    // a converter left there — the colour line below it still counts.
    expect(
      chapterSide('// Main\nmade by hand\n// Color: Black\n\n[Event "x"]\n'),
      Side.black,
    );
    expect(
      parseChapter(
        name: 'Main',
        text:
            '// Main\n[Source "elsewhere"]\n// Color: Black\n\n'
            '[Event "x"]\n[Result "*"]\n\n1. e4 *\n',
      ).side,
      Side.black,
    );
  });
}
