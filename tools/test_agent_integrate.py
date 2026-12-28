#!/usr/bin/env python3
"""Exercise local integration against disposable repos and a real bare remote."""
import fcntl
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / 'scripts/agent_integrate.py'

MESSAGE = 'F-pawn moves can be typed\n\nF waits for the next letter.\n'


def git(checkout, *args):
    return subprocess.check_output(
        ['git', *args], cwd=checkout, text=True, stderr=subprocess.PIPE,
    ).strip()


class AgentIntegrateTests(unittest.TestCase):
    def setUp(self):
        # Branch-backed fixture worktrees must also be outside /tmp.
        self.temp = tempfile.TemporaryDirectory(dir=ROOT.parent)
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.main = self.root / 'main checkout'
        self.task = self.root / 'task checkout'
        self.remote = self.root / 'remote.git'
        git(self.root, 'init', '--bare', str(self.remote))
        git(self.root, 'init', '-b', 'main', str(self.main))
        git(self.main, 'config', 'user.name', 'Agent Test')
        git(self.main, 'config', 'user.email', 'agent@example.invalid')
        for name in ('task.txt', 'user.txt'):
            (self.main / name).write_text('base\n')
        git(self.main, 'add', '.')
        git(self.main, 'commit', '-m', 'base')
        self.base = git(self.main, 'rev-parse', 'HEAD')
        git(self.main, 'remote', 'add', 'origin', str(self.remote))
        git(self.main, 'push', '-u', 'origin', 'main')
        git(self.main, 'worktree', 'add', '-b', 'codex/task', str(self.task))
        self.commit(self.task, 'task.txt', 'task change\n')
        git(self.task, 'push', '-u', 'origin', 'HEAD')
        self.message = self.root / 'message'
        self.message.write_text(MESSAGE)

    def commit(self, checkout, path, content):
        (checkout / path).write_text(content)
        git(checkout, 'add', path)
        git(checkout, 'commit', '-m', path)

    def integrate(self, *args):
        return subprocess.run(
            [sys.executable, str(SCRIPT), '--message', str(self.message), *args],
            cwd=self.task, text=True, capture_output=True,
        )

    def assert_one_commit(self, parent):
        head = git(self.main, 'rev-parse', 'HEAD')
        self.assertEqual(git(self.main, 'log', '-1', '--format=%P'), parent)
        self.assertEqual(git(self.main, 'log', '-1', '--format=%B'), MESSAGE.strip())
        self.assertEqual(self.remote_head('main'), head)
        return head

    def remote_head(self, branch):
        return git(self.remote, 'rev-parse', f'refs/heads/{branch}')

    def test_lands_as_one_commit_here_and_on_github(self):
        self.commit(self.task, 'task.txt', 'second thoughts\n')
        git(self.task, 'push')
        (self.main / 'user.txt').write_text('unfinished user edit\n')
        (self.main / 'untracked.txt').write_text('unfinished new file\n')
        result = self.integrate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_one_commit(self.base)
        self.assertEqual((self.main / 'task.txt').read_text(), 'second thoughts\n')
        self.assertEqual((self.main / 'user.txt').read_text(), 'unfinished user edit\n')
        self.assertEqual((self.main / 'untracked.txt').read_text(), 'unfinished new file\n')
        self.assertIn('they are not on GitHub', result.stdout)
        self.assertFalse(self.task.exists())
        self.assertEqual(git(self.main, 'branch', '--list', 'codex/task'), '')
        self.assertEqual(git(self.remote, 'branch', '--list', 'codex/task'), '')

    def test_keep_leaves_task_ready_for_the_next_landing(self):
        self.assertEqual(self.integrate('--keep').returncode, 0)
        first = self.assert_one_commit(self.base)
        self.assertEqual(self.integrate('--verify').returncode, 0)
        self.assertIn('nothing to land', self.integrate('--keep').stderr)
        self.commit(self.task, 'task.txt', 'more\n')
        git(self.task, 'push')
        result = self.integrate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_one_commit(first)
        self.assertFalse(self.task.exists())

    def test_message_must_say_what_changed(self):
        for text in ('', 'WIP', 'Fix', "Merge branch 'x' into y", 'wip on the new tabs',
                     'x ' * 60, 'Title of the change\nand no blank line\n'):
            self.message.write_text(text)
            result = self.integrate()
            self.assertNotEqual(result.returncode, 0, text)
            self.assertNotIn('Traceback', result.stderr)
        self.assertEqual(self.remote_head('main'), self.base)
        self.assertTrue(self.task.exists())

    def test_failing_checks_land_nothing(self):
        (self.task / 'scripts').mkdir()
        script = self.task / 'scripts/ci.sh'
        script.write_text('#!/bin/sh\necho "$@" > ../asked\nexit 1\n')
        script.chmod(0o755)
        git(self.task, 'add', '.')
        git(self.task, 'commit', '-m', 'a check')
        git(self.task, 'push')
        result = self.integrate()
        self.assertIn('nothing landed', result.stderr)
        self.assertEqual((self.root / 'asked').read_text(), 'analyze lint\n')
        self.assertEqual(self.remote_head('main'), self.base)
        script.write_text('#!/bin/sh\nexit 0\n')
        git(self.task, 'commit', '-am', 'passes')
        git(self.task, 'push')
        self.assertEqual(self.integrate().returncode, 0)
        self.assert_one_commit(self.base)

    def test_overlapping_edit_in_main_is_not_stashed_or_overwritten(self):
        (self.main / 'task.txt').write_text('unfinished overlapping edit\n')
        result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(git(self.main, 'rev-parse', 'HEAD'), self.base)
        self.assertEqual((self.main / 'task.txt').read_text(), 'unfinished overlapping edit\n')
        self.assertEqual(git(self.main, 'stash', 'list'), '')
        self.assertEqual(self.remote_head('main'), self.base)
        self.assertTrue(self.task.exists())

    def test_ignored_file_in_main_is_not_overwritten(self):
        (self.main / '.git/info/exclude').write_text('ignored.txt\n')
        (self.main / 'ignored.txt').write_text('user ignored file\n')
        (self.task / 'ignored.txt').write_text('new tracked file\n')
        git(self.task, 'add', '-f', 'ignored.txt')
        git(self.task, 'commit', '-m', 'track file')
        git(self.task, 'push')
        result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.main / 'ignored.txt').read_text(), 'user ignored file\n')
        self.assertEqual(git(self.main, 'rev-parse', 'HEAD'), self.base)

    def test_advanced_main_requires_integration_and_retest_in_task(self):
        self.commit(self.main, 'other.txt', 'another completed task\n')
        advanced = git(self.main, 'rev-parse', 'HEAD')
        result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('main has commits this task does not', result.stderr)
        self.assertEqual(git(self.main, 'rev-parse', 'HEAD'), advanced)
        git(self.task, 'merge', '--no-edit', 'main')
        git(self.task, 'push')
        result = self.integrate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.main / 'other.txt').read_text(), 'another completed task\n')
        self.assert_one_commit(advanced)
        self.assertFalse(self.task.exists())

    def test_push_from_another_machine_is_merged_before_anything_moves(self):
        git(self.task, 'switch', '-c', 'codex/other')
        self.commit(self.task, 'remote-only.txt', 'remote development\n')
        ahead = git(self.task, 'rev-parse', 'HEAD')
        git(self.task, 'push', 'origin', 'HEAD:refs/heads/main')
        git(self.task, 'switch', 'codex/task')
        self.commit(self.task, 'user.txt', 'more work\n')
        git(self.task, 'push')
        result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('origin/main has commits this task does not', result.stderr)
        self.assertTrue(self.task.exists())
        self.assertEqual(git(self.main, 'rev-parse', 'HEAD'), self.base)
        self.assertEqual(self.remote_head('main'), ahead)
        git(self.task, 'merge', '--no-edit', 'origin/main')
        git(self.task, 'push')
        result = self.integrate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.main / 'remote-only.txt').read_text(), 'remote development\n')
        self.assert_one_commit(ahead)

    def test_refused_push_keeps_the_task_and_can_be_retried(self):
        hook = self.remote / 'hooks/pre-receive'
        hook.write_text('#!/bin/sh\nexit 1\n')
        hook.chmod(0o755)
        result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('could not be pushed to GitHub', result.stderr)
        self.assertTrue(self.task.exists())
        self.assertEqual(self.remote_head('main'), self.base)
        hook.unlink()
        self.assertEqual(self.integrate().returncode, 0)
        self.assert_one_commit(self.base)
        self.assertFalse(self.task.exists())

    def test_dirty_task_and_concurrent_integration_are_rejected(self):
        (self.task / 'task.txt').write_text('not tested or committed\n')
        result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('uncommitted', result.stderr)
        (self.task / 'task.txt').write_text('task change\n')
        with (self.main / '.git/agent-integration.lock').open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Another integration is running', result.stderr)
        self.assertEqual(git(self.main, 'rev-parse', 'HEAD'), self.base)


if __name__ == '__main__':
    unittest.main()
