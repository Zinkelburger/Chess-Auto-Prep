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
        self.dev = self.root / 'dev checkout'
        self.task = self.root / 'task checkout'
        self.remote = self.root / 'remote.git'
        git(self.root, 'init', '--bare', str(self.remote))
        git(self.root, 'init', '-b', 'main', str(self.dev))
        git(self.dev, 'config', 'user.name', 'Agent Test')
        git(self.dev, 'config', 'user.email', 'agent@example.invalid')
        for name in ('task.txt', 'user.txt'):
            (self.dev / name).write_text('base\n')
        git(self.dev, 'add', '.')
        git(self.dev, 'commit', '-m', 'base')
        self.base = git(self.dev, 'rev-parse', 'HEAD')
        git(self.dev, 'remote', 'add', 'origin', str(self.remote))
        git(self.dev, 'push', '-u', 'origin', 'main')
        git(self.dev, 'switch', '-c', 'dev')
        git(self.dev, 'push', '-u', 'origin', 'dev')
        git(self.dev, 'worktree', 'add', '-b', 'codex/task', str(self.task))
        self.commit(self.task, 'task.txt', 'task change\n')
        git(self.task, 'push', '-u', 'origin', 'HEAD')
        self.head = git(self.task, 'rev-parse', 'HEAD')

    def commit(self, checkout, path, content):
        (checkout / path).write_text(content)
        git(checkout, 'add', path)
        git(checkout, 'commit', '-m', path)

    def integrate(self, *args):
        return subprocess.run(
            [sys.executable, str(SCRIPT), *args], cwd=self.task,
            text=True, capture_output=True,
        )

    def remote_head(self, branch):
        return git(self.remote, 'rev-parse', f'refs/heads/{branch}')

    def test_lands_here_and_on_github_and_never_publishes(self):
        (self.dev / 'user.txt').write_text('unfinished user edit\n')
        (self.dev / 'untracked.txt').write_text('unfinished new file\n')
        result = self.integrate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(git(self.dev, 'rev-parse', 'HEAD'), self.head)
        self.assertEqual(self.remote_head('dev'), self.head)
        self.assertEqual(self.remote_head('main'), self.base)
        self.assertEqual((self.dev / 'task.txt').read_text(), 'task change\n')
        self.assertEqual((self.dev / 'user.txt').read_text(), 'unfinished user edit\n')
        self.assertEqual((self.dev / 'untracked.txt').read_text(), 'unfinished new file\n')
        self.assertIn('they are not on GitHub', result.stdout)
        self.assertFalse(self.task.exists())
        self.assertNotIn('codex/task', git(self.dev, 'branch', '--list', 'codex/task'))
        self.assertEqual(git(self.remote, 'branch', '--list', 'codex/task'), '')

    def test_keep_leaves_task_and_retry_is_safe(self):
        result = self.integrate('--keep')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(self.task.exists())
        self.assertEqual(self.remote_head('codex/task'), self.head)
        self.assertEqual(self.integrate('--keep').returncode, 0)
        self.assertEqual(self.integrate('--verify').returncode, 0)
        self.assertEqual(self.integrate().returncode, 0)
        self.assertFalse(self.task.exists())

    def test_overlapping_dev_edit_is_not_stashed_or_overwritten(self):
        (self.dev / 'task.txt').write_text('unfinished overlapping edit\n')
        result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(git(self.dev, 'rev-parse', 'HEAD'), self.base)
        self.assertEqual((self.dev / 'task.txt').read_text(), 'unfinished overlapping edit\n')
        self.assertEqual(git(self.dev, 'stash', 'list'), '')
        self.assertEqual(self.remote_head('main'), self.base)

    def test_ignored_file_in_dev_is_not_overwritten(self):
        (self.dev / '.git/info/exclude').write_text('ignored.txt\n')
        (self.dev / 'ignored.txt').write_text('user ignored file\n')
        (self.task / 'ignored.txt').write_text('new tracked file\n')
        git(self.task, 'add', '-f', 'ignored.txt')
        git(self.task, 'commit', '-m', 'track file')
        git(self.task, 'push')
        result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.dev / 'ignored.txt').read_text(), 'user ignored file\n')
        self.assertEqual(git(self.dev, 'rev-parse', 'HEAD'), self.base)

    def test_advanced_dev_requires_integration_and_retest_in_task(self):
        self.commit(self.dev, 'other.txt', 'another completed task\n')
        advanced = git(self.dev, 'rev-parse', 'HEAD')
        result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('dev has commits this task does not', result.stderr)
        self.assertEqual(git(self.dev, 'rev-parse', 'HEAD'), advanced)
        git(self.task, 'merge', '--no-edit', 'dev')
        git(self.task, 'push')
        result = self.integrate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.dev / 'other.txt').read_text(), 'another completed task\n')
        self.assertEqual(self.remote_head('main'), self.base)
        self.assertFalse(self.task.exists())

    def test_push_from_another_machine_is_merged_before_anything_moves(self):
        git(self.task, 'switch', '-c', 'codex/other')
        self.commit(self.task, 'remote-only.txt', 'remote development\n')
        ahead = git(self.task, 'rev-parse', 'HEAD')
        git(self.task, 'push', 'origin', 'HEAD:refs/heads/dev')
        git(self.task, 'switch', 'codex/task')
        self.commit(self.task, 'user.txt', 'more work\n')
        git(self.task, 'push')
        result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('origin/dev has commits this task does not', result.stderr)
        self.assertTrue(self.task.exists())
        self.assertEqual(git(self.dev, 'rev-parse', 'HEAD'), self.base)
        self.assertEqual(self.remote_head('dev'), ahead)
        git(self.task, 'merge', '--no-edit', 'origin/dev')
        git(self.task, 'push')
        result = self.integrate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.dev / 'remote-only.txt').read_text(), 'remote development\n')
        self.assertEqual(self.remote_head('dev'), git(self.dev, 'rev-parse', 'HEAD'))
        self.assertEqual(self.remote_head('main'), self.base)

    def test_refused_push_keeps_the_task_and_can_be_retried(self):
        hook = self.remote / 'hooks/pre-receive'
        hook.write_text('#!/bin/sh\nexit 1\n')
        hook.chmod(0o755)
        result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('could not be pushed to GitHub', result.stderr)
        self.assertTrue(self.task.exists())
        self.assertEqual(self.remote_head('dev'), self.base)
        hook.unlink()
        self.assertEqual(self.integrate().returncode, 0)
        self.assertEqual(self.remote_head('dev'), self.head)

    def test_dirty_task_and_concurrent_integration_are_rejected(self):
        (self.task / 'task.txt').write_text('not tested or committed\n')
        result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('uncommitted', result.stderr)
        (self.task / 'task.txt').write_text('task change\n')
        with (self.dev / '.git/agent-integration.lock').open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            result = self.integrate()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Another integration is running', result.stderr)
        self.assertEqual(git(self.dev, 'rev-parse', 'HEAD'), self.base)


if __name__ == '__main__':
    unittest.main()
