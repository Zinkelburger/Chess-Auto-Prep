// Laws of the small files the app keeps for itself — settings, layouts,
// engines, tournaments, players, recent files, usernames — over documents a
// newer build, another tool, a hand edit or a dying disk may leave: reading
// never throws, only the damaged record is lost from view, a save keeps
// every byte's worth of what this build cannot read, and what it could not
// read at all is still somewhere under Support.
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/chess/tournament/config.dart';
import 'package:chess_auto_prep/chess/tournament/result.dart';
import 'package:chess_auto_prep/storage/lichess_token.dart';
import 'package:chess_auto_prep/storage/my_accounts.dart';
import 'package:chess_auto_prep/storage/player_files.dart';
import 'package:chess_auto_prep/storage/recent_pgn_files.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/storage/tournaments.dart';
import 'package:chess_auto_prep/storage/viewer_places.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/gen/json_gen.dart';
import '../support/props.dart';
import 'store_fixture.dart';

typedef _Json = Map<String, Object?>;

/// A document, whether it is damaged, and a seed for what a case decides.
typedef _Case = ({String text, int seed});

late Directory _dir;

/// An empty folder for one case, so cases never see each other's files.
Directory _fresh() => _dir.createTempSync('case-');

/// Bytes that are not the document [good] any more, or never were.
List<int> _broken(Rand rand, String good) {
  final bytes = utf8.encode(good);
  return rand.pick([
    bytes.sublist(0, rand.nextInt(bytes.length)),
    const <int>[],
    List.filled(bytes.length, 0),
    utf8.encode('[$good]'),
    utf8.encode('"$good'),
    utf8.encode('null'),
    [
      0xff,
      0xfe,
      for (final b in bytes) ...[b, 0],
    ],
    [...bytes, ...bytes],
    [...bytes.take(4), 0xc3, 0x28, ...bytes.skip(4)],
  ]);
}

/// Whether some file under [root] holds exactly [bytes].
bool _held(Directory root, List<int> bytes) => root
    .listSync(recursive: true)
    .whereType<File>()
    .any((f) => latin1.decode(f.readAsBytesSync()) == latin1.decode(bytes));

// ---------------------------------------------------------------- settings

/// Numbers no row of the settings page would write.
const _farOut = [-1, 0, 1, 99999, 9223372036854775807, -9223372036854775808];

_Json _keysOf(Settings value) => jsonDecode(value.toJson()) as _Json;

/// Settings a player may have: [Settings] read from any mix of values.
Settings _someSettings(Rand r) => Settings.fromJson(
  jsonEncode({
    'boardCoordinates': r.nextBool(),
    'figurines': r.nextBool(),
    'engineCores': r.between(0, 16),
    'engineMemoryMb': r.pick(const [1, 256, 4096]),
    'engineLines': r.between(1, Settings.maxLines),
    'opponentElo': r.between(Settings.minElo, Settings.maxElo),
    'coverOnceIn': r.between(5, 1000),
    'analysisEngine': r.pick(jsonStrings),
    'explorer': {
      'source': r.pick(const ['masters', 'lichess']),
      'speeds': ['blitz'],
      'ratings': [2000, 2500],
    },
    'training': {
      'learnLimit': r.between(0, 1000),
      'repertoirePath': r.pick(jsonStrings),
      'pausedScopes': [r.pick(jsonStrings)],
    },
    'updates': {
      'skipped': r.pick(const ['v9.9.9', '']),
      'lastChecked': '2026-12-0${r.between(1, 9)}T10:00:00.000Z',
    },
    'workspaceLayouts': {
      for (var i = r.between(0, 3); i > 0; i--)
        r.pick(jsonStrings): r.pick(jsonStrings),
    },
    if (r.nextBool())
      'lastPlace': {'mode': 'viewer', 'path': '/a/b.pgn', 'game': r.nextInt(9)},
  }),
);

