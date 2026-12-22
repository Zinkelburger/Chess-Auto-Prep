// Laws of the update and of the Lichess account over a GitHub and a Lichess
// that answer badly, late, or after the player has changed their mind.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/features/settings/app_updates.dart';
import 'package:chess_auto_prep/features/settings/lichess_account.dart';
import 'package:chess_auto_prep/net/github_releases.dart';
import 'package:chess_auto_prep/net/lichess_login.dart';
import 'package:chess_auto_prep/storage/lichess_token.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/storage/update_files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../support/gen/json_gen.dart';
import '../../support/gen/reply_gen.dart';
import '../../support/props.dart';
import '../../support/scripted_login.dart';
import '../../support/scripted_releases.dart';

void main() {
  group('an update', _updateLaws);
  group('the Lichess account', _accountLaws);
}

// ------------------------------------------------------------------ update

const _asset = 'chess-auto-prep-v1.17.0-linux.zip';
const _assetUrl =
    'https://github.com/$updateRepository/releases/download/v1.17.0/$_asset';

typedef _Served = ({Reply release, Reply file, bool damaged});

/// GitHub's own release JSON, with the values an attacker or a broken
/// mirror would change.
Reply _releaseReply(Rand r) {
  if (r.chance(15)) return noAnswer(r, jsonEncode(releaseJson()));
  var json =
      releaseJson(
            suffixes: r.pick([
              ['linux.zip'],
              ['linux.zip', 'windows-setup.exe'],
            ]),
          )
          as Object?;
  if (r.chance(40)) {
    final (path, values) = r.pick<(List<Object>, List<Object?>)>([
      (
        ['tag_name'],
        [
          'v1.17.0/../../../x',
          'v99999999999999999999999.0.0',
          'v1.0.0',
          '..',
          'latest',
        ],
      ),
      (['assets', 0, 'name'], ['../$_asset', '/etc/x', '$_asset.exe', '']),
      (
        ['assets', 0, 'browser_download_url'],
        [
          'https://example.com/$_asset',
          _assetUrl.replaceFirst('https', 'http'),
          '$_assetUrl?x=1',
          'file:///etc/passwd',
        ],
      ),
      (['assets', 0, 'digest'], ['', 'sha256:${'0' * 64}', 'sha1:abc', null]),
      (['assets', 0, 'size'], [0, -1, 4, 6, 1 << 40]),
      (['assets', 0, 'state'], ['starter', null]),
    ]);
    json = atPath(json, path, (_) => r.pick(values));
  } else if (r.chance(50)) {
    json = mutateJson(json, r).json;
  }
  return Reply.text('release', jsonEncode(json));
}

Reply _fileReply(Rand r) => r.chance(35)
    ? const Reply('the file', releaseBytes)
    : r.pick([
        noAnswer(r, 'xxxxx'),
        const Reply('other bytes', [1, 2, 3, 4, 6]),
        const Reply('too short', [1, 2, 3]),
        const Reply('too long', [1, 2, 3, 4, 5, 6]),
        Reply('cut', releaseBytes, dropsAfter: r.nextInt(5)),
        Reply.text('a page', strangerPages.first),
      ]);

void _updateLaws() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('update-fuzz-'));
  tearDown(() => root.deleteSync(recursive: true));

  forAllAsync(
    'is kept only when it is the file the release names',
    Generator<_Served>(
      (r) => (release: _releaseReply(r), file: _fileReply(r), damaged: true),
    ),
    runs: 150,
    (c) async {
      final asked = <http.BaseRequest>[];
      final home = root.createTempSync('case-');
      final settings = SettingsStore();
      final client = replying(
        (request) => request.url.host == 'api.github.com' ? c.release : c.file,
        asked: asked,
      );
      final updates = AppUpdates((
        releases: GitHubReleases(client),
        folder: UpdateFolder(Directory(p.join(home.path, 'updates'))),
        installer: portableInstaller(home),
        version: () async => '1.16.1',
        automatic: false,
        openPage: (_) async => true,
        showFolder: (_) {},
      ), settings: settings);
      await updates.start();
      await updates.check(automatic: true);
      await updates.retry();

      final files = home
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => !p.isWithin(p.join(home.path, 'app'), f.path));
      for (final file in files) {
        expect(p.basename(file.path), _asset);
        expect(p.isWithin(p.join(home.path, 'updates'), file.path), isTrue);
        expect(file.readAsBytesSync(), releaseBytes);
      }
      for (final request in asked) {
        if (request.url.host == 'api.github.com') continue;
        expect('${request.url}', _assetUrl);
      }
      expect(asked.length, lessThanOrEqualTo(4));
      switch (updates.status) {
        case UpdateDownloaded(:final payload):
          expect(files.map((f) => f.path), [payload.path]);
        case CheckingForUpdate() || UpdateDownloading() || UpdateArming():
          fail('left hanging: ${updates.status}');
        default:
          expect(files, isEmpty);
      }
      updates.dispose();
      settings.dispose();
    },
  );
}

// ----------------------------------------------------------------- account

enum _Do { logIn, back, decline, lose, cancel, good, bad, logOut, reload }

/// Accounts and what the row shows, by the token.
String? _shown(LichessAccountState state) => switch (state.status) {
  SignedIn(:final account) => account.token,
  _ => null,
};

void _accountLaws() {
  forAllAsync(
    'shows the account that is saved, whatever was tried and in '
    'whatever order',
    listOf(choice(_Do.values), max: 14),
    runs: 300,
    (commands) async {
      LichessAccount? saved;
      var made = 0;
      final login = ScriptedLogin();
      final state = LichessAccountState(
        login: login,
        read: () async => saved,
        write: (account) async {
          await Future<void>.delayed(Duration.zero);
          saved = account;
          return true;
        },
      );
      await state.load();
      LoggedIn next() =>
          LoggedIn(LichessGrant(token: 'lip_${++made}', username: 'tester'));
      void answer(LoginOutcome outcome) {
        if (login.waiting) login.browserBack(outcome);
      }

      for (final command in commands) {
        switch (command) {
          case _Do.logIn:
            unawaited(state.logIn());
          case _Do.back:
            answer(next());
          case _Do.decline:
            answer(const LoginFailed(LoginProblem.denied));
          case _Do.lose:
            answer(const LoginFailed(LoginProblem.unreachable));
          case _Do.cancel:
            unawaited(state.cancel());
          case _Do.good:
            login.tokenOutcome = next();
            unawaited(state.useToken('typed'));
          case _Do.bad:
            login.tokenOutcome = const LoginFailed(LoginProblem.tokenRejected);
            unawaited(state.useToken('typed'));
          case _Do.logOut:
            unawaited(state.logOut());
          case _Do.reload:
            unawaited(state.load());
        }
        await pumpEventQueue(times: 8);
        if (login.waiting) {
          expect(state.status, isA<Connecting>(), reason: '$command');
        } else {
          expect(_shown(state), saved?.token, reason: '$command');
        }
      }
      state.dispose();
    },
  );
}
