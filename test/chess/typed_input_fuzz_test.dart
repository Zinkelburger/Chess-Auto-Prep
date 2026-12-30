// Laws of everything the player types or pastes: any text is an answer or a
// message, never an exception; what was meant comes out right however it was
// written; and a very long text takes a moment, not a minute.
import 'dart:convert';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/chess/game_shape.dart';
import 'package:chess_auto_prep/chess/move_sequence.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show positionOf;
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/chess/position_setup.dart';
import 'package:chess_auto_prep/chess/tactics/game_headers.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/chess/tactics/time_class.dart';
import 'package:chess_auto_prep/chess/typed_move.dart';
import 'package:chess_auto_prep/net/lichess_studies.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/gen/json_gen.dart';
import '../support/props.dart';

/// What people paste: words, punctuation, control characters, half of an
/// emoji, and the text of the thing itself cut and doubled.
String _junk(Rand r, [String about = '']) {
  final pieces = [
    about,
    about.isEmpty ? '' : about.substring(r.nextInt(about.length)),
    about.isEmpty ? '' : about.substring(0, r.nextInt(about.length)),
    ...const ['"', '""', ',', '|', '\t', '\n', '\r', '\r\n', ' ', '\u00a0'],
    ...const ['\u0000', '\ufeff', '\ud83d', '♞', '½', 'NaN', '-1', '1e999'],
    ...const ['{', '[', '}', '%', '%zz', '/', r'\', '..', '…', '(', '*', '+'],
    '99999999999999999999999',
  ];
  return [for (var i = r.between(1, 6); i > 0; i--) r.pick(pieces)].join();
}

/// [text] whatever it is of, at a length nobody types.
String _long(String text) => text * (60000 ~/ (text.length + 1) + 1);

/// Runs [work] on [text] and fails when it is not over in a moment.
T _quick<T>(T Function() work, String text) {
  final clock = Stopwatch()..start();
  final result = work();
  expect(
    clock.elapsedMilliseconds,
    lessThan(4000),
    reason: '${text.length} characters',
  );
  return result;
}

// ------------------------------------------------------------------ roster

typedef _Person = ({
  String name,
  int? rating,
  String uscf,
  String lichess,
  String notes,
});

const _names = [
  'Carlsen, Magnus',
  'Ding Liren',
  'O"Neil "Al" Jr',
  '"Quoted" First',
  'Böhm, Ö',
  'A|B',
  '李 超',
];

typedef _Roster = ({List<_Person> people, String format, String end, int seed});

final _rosters = Generator<_Roster>(
  (r) => (
    people: [
      for (var i = r.between(1, 6); i > 0; i--)
        (
          name: '${r.pick(_names)} $i',
          rating: r.chance(30) ? null : r.between(100, 2900),
          uscf: r.chance(40) ? '' : '1${r.between(1000000, 9999999)}',
          lichess: r.chance(50) ? '' : 'user_$i, alt-$i',
          notes: r.chance(60) ? '' : r.pick(['plays 1.e4, e5', 'two\nlines']),
        ),
    ],
    format: r.pick(['csv', 'tsv', 'markdown', 'json']),
    end: r.pick(['\n', '\r\n', '\r']),
    seed: r.nextInt(1 << 30),
  ),
  shrinker: (v) sync* {
    if (v.people.length > 1) {
      for (final keep in [v.people.first, v.people.last]) {
        yield (people: [keep], format: v.format, end: v.end, seed: v.seed);
      }
    }
  },
);

String _write(_Roster roster) {
  final r = Rand(roster.seed);
  final rows = [
    for (final p in roster.people)
      [
        p.name,
        switch (p.rating) {
          null => r.pick(['', 'unrated', '-']),
          final n => r.pick(['$n', ' $n ', '$n/12', '${n}P7']),
        },
        p.uscf,
        r.nextBool() && p.lichess.isEmpty ? '' : p.lichess,
        p.notes,
      ],
  ];
  const head = ['Name', 'Rating', 'US Chess ID', 'Lichess', 'Notes'];
  String quoted(String cell, String delimiter) =>
      cell.contains(delimiter) ||
          cell.contains('\n') ||
          cell.trimLeft().startsWith('"') ||
          r.chance(20)
      ? '"${cell.replaceAll('"', '""')}"'
      : cell;
  String table(String d) => [
    head.join(d),
    for (final row in rows) row.map((c) => quoted(c, d)).join(d),
    if (r.nextBool()) d * (head.length - 1),
    if (r.nextBool()) '',
  ].join(roster.end);
  switch (roster.format) {
    case 'csv':
      return table(',');
    case 'tsv':
      return table('\t');
    case 'markdown':
      return [
        '| ${head.join(' | ')} |',
        '|---|:---:|---|---|---|',
        for (final row in rows)
          '| ${row.map((c) => c.replaceAll('|', '/').replaceAll('\n', ' ')).join(' | ')} |',
      ].join(roster.end);
    default:
      final people = [
        for (final p in roster.people)
          {
            'name': p.name,
            'rating': r.nextBool() ? p.rating : '${p.rating ?? ''}',
            'uscf_id': p.uscf,
            'lichess': r.nextBool() ? p.lichess : p.lichess.split(', '),
            'notes': p.notes,
          },
      ];
      return jsonEncode(
        r.pick([
          people,
          {'people': people},
          {'players': people},
        ]),
      );
  }
}

/// The people in [text], or none where a short sentence says why not.
List<Player> _peopleIn(String text) {
  try {
    return readPlayerList(text);
  } on FormatException catch (error) {
    expect(error.message, endsWith('.'));
    expect(error.message.length, lessThan(160));
    return const [];
  }
}

/// What the directory needs of a row to show it again.
void _expectKeepable(List<Player> players) {
  expect(players.map((p) => p.id).toSet(), hasLength(players.length));
  for (final player in players) {
    expect(player.fields['name'], isA<String>());
    expect(player.name.trim(), isNotEmpty);
    expect(player.id, isNotEmpty);
    expect(player.fields['rating'], isA<int?>());
    final back = Player(
      jsonDecode(jsonEncode(player.fields)) as Map<String, Object?>,
    );
    expect(back.name, player.name);
    readAll([back.search, back.accounts, back.studies, back.names]);
  }
}

// -------------------------------------------------------------------- moves

typedef _Typed = ({String fen, String san, String uci, int seed});

final _legal = Generator<_Typed>((r) {
  Position position = Chess.initial;
  for (var i = r.between(0, 60); i > 0 && !position.isGameOver; i--) {
    position = position.playUnchecked(r.pick(legalMovesOf(position)));
  }
  if (position.isGameOver) position = Chess.initial;
  final move = r.pick(legalMovesOf(position));
  return (
    fen: position.fen,
    san: position.makeSan(move).$2,
    uci: move.uci,
    seed: r.nextInt(1 << 30),
  );
});

/// Where [uci] leads from [fen], or null when it is not legal there: two
/// spellings of castling are one move.
String? _after(String fen, String? uci) {
  final position = positionOf(Fen(fen));
  final move = uci == null ? null : Move.parse(uci);
  if (position == null || move == null || !position.isLegal(move)) return null;
  return position.playUnchecked(move).fen;
}

// ------------------------------------------------------------------ filters

const _headers = {
  'White': 'Carlsen, M',
  'Black': 'Rival, A',
  'WhiteElo': '2830',
  'BlackElo': '?',
  'Date': '2024.05.??',
  'Result': '1-0',
};

void main() {
  group('a pasted roster', () {
    forAll('every way of writing one reads as the same people', _rosters, (
      roster,
    ) {
      final read = readPlayerList(_write(roster));
      final markdown = roster.format == 'markdown';
      String plain(String cell) =>
          markdown ? cell.replaceAll('|', '/').replaceAll('\n', ' ') : cell;
      expect(read, hasLength(roster.people.length));
      for (final (i, p) in roster.people.indexed) {
        expect(read[i].name, plain(p.name));
        expect(read[i].fields['rating'], p.rating);
        expect(read[i].text('uscf_id'), p.uscf);
        expect(read[i].text('notes'), plain(p.notes));
        expect(read[i].accounts.map((a) => a.username).join(', '), p.lichess);
      }
      _expectKeepable(read);
    });

    forAll(
      'anything else is people the directory can keep, or a message',
      Generator((r) {
        var text = _write(_rosters.sample(r));
        for (var i = r.between(1, 4); i > 0; i--) {
          final at = r.nextInt(text.length + 1);
          final to = r.chance(50) ? at : r.between(at, text.length);
          text = text.replaceRange(at, to, _junk(r, 'Name,Rating'));
        }
        return text;
      }),
      regressions: const [
        '[{"name": 123}]',
        '[{"name": "A", "id": ""}, {"name": "B", "id": "x"}, {"name": "C", "id": "x"}]',
        '[{"name": "A"}, 7]',
        'Name,Rating\nCarlsen, Magnus,2800',
        'Name\n"Al\nBob"',
        'Name\n"open',
        '| |',
        '|\n|',
        'Name\r"',
      ],
      (text) => _expectKeepable(_peopleIn(text)),
    );

    test('a row with more cells than headings says which', () {
      expect(
        () => readPlayerList('Name,Rating\nAnn,1500\nCarlsen, Magnus,2800\n'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            startsWith('Line 3 has more cells'),
          ),
        ),
      );
    });

    test('a very long paste takes a moment', () {
      for (final text in [
        'Name\n${_long('"a","b\n')}',
        'Name\n${_long('Al,\n')}',
        _long('|'),
        '[${_long('{')}',
        '${_long('Name,')}\nAl',
      ]) {
        _quick(() => _peopleIn(text), text);
      }
    });
  });
  group('a typed move', () {
    forAll('a legal move is played however it is written', _legal, (c) {
      final r = Rand(c.seed);
      final want = _after(c.fen, c.uci);
      for (final written in [
        c.san,
        '${c.san}!?',
        ' ${c.san} ',
        c.san.replaceAll('O', '0'),
        c.san.replaceAll('=', ''),
        c.uci,
        c.uci.toUpperCase(),
        '${c.uci.substring(0, 2)}-${c.uci.substring(2)}',
      ]) {
        expect(
          _after(c.fen, enteredMove(Fen(c.fen), written)),
          want,
          reason: '$written in ${c.fen}',
        );
        // While it is typed the move is there or could still come.
        final soFar = written.substring(0, r.between(0, written.length));
        expect(
          readTypedMove(Fen(c.fen), soFar),
          isNot(isA<NoMatch>()),
          reason: '$soFar of $written in ${c.fen}',
        );
      }
    });

    forAll(
      'any other text is a legal move or none',
      Generator<_Typed>((r) {
        final c = _legal.sample(r);
        final fen = r.chance(20) ? _junk(r, c.fen) : c.fen;
        return (fen: fen, san: _junk(r, c.san), uci: c.uci, seed: c.seed);
      }),
      (c) {
        if (enteredMove(Fen(c.fen), c.san) case final uci?) {
          expect(_after(c.fen, uci), isNotNull);
        }
        switch (readTypedMove(Fen(c.fen), c.san)) {
          case Resolved(:final uci):
            expect(_after(c.fen, uci), isNotNull);
          case StillTyping(:final candidates):
            for (final uci in candidates) {
              expect(_after(c.fen, uci), isNotNull);
            }
          case NoMatch():
        }
      },
    );

    test('a very long text takes a moment', () {
      for (final text in ['e4', ' ', 'N', 'O-', 'a1b1', '♞'].map(_long)) {
        _quick(() => enteredMove(Fen.initial, text), text);
        _quick(() => readTypedMove(Fen.initial, text), text);
      }
    });
  });
  group('a pasted FEN', () {
    forAll('the FEN of a position is that position', _legal, (c) {
      for (final written in [c.fen, ' ${c.fen}\n', '${c.fen}\r\n']) {
        expect(playableFen(written)?.position, Fen(c.fen).position);
      }
    });

    forAll(
      'anything else is a position a game can start from, or none',
      Generator((r) {
        final fields = _legal.sample(r).fen.split(' ');
        for (var i = r.between(1, 3); i > 0; i--) {
          final at = r.nextInt(fields.length);
          fields[at] = r.chance(40)
              ? r.pick(['-', 'KQkq', 'w', 'b', 'e3', 'a9', '8/8', '9' * 30])
              : _junk(r, fields[at]);
        }
        return fields.join(r.pick(const [' ', '  ', '_', '\t']));
      }),
      (text) {
        final fen = playableFen(text);
        if (fen == null) return;
        final position = positionOf(fen);
        expect(position, isNotNull);
        legalMovesOf(position!);
        readAll([
          fen.fullMove,
          fen.halfMoves,
          fen.ply,
          fen.whiteToMove,
          positionKey(fen),
        ]);
        expect(playableFen(fen.value)?.value, fen.value);
      },
    );

    test('a very long text takes a moment', () {
      for (final text in [
        '8/',
        'k',
        '1',
        ' ',
        'rnbqkbnr/pppppppp/',
      ].map(_long)) {
        _quick(() => playableFen(text), text);
        _quick(() => positionOf(Fen(text)), text);
      }
    });
  });
  group('an address or a username', () {
    forAll(
      'a study link is found or not, never an error',
      Generator((r) {
        const link = 'https://lichess.org/study/abcdefgh/ijklmnop';
        return r.nextBool() ? _junk(r, link) : '$link${_junk(r, link)}';
      }),
      regressions: const [
        'https://lichess.org/study/abcdefgh/ijklmnop\ud800',
        'https://lichess.org/study/abcdefgh/%ff',
      ],
      (text) {
        final link = parseStudyLink(text);
        if (link == null) return;
        expect(link.studyId, hasLength(8));
        expect(text, contains(link.studyId));
      },
    );

    forAll(
      'a username is read out of what was pasted for it',
      Generator((r) {
        final name = r.pick(['bob', 'Some_Player-1', 'x' * 30]);
        final written = r.pick([
          name,
          ' $name ',
          '@$name',
          'https://lichess.org/@/$name',
          'https://lichess.org/@/$name/all',
          'lichess.org/@/$name?tab=x',
          'https://www.chess.com/member/$name',
          'chess.com/en/member/$name#games',
        ]);
        return (name: name, written: written);
      }),
      (c) => expect(usernameIn(c.written), c.name),
    );

    forAll('no pasted text breaks it', Generator((r) => _junk(r, '@bob')), (
      text,
    ) {
      usernameIn(text);
      usernameIn(_long(text));
    }, runs: 60);

    forAll(
      'a downloaded game says who and when or nothing',
      Generator((r) {
        const header = '[Site "https://lichess.org/AbCd1234"]\n[Link "x"]\n';
        return '${_junk(r, header)}[Site "${_junk(r, header)}"]\n'
            '[TimeControl "${_junk(r, '180+2')}"]\n[UTCDate "${_junk(r)}"]';
      }),
      (text) => [gameIdIn(text), playedAt(text), timeClassIn(text)],
    );

    test('a game with a very long run of blank lines is read at once', () {
      for (final text in ['\n', '[', '[A "', ' \n', r'[A "\'].map(_long)) {
        _quick(() => gameIdIn(text), text);
      }
    });
  });
  group('a filter', () {
    final shape = GameShape.ofMoves(const [], (_) => Fen.initial.value);

    forAll(
      'any rule on any field answers, and excludes is not contains',
      Generator((r) {
        final field = r.pick([...filterFields.keys, 'Nobody']);
        final value = r.chance(30)
            ? _junk(r, 'R vs BN 1.e4 … Nf3 2024.05')
            : r.pick(const [
                '2600',
                '2024',
                'NaN',
                'e4 … Nf3',
                'RP vs R',
                '.*(',
              ]);
        return (field: field, value: value);
      }),
      (c) {
        bool keeps(FilterRule rule) =>
            HeaderRule(field: c.field, rule: rule, value: c.value).keeps(
              (h) => _headers[h],
              moves: const ['e4', 'e5', 'Nf3'],
              shape: shape,
            );
        final kept = {for (final rule in rulesOf(c.field)) rule: keeps(rule)};
        if (HeaderRule(value: c.value).isBlank) {
          expect(kept.values, everyElement(isTrue));
        }
        // One header, asked both ways.
        if (_headers.containsKey(c.field) && c.value.trim().isNotEmpty) {
          expect(kept[FilterRule.excludes], isNot(kept[FilterRule.contains]));
          if (kept[FilterRule.equals]!) {
            expect(kept[FilterRule.startsWith], isTrue);
            expect(kept[FilterRule.contains], isTrue);
          }
        }
      },
    );

    // Every place each group could go, for short lines: what a sequence means,
    // without saying how it is found.
    bool plays(
      List<String> line,
      List<List<String>> groups,
      int at, {
      required bool start,
      required bool end,
    }) {
      if (groups.isEmpty) return !end || at == line.length;
      final group = groups.first;
      for (var i = at; i + group.length <= line.length; i++) {
        final here = [for (var j = 0; j < group.length; j++) line[i + j]];
        if (here.join(' ') == group.join(' ') &&
            plays(
              line,
              groups.sublist(1),
              i + group.length,
              start: false,
              end: end,
            )) {
          return true;
        }
        if (start) break;
      }
      return false;
    }

    forAll(
      'a move sequence is found exactly where it is played',
      Generator((r) {
        List<String> moves(int least, int most) => [
          for (var i = r.between(least, most); i > 0; i--)
            r.pick(const ['Nf3', 'Ng1', 'e4']),
        ];
        return (
          line: moves(0, 9),
          groups: [for (var i = r.between(1, 3); i > 0; i--) moves(1, 2)],
          start: r.nextBool(),
          end: r.nextBool(),
        );
      }),
      runs: 600,
      (c) {
        final text = c.groups.map((g) => g.join(' ')).join(' … ');
        final found = MoveSequence.parse(
          text,
        ).endIn(c.line, fromStart: c.start, toEnd: c.end);
        expect(
          found != null,
          plays(c.line, c.groups, 0, start: c.start, end: c.end),
        );
        if (found != null) expect(found, inInclusiveRange(1, c.line.length));
      },
    );

    test('a sequence with many gaps over a long shuffling game takes a '
        'moment', () {
      final line = [for (var i = 0; i < 300; i++) i.isEven ? 'Nf3' : 'Ng1'];
      final text = '${List.filled(30, 'Nf3').join(' … ')} … Qh8';
      expect(_quick(() => MoveSequence.parse(text).endIn(line), text), isNull);
    });
  });
}