/// A change the player makes, one key of the file each.
final _changes = <(String, Settings Function(Settings))>[
  ('engineLines', (s) => s.copyWith(engineLines: s.engineLines % 8 + 1)),
  (
    'training',
    (s) => s.copyWith(
      training: s.training.copyWith(rateReviews: !s.training.rateReviews),
    ),
  ),
  (
    'explorer',
    (s) => s.copyWith(
      explorer: s.explorer.copyWith(classicalOnly: !s.explorer.classicalOnly),
    ),
  ),
  (
    'workspaceLayouts',
    (s) => s.copyWith(
      workspaceLayouts: {...s.workspaceLayouts, 'a new file': '{}'},
    ),
  ),
  (
    'updates',
    (s) => s.copyWith(updates: s.updates.copyWith(skipped: 'v10.0.0')),
  ),
];

// ------------------------------------------------------------- preferences

/// What a preferences file may hold under a key after a hand edit.
Object _anyPreference(Rand r) => r.pick<Object>([
  r.pick(jsonStrings),
  r.between(-5, 5),
  9223372036854775807,
  -9223372036854775807,
  true,
  0.5,
  <String>['a', 'b'],
]);

// ----------------------------------------------------------------- engines

_Json _engine(int n) => {
  'id': 'engine-$n',
  'name': 'Engine $n',
  'executablePath': '/opt/engine$n',
  'arguments': ['--uci'],
  'threads': n,
  'hashMb': 64,
  'options': {'Skill': n},
  'x_note': 'kept $n',
};

/// Everything a screen or a launch reads of an engine.
void _readEngine(TournamentEngine e) => [
  e.id,
  e.name,
  e.executable,
  e.threads,
  e.memory,
  e.arguments,
  e.options,
];

// ------------------------------------------------------------- tournaments

_Json _tournament(String id) => {
  'version': 1,
  'id': id,
  'createdAt': '2026-09-27',
  'status': 'done',
  'config': {
    'name': 'Match $id',
    'engines': [_engine(1), _engine(2)],
    'gamesPerPairing': 2,
    'timeControl': {'kind': 'incremental', 'baseMs': 1000, 'incrementMs': 10},
    'adjudication': {'maxMoves': 200},
  },
  'games': [
    for (var i = 0; i < 2; i++)
      {
        'gameIndex': i,
        'whiteIndex': i,
        'blackIndex': 1 - i,
        'whiteName': 'Engine 1',
        'blackName': 'Engine 2',
        'result': 'whiteWins',
        'termination': 'mate',
        'detail': '',
      },
  ],
};

/// Everything the history and a run's page read of a tournament.
void _readTournament(Tournament t) {
  final c = t.config;
  t.config.engines.forEach(_readEngine);
  readAll([
    t.id,
    t.status,
    t.error,
    t.standings.map((s) => (s.name, s.score.points)).toList(),
  ]);
  readAll([
    c.name,
    c.root,
    c.concurrency,
    c.alternate,
    c.annotate,
    c.maxMoves,
    c.kind,
  ]);
  readAll([c.problem, c.timeLabel, c.formatLabel, c.gameCount]);
  for (final g in t.games) {
    readAll([g.index, g.white, g.black, g.whiteName, g.blackName]);
    readAll([g.termination, g.detail, g.result]);
  }
}

