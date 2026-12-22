// Laws of the TWIC download over archives and pages that are not what they
// should be: nothing throws, a bad issue costs only itself and is asked for
// again, and the database never says an issue is in when it is not.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show Archive, ArchiveFile, ZipEncoder;
import 'package:chess_auto_prep/features/databases/twic_download.dart';
import 'package:chess_auto_prep/storage/master_games_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/gen/reply_gen.dart';
import '../support/props.dart';

const _latest = 1604;

String _pgn(int issue) =>
    '[Event "TWIC $issue"]\n[Site "London ENG"]\n[Date "2026.09.21"]\n'
    '[White "White $issue"]\n[Black "Black"]\n[Result "1-0"]\n\n'
    '1. e4 e5 2. Nf3 Nc6 1-0\n';

Uint8List _zip(List<(String, List<int>)> files) {
  final archive = Archive();
  for (final (name, bytes) in files) {
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _good(int issue) =>
    _zip([('twic$issue.pgn', utf8.encode(_pgn(issue)))]);

/// An archive changed on the way, or one TWIC packed oddly.
List<int> _damaged(Rand r, int issue) {
  final zip = _good(issue);
  switch (r.nextInt(8)) {
    case 0 || 1:
      return zip.sublist(0, r.nextInt(zip.length));
    case 2 || 3 || 4:
      final bytes = Uint8List.fromList(zip);
      for (var i = r.between(1, 4); i > 0; i--) {
        bytes[r.nextInt(bytes.length)] = r.pick([0, 255, r.nextInt(256)]);
      }
      return bytes;
    case 5:
      return utf8.encode(r.pick([...strangerPages, '', 'PK']));
    case 6:
      return _zip([
        r.pick([
          ('readme.txt', utf8.encode('no games')),
          ('empty.pgn', const <int>[]),
          ('page.pgn', utf8.encode(strangerPages.first)),
          ('odd.pgn', [for (var i = 0; i < 90; i++) r.nextInt(256)]),
        ]),
      ]);
    default:
      return [...zip.sublist(r.nextInt(zip.length)), ...zip];
  }
}

void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('twic-fuzz-'));
  tearDown(() => temp.deleteSync(recursive: true));

  forAll(
    'an archive is imported whole or not at all',
    Generator((r) => _damaged(r, 1600)),
    runs: 250,
    (bytes) {
      final path = p.join(temp.path, 'one.db');
      withMasterGames<void>(path, (db) {
        db.execute('DELETE FROM games');
        db.execute('DELETE FROM book');
        db.execute('DELETE FROM twic_issues');
        (int, int)? counts;
        try {
          counts = importTwicIssueInto(db, 1600, Uint8List.fromList(bytes));
        } on FormatException catch (error) {
          expect(error.message, isNotEmpty);
        }
        expect(db.autocommit, isTrue, reason: 'a transaction left open');
        int rows(String table) =>
            db.select('SELECT count(*) FROM $table').first.columnAt(0) as int;
        expect(rows('twic_issues'), counts == null ? 0 : 1);
        expect(rows('games'), counts?.$1 ?? 0);
        if (counts != null) {
          expect(
            db.select('SELECT white FROM games').first['white'],
            'White 1600',
          );
        }
      });
    },
  );

  forAllAsync(
    'a bad issue costs only itself, and the next run asks for it '
    'again',
    Generator((r) {
      final bad = r.between(_latest - 3, _latest);
      return (
        bad: bad,
        reply: r.chance(25)
            ? Reply('gone', const [], status: r.pick([404, 410]))
            : Reply('archive', _damaged(r, bad)),
      );
    }),
    runs: 12,
    (c) async {
      final path = p.join(temp.createTempSync('run-').path, 'master.db');
      var mended = false;
      TwicDownload download() => TwicDownload(
        path,
        client: () => replying((request) {
          if (request.url.path == '/twic') {
            return Reply.text('index', 'twic${_latest}g.zip');
          }
          final issue = int.parse(
            RegExp(r'twic(\d+)g').firstMatch(request.url.path)![1]!,
          );
          return issue == c.bad && !mended
              ? c.reply
              : Reply('ok', _good(issue));
        }),
      );
      final first = download();
      await first.start(4);
      expect(first.problem, isNull);
      expect(first.finished, isTrue);
      final others = {
        for (var i = _latest - 3; i <= _latest; i++)
          if (i != c.bad) i,
      };
      expect(masterGamesIssues(path).issues, containsAll(others));
      if (!masterGamesIssues(path).issues.contains(c.bad)) {
        expect(first.status, contains('Left out TWIC ${c.bad}'));
      }
      first.dispose();
      mended = true;
      final second = download();
      await second.start(4);
      expect(masterGamesIssues(path).issues, {...others, c.bad});
      second.dispose();
    },
  );

  forAllAsync(
    'an index that is not TWIC\'s ends in words and imports '
    'nothing',
    Generator((r) {
      final reply = noAnswer(r, 'twic${_latest}g.zip');
      return r.chance(20)
          ? Reply.text('a number', 'twic99999999999999999999999g.zip')
          : reply;
    }),
    runs: 60,
    (reply) async {
      if (reply.arrives &&
          reply.status == 200 &&
          utf8.decode(reply.bytes, allowMalformed: true).contains('1604')) {
        return;
      }
      final path = p.join(temp.path, 'index.db');
      final run = TwicDownload(path, client: () => replying((_) => reply));
      await run.start(2);
      expect(run.running, isFalse);
      expect(run.finished, isFalse);
      expect(run.problem, startsWith('Could not finish the TWIC download.'));
      expect(run.problem, isNot(contains('Exception')));
      expect(run.problem, isNot(contains('integer')));
      run.dispose();
    },
  );
}
