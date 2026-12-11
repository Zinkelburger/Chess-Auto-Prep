#!/usr/bin/env python3
"""The Stockfish pins hold on any machine: the engine is what is checked,
never the gzip container, whose bytes depend on the local zlib."""
import contextlib
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import struct
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
import fetch_assets  # noqa: E402
import test_bughouse_engine  # noqa: E402
import package_macos_stockfish  # noqa: E402

ENGINE = b'\x7fELF stockfish' * 1000


def packed(level):
    """The same engine packed the way another machine's zlib might."""
    return gzip.compress(ENGINE, compresslevel=level, mtime=0)


def mac_engine(arm=1024, pointer=1056, network=b'pinned NNUE network'):
    """Tiny Mach-O with the same cross-slice offset contract as Stockfish 19."""
    data = bytearray(arm + 128)
    struct.pack_into('>II', data, 0, 0xCAFEBABE, 2)
    struct.pack_into('>5I', data, 8, 0x01000007, 3, 64, 768, 6)
    struct.pack_into('>5I', data, 28, 0x0100000C, 0, arm, 128, 6)
    struct.pack_into('<8I', data, 64, 0xFEEDFACF, 0x01000007, 3, 2, 2, 96, 0, 0)
    struct.pack_into('<II16s4Q4I', data, 96, 0x19, 72, b'__DATA',
                     0x1000, 768, 0, 768, 3, 3, 0, 0)
    names = b'\0_gUniversalNNUEOffset\0_gUniversalNNUESize\0'
    struct.pack_into('<6I', data, 168, 2, 24, 320, 2, 352, len(names))
    struct.pack_into('<2Q', data, 64 + 256, pointer, len(network))
    struct.pack_into('<IBBHQ', data, 64 + 320, 1, 0xF, 1, 0, 0x1100)
    struct.pack_into('<IBBHQ', data, 64 + 336, 23, 0xF, 1, 0, 0x1108)
    data[64 + 352:64 + 352 + len(names)] = names
    data[arm + 32:arm + 32 + len(network)] = network
    return bytes(data)


class MacLayoutTest(unittest.TestCase):
    def test_signer_relocation_rebases_the_network_pointer(self):
        original = mac_engine()
        signed = mac_engine(arm=4096)
        repaired = package_macos_stockfish.repair_network_offset(original, signed)
        self.assertEqual(repaired, mac_engine(arm=4096, pointer=4128))
        self.assertEqual(package_macos_stockfish.repair_network_offset(original, repaired), repaired)

    def test_network_corruption_and_truncation_are_rejected(self):
        for signed in (mac_engine(network=b'broken NNUE network'), mac_engine()[:-16]):
            with self.subTest(signed=signed[-25:]), self.assertRaises(RuntimeError):
                package_macos_stockfish.repair_network_offset(mac_engine(), signed)


class LockTest(unittest.TestCase):
    """Every Stockfish entry in the committed lock pins its engine."""

    def test_every_stockfish_entry_pins_the_engine_not_the_container(self):
        lock = json.loads((ROOT / 'tools/assets.lock.json').read_text())
        for name in fetch_assets.STOCKFISH_TARGETS:
            with self.subTest(name=name):
                entry = lock[name]
                self.assertRegex(entry['payload_sha256'], r'^[0-9a-f]{64}$')
                self.assertNotIn('output_sha256', entry)

    def test_both_macos_entries_pin_the_one_universal_binary(self):
        lock = json.loads((ROOT / 'tools/assets.lock.json').read_text())
        self.assertEqual(lock['stockfish-macos-arm64']['payload_sha256'],
                         lock['stockfish-macos-x86_64']['payload_sha256'])


class FetcherTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.dest = self.root / 'assets/executables/stockfish-linux.gz'
        self.dest.parent.mkdir(parents=True)
        patcher = mock.patch.object(fetch_assets, 'REPO_ROOT', self.root)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.lock = {'stockfish-linux': {
            'payload_sha256': hashlib.sha256(ENGINE).hexdigest()}}

    def current(self):
        with contextlib.redirect_stdout(io.StringIO()):
            return fetch_assets.dest_is_current('stockfish-linux', self.dest, self.lock)

    def test_an_engine_packed_by_another_zlib_is_current(self):
        for level in (1, 6, 9):
            with self.subTest(level=level):
                self.dest.write_bytes(packed(level))
                self.assertTrue(self.current())

    def test_another_engine_or_a_broken_file_is_not(self):
        self.dest.write_bytes(gzip.compress(b'another engine', mtime=0))
        self.assertFalse(self.current())
        self.dest.write_bytes(b'not a gzip stream')
        self.assertFalse(self.current())
        self.dest.write_bytes(packed(9)[:-8])  # no CRC and size trailer
        self.assertFalse(self.current())

    def test_check_reports_a_wrong_engine(self):
        self.dest.write_bytes(gzip.compress(b'another engine', mtime=0))
        with contextlib.redirect_stdout(io.StringIO()):
            problems = fetch_assets.check_stockfish(['stockfish-linux'], self.lock)
        self.assertEqual(problems, ['stockfish-linux'])
        self.dest.write_bytes(packed(1))
        with contextlib.redirect_stdout(io.StringIO()):
            problems = fetch_assets.check_stockfish(['stockfish-linux'], self.lock)
        self.assertEqual(problems, [])


class BughouseLockTest(unittest.TestCase):
    """The app's bughouse engine is Hivemind 3, pinned per platform; the
    tools' older Hivemind is pinned apart and never fetched by default."""

    def setUp(self):
        self.lock = json.loads((ROOT / 'tools/assets.lock.json').read_text())

    def test_every_platform_pins_the_release_binary_it_unpacks(self):
        for name, spec in fetch_assets.BUGHOUSE_TARGETS.items():
            with self.subTest(name=name):
                entry = self.lock[name]
                self.assertEqual(entry['url'], f'{spec["base"]}/{spec["asset"]}')
                self.assertRegex(entry['payload_sha256'], r'^[0-9a-f]{64}$')
                # A bare binary: what is downloaded is what the app unpacks.
                self.assertEqual(entry['source_sha256'], entry['payload_sha256'])
                self.assertNotIn('output_sha256', entry)

    def test_upstream_builds_where_they_run_and_the_portable_fork_elsewhere(self):
        targets = fetch_assets.BUGHOUSE_TARGETS
        upstream, portable = fetch_assets.HIVEMIND3_UPSTREAM, fetch_assets.HIVEMIND3_PORTABLE
        self.assertEqual({name: spec['base'] for name, spec in targets.items()}, {
            'bughouse-linux': portable,
            'bughouse-windows': upstream,
            'bughouse-macos-arm64': upstream,
            'bughouse-macos-x86_64': portable,
        })
        # One engine version everywhere, and a release page for each source.
        for spec in targets.values():
            self.assertIn(fetch_assets.HIVEMIND3_TAG, spec['asset'])
        self.assertIn(fetch_assets.HIVEMIND3_TAG, portable)
        self.assertEqual(fetch_assets.release_page(upstream),
                         f'https://github.com/aminwoo/hivemind/releases/tag/{fetch_assets.HIVEMIND3_TAG}')

    def test_each_file_is_installed_under_the_name_the_app_looks_for(self):
        names = {name: fetch_assets.manifest_key(spec['dest'])
                 for name, spec in fetch_assets.BUGHOUSE_TARGETS.items()}
        # HivemindInstall.installedName, lib/engines/hivemind_install.dart.
        self.assertEqual(names, {
            'bughouse-linux': 'hivemind3-linux',
            'bughouse-windows': 'hivemind3-windows.exe',
            'bughouse-macos-arm64': 'hivemind3-macos',
            'bughouse-macos-x86_64': 'hivemind3-macos',
        })
        self.assertEqual(fetch_assets.known_manifest_keys(), set(names.values()))

    def test_what_former_engines_left_is_swept_and_the_new_files_are_not(self):
        stale = set(fetch_assets.STALE_BUGHOUSE_FILES)
        self.assertIn('hypebeast-linux.gz', stale)
        self.assertIn('bughouse-cd8cceab93fe.nnue.gz', stale)
        self.assertIn('hivemind.onnx.gz', stale)
        for spec in fetch_assets.BUGHOUSE_TARGETS.values():
            self.assertNotIn(Path(spec['dest']).name, stale)

    def test_the_tools_hivemind_is_fetched_only_when_named_and_never_into_the_bundle(self):
        self.assertFalse(any(n.startswith('hivemind') for n in fetch_assets.resolve_targets(None)))
        self.assertEqual(fetch_assets.resolve_targets(['hivemind']),
                         [fetch_assets.hivemind_host_target()])
        for spec in fetch_assets.HIVEMIND_TARGETS.values():
            for _member, dest in (spec['engine'], spec['runtime']):
                self.assertTrue(dest.startswith('tools/hivemind-engine/'), dest)
        for name in fetch_assets.HIVEMIND_TARGETS:
            self.assertIn(f'{name}:engine', self.lock)
            self.assertIn(f'{name}:runtime', self.lock)
        self.assertIn('hivemind-network', self.lock)


class BughouseFetchTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.assets = self.root / 'assets/bughouse'
        self.assets.mkdir(parents=True)
        for name, value in (('REPO_ROOT', self.root), ('BUGHOUSE_ASSETS', self.assets),
                            ('BUGHOUSE_MANIFEST', self.assets / 'manifest.json')):
            patcher = mock.patch.object(fetch_assets, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        self.engine = b'\x7fELF hivemind' * 100
        self.digest = hashlib.sha256(self.engine).hexdigest()
        self.lock = {
            'bughouse-linux': {'payload_sha256': self.digest,
                               'uncompressed_bytes': len(self.engine)},
        }

    def install(self):
        fetch_assets.write_gz(self.engine, self.assets / 'hivemind3-linux.gz')
        fetch_assets.write_manifest({
            'hivemind3-linux': fetch_assets.manifest_entry(len(self.engine), self.digest),
        })

    def problems(self):
        with contextlib.redirect_stdout(io.StringIO()):
            return fetch_assets.check_bughouse(['bughouse-linux'], self.lock)

    def test_a_good_install_passes_and_a_wrong_manifest_does_not(self):
        self.install()
        self.assertEqual(self.problems(), [])
        manifest = json.loads((self.assets / 'manifest.json').read_text())
        manifest['hivemind3-linux']['bytes'] += 1
        (self.assets / 'manifest.json').write_text(json.dumps(manifest))
        self.assertEqual(self.problems(), ['manifest'])

    def test_former_engine_files_fail_the_check_until_a_fetch_removes_them(self):
        self.install()
        kept = self.assets / 'notes.gz'
        kept.write_bytes(b'not ours')
        for old in ('hivemind.onnx.gz', 'hypebeast-linux.gz', 'bughouse-cd8cceab93fe.nnue.gz'):
            (self.assets / old).write_bytes(b'old')
        self.assertEqual(sorted(self.problems()),
                         ['bughouse-cd8cceab93fe.nnue.gz', 'hivemind.onnx.gz', 'hypebeast-linux.gz'])
        with contextlib.redirect_stdout(io.StringIO()):
            fetch_assets.remove_stale_bughouse()
        self.assertEqual(self.problems(), [])
        self.assertTrue(kept.exists(), 'only the known former names are removed')
        self.assertTrue((self.assets / 'hivemind3-linux.gz').exists())

    def test_the_manifest_forgets_files_no_longer_shipped(self):
        (self.assets / 'manifest.json').write_text(json.dumps({
            'hypebeast-linux': {'bytes': 1, 'sha256': 'a' * 64},
            'bughouse-cd8cceab93fe.nnue': {'bytes': 2, 'sha256': 'b' * 64},
            'hivemind3-windows.exe': {'bytes': 3, 'sha256': 'c' * 64},
        }))
        self.install()
        manifest = json.loads((self.assets / 'manifest.json').read_text())
        # Another platform's engine in the same checkout keeps its record.
        self.assertEqual(set(manifest), {'hivemind3-linux', 'hivemind3-windows.exe'})

    def test_the_release_checksum_file_must_name_the_asset(self):
        def published(text):
            def stream(url, dest):
                dest.write_text(text)
                return 'text/plain'
            with mock.patch.object(fetch_assets, '_stream', stream), \
                    contextlib.redirect_stdout(io.StringIO()):
                return fetch_assets.published_sha256('https://example.invalid/releases/download/v1',
                                                     'hivemind-linux')
        self.assertEqual(published(f'{self.digest}  hivemind-linux\n'), self.digest)
        self.assertEqual(published(f'{self.digest} *hivemind-linux\n'), self.digest)
        for bad in (f'{self.digest}  another-file\n', 'not a checksum\n', ''):
            with self.subTest(bad=bad):
                with self.assertRaises(SystemExit):
                    published(bad)

    def test_a_worktree_link_is_replaced_never_written_through(self):
        main = self.root / 'main'
        main.mkdir()
        (main / 'manifest.json').write_text('{"hivemind.onnx": {"bytes": 1, "sha256": "x"}}')
        (main / 'hivemind-linux.gz').write_bytes(b'main checkout engine')
        (self.assets / 'manifest.json').symlink_to(main / 'manifest.json')
        (self.assets / 'hivemind-linux.gz').symlink_to(main / 'hivemind-linux.gz')
        with contextlib.redirect_stdout(io.StringIO()):
            fetch_assets.remove_stale_bughouse()
        self.install()
        self.assertFalse((self.assets / 'manifest.json').is_symlink())
        self.assertFalse((self.assets / 'hivemind-linux.gz').exists())
        self.assertEqual((main / 'hivemind-linux.gz').read_bytes(), b'main checkout engine')
        self.assertIn('hivemind.onnx', (main / 'manifest.json').read_text())
        self.assertEqual(set(json.loads((self.assets / 'manifest.json').read_text())),
                         {'hivemind3-linux'})

    def test_a_write_uses_its_own_temporary_name_and_sweeps_stale_ones(self):
        dest = self.assets / 'hivemind3-linux.gz'
        stale = self.assets / '.hivemind3-linux.gz.dead1234.tmp'
        old_fixed = self.assets / 'hivemind3-linux.gz.tmp'
        fresh = self.assets / '.hivemind3-linux.gz.alive567.tmp'
        for path in (stale, old_fixed, fresh):
            path.write_bytes(b'partial')
        hour_ago = fetch_assets.time.time() - fetch_assets.STALE_TEMP_SECONDS - 5
        os.utime(stale, (hour_ago, hour_ago))
        os.utime(old_fixed, (hour_ago, hour_ago))
        fetch_assets.write_replacing(dest, b'engine')
        self.assertEqual(dest.read_bytes(), b'engine')
        self.assertFalse(stale.exists())
        self.assertFalse(old_fixed.exists())
        self.assertTrue(fresh.exists(), 'another fetch may still be writing it')

    def test_a_failed_write_leaves_no_temporary_file(self):
        dest = self.assets / 'hivemind3-linux.gz'
        with mock.patch.object(Path, 'replace', side_effect=OSError('disk full')):
            with self.assertRaises(OSError):
                fetch_assets.write_replacing(dest, b'engine')
        self.assertEqual(list(self.assets.glob('*.tmp')) + list(self.assets.glob('.*.tmp')), [])


class BughouseDepsTest(unittest.TestCase):
    """`deps` proves a binary or fails: one it could not check is no proof."""

    def deps(self, notes, all_=False):
        def audit(name):
            note = notes[name]
            if isinstance(note, Exception):
                raise note
            return note
        args = mock.Mock(all=all_)
        with mock.patch.object(test_bughouse_engine, 'audit_target', audit), \
                mock.patch.object(test_bughouse_engine, 'host_target', lambda: 'bughouse-macos-x86_64'), \
                mock.patch.object(test_bughouse_engine, 'TARGETS', {n: {} for n in notes}), \
                contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return test_bughouse_engine.cmd_deps(args)

    def test_the_host_platform_must_be_checked(self):
        self.assertEqual(self.deps({'bughouse-macos-x86_64': ['x86_64: links only /usr/lib/libSystem.B.dylib']}), 0)
        # The other architecture's build, or nothing fetched: not proven.
        self.assertEqual(self.deps({'bughouse-macos-x86_64': [
            'skipped: assets/bughouse/hivemind3-macos.gz holds the bughouse-macos-arm64 build']}), 1)
        self.assertEqual(self.deps({'bughouse-macos-x86_64': [
            'skipped: assets/bughouse/hivemind3-macos.gz not fetched']}), 1)

    def test_all_passes_over_platforms_not_fetched_but_needs_one(self):
        self.assertEqual(self.deps({'bughouse-linux': ['links only glibc: libc.so.6'],
                                    'bughouse-windows': ['skipped: not fetched']}, all_=True), 0)
        self.assertEqual(self.deps({'bughouse-linux': ['skipped: not fetched']}, all_=True), 1)
        self.assertEqual(self.deps({'bughouse-linux': test_bughouse_engine.Failure('dynamic')},
                                   all_=True), 1)


class BughouseLinuxAuditTest(unittest.TestCase):
    """The Linux build may need glibc, and none newer than the app promises."""

    def audit(self, needed, strings=b''):
        with mock.patch.object(test_bughouse_engine, 'elf_dependencies',
                               lambda data: (test_bughouse_engine.ELF_X86_64, '/lib64/ld', needed)):
            return test_bughouse_engine.audit_binary('bughouse-linux', strings)

    def test_the_newest_glibc_symbol_is_read_as_a_version_not_as_text(self):
        data = b'\0GLIBC_2.2.5\0GLIBC_2.27\0GLIBC_2.4\0GLIBCXX_3.4.30\0'
        self.assertEqual(test_bughouse_engine.newest_glibc(data), (2, 27))
        self.assertIsNone(test_bughouse_engine.newest_glibc(b'no versions here'))

    def test_glibc_up_to_the_promised_version_passes(self):
        notes = self.audit(['libc.so.6', 'libm.so.6'], b'\0GLIBC_2.28\0GLIBC_2.17\0')
        self.assertEqual(notes[0], 'links only glibc: libc.so.6, libm.so.6')
        self.assertIn('2.28', notes[1])

    def test_a_newer_glibc_or_another_library_fails(self):
        with self.assertRaisesRegex(test_bughouse_engine.Failure, 'needs glibc 2.38'):
            self.audit(['libc.so.6'], b'\0GLIBC_2.38\0')
        with self.assertRaisesRegex(test_bughouse_engine.Failure, r'libstdc\+\+\.so\.6'):
            self.audit(['libc.so.6', 'libstdc++.so.6'], b'\0GLIBC_2.17\0')

    def test_the_promise_is_the_apps(self):
        dart = (ROOT / 'lib/engines/hivemind_install.dart').read_text()
        major, minor = test_bughouse_engine.MIN_GLIBC
        self.assertIn(f'static const minGlibc = ({major}, {minor});', dart)


class MacPackagingTest(unittest.TestCase):
    """The Xcode build phase, with codesign stood in: only its check runs."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root / 'tools').mkdir()
        (self.root / 'assets/executables').mkdir(parents=True)
        (self.root / 'tools/package_macos_stockfish.py').write_bytes(
            (ROOT / 'tools/package_macos_stockfish.py').read_bytes())
        self.engine = mac_engine()
        self.pinned = hashlib.sha256(self.engine).hexdigest()

    def build(self, archs, host, *, arm64_pin=None, x86_pin=None, repack=False, unstable=False):
        lock = {'stockfish-macos-arm64': {'payload_sha256': arm64_pin or self.pinned},
                'stockfish-macos-x86_64': {'payload_sha256': x86_pin or self.pinned}}
        (self.root / 'tools/assets.lock.json').write_text(json.dumps(lock))
        runner = self.root / 'run.py'
        runner.write_text(
            'import platform, runpy, subprocess, sys\n'
            f'platform.machine = lambda: {host!r}\n'
            'from pathlib import Path\n'
            'signs = 0\n'
            'def codesign(args, **kwargs):\n'
            '    global signs\n'
            '    if "--force" in args:\n'
            '        signs += 1\n'
            f'        if signs == 1 and {repack!r}:\n'
            f'            Path(args[-1]).write_bytes({mac_engine(arm=4096)!r})\n'
            f'        if signs == 2 and {unstable!r}:\n'
            f'            Path(args[-1]).write_bytes({mac_engine(arm=8192, pointer=4128)!r})\n'
            '    Path("sign-count").write_text(str(signs))\n'
            'subprocess.run = codesign\n'
            f'runpy.run_path({str(self.root / "tools/package_macos_stockfish.py")!r},'
            " run_name='__main__')\n")
        env = {**os.environ, 'TARGET_BUILD_DIR': str(self.root / 'out'),
               'CONTENTS_FOLDER_PATH': 'App.app/Contents'}
        env.pop('ARCHS', None)
        if archs is not None:
            env['ARCHS'] = archs
        return subprocess.run([sys.executable, str(runner)], env=env, cwd=self.root,
                              capture_output=True, text=True)

    def helper(self):
        return self.root / 'out/App.app/Contents/Helpers/stockfish-macos'

    def test_an_engine_packed_by_this_runners_zlib_is_accepted(self):
        (self.root / 'assets/executables/stockfish-macos.gz').write_bytes(gzip.compress(self.engine, compresslevel=1))
        result = self.build('x86_64', 'arm64')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.helper().read_bytes(), self.engine)

    def test_repacked_helper_is_repaired_and_signed_again(self):
        (self.root / 'assets/executables/stockfish-macos.gz').write_bytes(gzip.compress(self.engine))
        result = self.build('x86_64', 'x86_64', repack=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.helper().read_bytes(), mac_engine(arm=4096, pointer=4128))
        self.assertEqual((self.root / 'sign-count').read_text(), '2')

    def test_a_signer_that_keeps_moving_the_network_is_rejected(self):
        (self.root / 'assets/executables/stockfish-macos.gz').write_bytes(gzip.compress(self.engine))
        result = self.build('x86_64', 'x86_64', repack=True, unstable=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('did not stabilize', result.stderr)

    def test_the_built_architecture_decides_not_the_host(self):
        (self.root / 'assets/executables/stockfish-macos.gz').write_bytes(gzip.compress(self.engine, compresslevel=9))
        wrong = '0' * 64
        self.assertEqual(self.build('x86_64', 'arm64', arm64_pin=wrong).returncode, 0)
        self.assertNotEqual(self.build('arm64', 'arm64', arm64_pin=wrong).returncode, 0)
        self.assertNotEqual(self.build(None, 'arm64', arm64_pin=wrong).returncode, 0)

    def test_a_different_engine_is_refused(self):
        (self.root / 'assets/executables/stockfish-macos.gz').write_bytes(
            gzip.compress(b'another engine', mtime=0))
        result = self.build('arm64', 'arm64')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('does not match', result.stderr)
        self.assertFalse(self.helper().exists())


if __name__ == '__main__':
    unittest.main()