void main() {
  setUp(() async {
    _dir = await Directory.systemTemp.createTemp('small-stores-');
  });
  tearDown(() async {
    await Process.run('chmod', ['-R', 'u+rwx', _dir.path]);
    await _dir.delete(recursive: true);
  });

  group('settings', () {
    forAll(
      'settings written are the settings read',
      const Generator(_someSettings),
      (s) {
        expect(Settings.fromJson(s.toJson()), s);
        expect(
          sameJson(_keysOf(Settings.fromJson(s.toJson())), _keysOf(s)),
          isTrue,
        );
      },
    );

    forAll(
      'any value anywhere reads as settings in range',
      Generator<_Case>((r) {
        final good = _keysOf(_someSettings(r));
        final numbers = [
          for (final e in good.entries)
            if (e.value is int) e.key,
        ];
        for (var i = r.between(0, 2); i > 0; i--) {
          good[r.pick(numbers)] = r.pick(_farOut);
        }
        return (text: jsonEncode(mutateJson(good, r, most: 6).json), seed: 0);
      }),
      (c) {
        if (jsonDecode(c.text) is! _Json) return;
        final s = Settings.fromJson(c.text);
        expect(s.engineCores, inInclusiveRange(0, 1024));
        expect(s.engineMemoryMb, inInclusiveRange(1, 33554432));
        expect(s.engineLines, inInclusiveRange(1, Settings.maxLines));
        expect(
          s.opponentElo,
          inInclusiveRange(Settings.minElo, Settings.maxElo),
        );
        expect(
          s.coverOnceIn,
          inInclusiveRange(Settings.minCoverOnceIn, Settings.maxCoverOnceIn),
        );
        expect(s.explorer.speeds, isNotEmpty);
        expect(s.explorer.ratings, isNotEmpty);
        expect(s.myGameSpeeds, isNotEmpty);
        expect(Settings.fromJson(s.toJson()), s);
      },
    );

    forAllAsync(
      'a change leaves every other value in the file as it was, and '
      'what a newer build wrote inside the one it changes',
      Generator<_Case>((r) {
        final good = _keysOf(_someSettings(r));
        var json = withUnknownFields(good, r);
        if (r.nextBool()) json = mutateJson(json, r).json;
        return (text: jsonEncode(json), seed: r.nextInt(1 << 30));
      }),
      runs: 120,
      (c) async {
        final before = jsonDecode(c.text);
        if (before is! _Json) return;
        final support = _fresh();
        final file = File(p.join(support.path, 'settings.json'));
        file.writeAsStringSync(c.text);
        final (key, change) = _changes[c.seed % _changes.length];

        final store = SettingsStore(support: support);
        await store.load();
        final shown = store.value;
        final next = change(shown);
        await store.update(next);
        expect(store.problem, isNull);
        store.dispose();

        final after = jsonDecode(file.readAsStringSync()) as _Json;
        for (final MapEntry(key: name, :value) in before.entries) {
          if (name == key) continue;
          expect(sameJson(after[name], value), isTrue, reason: name);
        }
        if (before[key] case final _Json held) {
          for (final MapEntry(key: name, :value) in held.entries) {
            if (!name.startsWith('x_')) continue;
            expect(sameJson((after[key]! as Map)[name], value), isTrue);
          }
        }
        final again = SettingsStore(support: support);
        await again.load();
        expect(again.value, next);
        again.dispose();
      },
    );

    forAllAsync(
      'a file that is not settings is kept, and the app starts',
      Generator<({List<int> bytes, int obstacle})>((r) {
        final good = _someSettings(r).toJson();
        return (bytes: _broken(r, good), obstacle: r.nextInt(3));
      }),
      runs: 120,
      (c) async {
        final support = _fresh();
        final file = File(p.join(support.path, 'settings.json'));
        file.writeAsBytesSync(c.bytes);
        // Nowhere to move it to, half the time it matters.
        if (c.obstacle == 1) {
          File(
            p.join(support.path, 'recovery-quarantine'),
          ).writeAsStringSync('x');
        }
        final store = SettingsStore(support: support);
        await store.load();
        await store.update(store.value.copyWith(engineLines: 7));
        expect(store.value.engineLines, 7);
        expect(_held(support, c.bytes), isTrue, reason: 'the bytes are gone');
        if (store.problem == null) {
          expect(Settings.fromJson(file.readAsStringSync()).engineLines, 7);
        }
        store.dispose();
      },
    );

    test('a Support folder that goes, or takes no writes, costs the saves '
        'only', () async {
      final support = _fresh();
      final store = SettingsStore(support: support);
      await store.load();
      support.deleteSync(recursive: true);
      await store.update(store.value.copyWith(engineLines: 5));
      expect(store.value.engineLines, 5);
      expect(store.problem, isNull, reason: 'the folder is made again');
      await Process.run('chmod', ['555', support.path]);
      await store.update(store.value.copyWith(engineLines: 6));
      expect(store.value.engineLines, 6);
      expect(store.problem, isNotNull);
      await Process.run('chmod', ['755', support.path]);
      await store.update(store.value.copyWith(engineLines: 7));
      expect(store.problem, isNull);
      final file = File(p.join(support.path, 'settings.json'));
      expect(Settings.fromJson(file.readAsStringSync()).engineLines, 7);
      store.dispose();
    }, skip: Platform.isWindows ? 'chmod' : false);
  });
  group('preferences', () {
    Map<String, Object> damaged(Rand r, Map<String, Object> good) {
      final keys = good.keys.toList();
      return {
        ...good,
        for (var i = r.between(1, 2); i > 0; i--)
          r.pick(keys): _anyPreference(r),
      };
    }

    const accounts = <String, Object>{
      'lichess_username': 'alpha',
      'chesscom_username': 'beta',
      'lichess_last_fetch_ms': 1790000000000,
      'chesscom_last_fetch_ms': 1790000000000,
    };

    forAllAsync(
      'a bad account value costs that account only, and typing it '
      'again mends it',
      Generator((r) => damaged(r, accounts)),
      (prefs) async {
        SharedPreferences.setMockInitialValues(prefs);
        final store = PreferencesAccounts();
        final read = await store.read();
        for (final (site, name) in [
          (GameSite.lichess, 'alpha'),
          (GameSite.chesscom, 'beta'),
        ]) {
          final key = '${site.name}_username';
          if (prefs[key] == name) expect(read[site]?.username, name);
          if (prefs[key] is! String) expect(read[site], isNull);
          expect(await store.setUsername(site, 'typed'), isTrue);
        }
        final again = await store.read();
        expect(again.values.map((a) => a.username), ['typed', 'typed']);
      },
    );

    forAllAsync(
      'a bad login value is signed out, once',
      Generator(
        (r) => damaged(r, {
          lichessTokenKey: 'lip_kept',
          lichessUsernameKey: 'alpha',
          lichessExpiryKey: 4102444800000,
          lichessPersonalKey: false,
        }),
      ),
      (prefs) async {
        SharedPreferences.setMockInitialValues(prefs);
        final read = await readLichessAccount(now: DateTime.utc(2026, 12, 21));
        final kept = await SharedPreferences.getInstance();
        if (read == null && prefs[lichessTokenKey] != '') {
          expect(
            kept.get(lichessTokenKey),
            isNull,
            reason: 'fails every start',
          );
        } else {
          expect(read?.token ?? '', prefs[lichessTokenKey]);
        }
      },
    );

    forAllAsync(
      'recent files and reading places never throw, and lose only '
      'what is bad',
      Generator((r) {
        return (
          files: [
            for (var i = r.between(0, 5); i > 0; i--)
              r.pick(['good.pgn', 'gone.pgn', '', '\u0000', 'a\u0000b', '\n']),
          ],
          other: r.chance(20) ? _anyPreference(r) : null,
          place: r.chance(50)
              ? '${jsonValue(r)}'
              : jsonEncode(
                  mutateJson({
                    'gameIndex': 3,
                    'gameKey': 'k',
                    'ply': 4,
                    'sort': 'fileOrder',
                    'v2Path': [0, 1, 0],
                    'v2Fen': 'x',
                    'v2Filter': {
                      'any': false,
                      'position': 'nonsense',
                      'rules': [
                        {'field': 'White', 'rule': 'contains', 'value': 'A'},
                      ],
                    },
                  }, r).json,
                ),
        );
      }),
      runs: 120,
      (c) async {
        final folder = _fresh();
        final good = File(p.join(folder.path, 'good.pgn'))
          ..writeAsStringSync('*');
        final files = [
          for (final name in c.files) name == 'good.pgn' ? good.path : name,
        ];
        SharedPreferences.setMockInitialValues({
          recentPgnFilesKey: c.other ?? files,
          'pgn_viewer.session:/x.pgn': c.place,
        });
        final recent = PreferencesRecentFiles(documents: folder);
        final read = await recent.load();
        expect((read as RecentFilesListed).paths, [
          if (c.other == null && files.contains(good.path)) good.path,
        ]);
        expect(await recent.save([good.path]), isTrue);
        expect((await recent.load() as RecentFilesListed).paths, [good.path]);
        await PreferencesViewerPlaces(documents: folder).load('/x.pgn');
      },
    );
  });
  group('engines', () {
    forAllAsync(
      'a bad row costs only itself and is still there after a save',
      Generator((r) {
        final rows = <Object?>[for (var i = 1; i <= 3; i++) _engine(i)];
        final at = r.nextInt(3);
        rows[at] = r.chance(30)
            ? jsonValue(r)
            : mutateJson(rows[at], r, most: 2).json;
        return (rows: rows, at: at);
      }),
      runs: 100,
      (c) async {
        final root = _fresh();
        final file = File(p.join(root.path, 'engines.json'))
          ..writeAsStringSync(jsonEncode(c.rows));
        final files = await StoreFixture.create();
        final store = FileTournaments(
          root: root,
          support: files.support,
          documents: files.store,
        );
        final read =
            await store.engines() as TournamentSaved<List<TournamentEngine>>;
        read.value.forEach(_readEngine);
        for (final (i, row) in c.rows.indexed) {
          if (i == c.at) continue;
          expect(read.value.where((e) => sameJson(e.json, row)), hasLength(1));
        }
        final next = [...read.value, TournamentEngine(_engine(9))];
        expect(
          await store.saveEngines(read.value, next),
          isA<TournamentSaved<void>>(),
        );
        final after = jsonDecode(file.readAsStringSync()) as List;
        for (final row in [...c.rows, _engine(9)]) {
          expect(after.where((kept) => sameJson(kept, row)), isNotEmpty);
        }
        expect(after, hasLength(4));
        final again =
            await store.engines() as TournamentSaved<List<TournamentEngine>>;
        expect(again.value, hasLength(next.length));
        await files.dispose();
      },
    );
  });
  group('tournaments', () {
    forAllAsync(
      'a damaged tournament costs only itself, and nothing of a listed '
      'one throws',
      Generator((r) {
        final json = mutateJson(_tournament('b'), r).json;
        return r.chance(20)
            ? _broken(r, jsonEncode(json))
            : utf8.encode('${r.chance(5) ? '\ufeff' : ''}${jsonEncode(json)}');
      }),
      runs: 120,
      (bytes) async {
        final root = _fresh();
        for (final id in ['a', 'c']) {
          File(p.join(root.path, id, 'tournament.json'))
            ..createSync(recursive: true)
            ..writeAsStringSync(jsonEncode(_tournament(id)));
        }
        final damaged = File(p.join(root.path, 'b', 'tournament.json'))
          ..createSync(recursive: true)
          ..writeAsBytesSync(bytes);
        final files = await StoreFixture.create();
        final store = FileTournaments(
          root: root,
          support: files.support,
          documents: files.store,
        );
        final read = await store.list() as TournamentSaved<List<Tournament>>;
        read.value.forEach(_readTournament);
        expect(read.value.map((t) => t.id), containsAll(['a', 'c']));
        if (!read.value.any((t) => t.id == 'b')) {
          expect(read.warnings, hasLength(1));
        }
        expect(damaged.readAsBytesSync(), bytes);
        await files.dispose();
      },
    );
  });
  group('players', () {
    _Json person(int n) => {
      'id': 'p$n',
      'name': 'Person $n',
      'rating': 1500 + n,
      'aliases': ['P$n'],
      'chesscom': 'user$n',
      'studies': [
        {'path': '/s/$n.pgn', 'chapter': 'One'},
      ],
      'download': {
        'max': 100,
        'months': null,
        'speeds': ['blitz'],
      },
    };

    forAllAsync(
      'a damaged person or group costs only itself, and a save beside '
      'it keeps it',
      Generator((r) {
        final rows = <Object?>[for (var i = 1; i <= 3; i++) person(i)];
        final at = r.nextInt(3);
        rows[at] = r.chance(30)
            ? jsonValue(r)
            : withUnknownFields(mutateJson(rows[at], r).json, r);
        final group = {
          'format': 'chess-auto-prep/tournament@1',
          'id': 'g1',
          'name': 'Open',
          'rounds': 5,
          'entries': [
            {'person': 'p1', 'prepared': true},
          ],
        };
        return (
          rows: rows,
          at: at,
          group: r.chance(30)
              ? _broken(r, jsonEncode(group))
              : utf8.encode(jsonEncode(mutateJson(group, r).json)),
        );
      }),
      runs: 120,
      (c) async {
        final root = _fresh();
        final people = File(p.join(root.path, 'people.json'))
          ..writeAsStringSync(
            jsonEncode({
              'format': 'chess-auto-prep/people@1',
              'people': c.rows,
            }),
          );
        final group = File(p.join(root.path, 'tournaments', 'g1.json'))
          ..createSync(recursive: true)
          ..writeAsBytesSync(c.group);
        final good = File(p.join(root.path, 'tournaments', 'g2.json'))
          ..writeAsStringSync(jsonEncode({'id': 'g2', 'name': 'Club'}));
        final store = PlayerFiles(root);
        final read = await store.read();
        for (final player in read.players) {
          readAll([
            player.search,
            player.accounts,
            player.studies,
            player.files,
          ]);
          readAll([player.unreadFields, player.text('rating'), player.names]);
        }
        for (final g in read.groups) {
          readAll([
            g.name,
            g.date,
            g.rounds,
            g.study,
            g.entries,
            g.contains('p1'),
          ]);
        }
        expect(read.groups.map((g) => g.id), contains('g2'));
        for (final (i, row) in c.rows.indexed) {
          if (i == c.at) continue;
          final shown = read.players.where((p) => sameJson(p.fields, row));
          expect(shown, hasLength(1));
        }
        // Another person is edited; the damaged one is not touched.
        final other = read.players.firstWhere(
          (p) => sameJson(p.fields, c.rows[(c.at + 1) % 3]),
        );
        await store.savePlayer(other.edited({'notes': 'n'}), expected: other);
        final after = (jsonDecode(people.readAsStringSync()) as Map)['people'];
        expect(sameJson((after as List)[c.at], c.rows[c.at]), isTrue);
        expect(group.readAsBytesSync(), c.group);
        expect(good.existsSync(), isTrue);
      },
    );

    test('groups that cannot be listed leave the players readable', () async {
      final root = _fresh();
      File(p.join(root.path, 'people.json')).writeAsStringSync(
        jsonEncode({
          'people': [person(1)],
        }),
      );
      final groups = Directory(p.join(root.path, 'tournaments'))..createSync();
      await Process.run('chmod', ['000', groups.path]);
      final read = await PlayerFiles(root).read();
      await Process.run('chmod', ['755', groups.path]);
      expect(read.players.map((p) => p.name), ['Person 1']);
      expect(read.warnings, hasLength(1));
    }, skip: Platform.isWindows ? 'chmod' : false);
  });
}
