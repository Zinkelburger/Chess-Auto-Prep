#!/usr/bin/env python3
"""Publish from disposable repos to a real bare remote."""
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'scripts'))
SPEC = importlib.util.spec_from_file_location(
    'agent_publish', ROOT / 'scripts/agent_publish.py',
)
assert SPEC is not None and SPEC.loader is not None
agent_publish = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(agent_publish)


def git(checkout, *args):
    return subprocess.check_output(
        ['git', *args], cwd=checkout, text=True, stderr=subprocess.PIPE,
    ).strip()


class AgentPublishTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(dir=ROOT.parent)
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.dev = self.root / 'dev checkout'
        self.remote = self.root / 'remote.git'
        git(self.root, 'init', '--bare', str(self.remote))
        git(self.root, 'init', '-b', 'main', str(self.dev))
        git(self.dev, 'config', 'user.name', 'Agent Test')
        git(self.dev, 'config', 'user.email', 'agent@example.invalid')
        self.commit(self.dev, 'app.txt', 'published\n')
        git(self.dev, 'remote', 'add', 'origin', str(self.remote))
        git(self.dev, 'push', '-u', 'origin', 'main')
        self.published = git(self.dev, 'rev-parse', 'HEAD')
        git(self.dev, 'branch', '-m', 'main', 'dev')
        self.commit(self.dev, 'app.txt', 'one\n')
        self.commit(self.dev, 'app.txt', 'two\n')
        git(self.dev, 'push', '-u', 'origin', 'dev')
        self.message = self.root / 'message'
        self.message.write_text('What players get\n')
        for name, value in (('ROOT', self.dev), ('WORKTREES', self.root / 'worktrees'),
                            ('prepare', lambda *_: None)):
            patcher = patch.object(agent_publish, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def commit(self, checkout, path, content):
        (checkout / path).write_text(content)
        git(checkout, 'add', path)
        git(checkout, 'commit', '-m', path)

    def remote_head(self, branch):
        return git(self.remote, 'rev-parse', f'refs/heads/{branch}')

    def prepared(self, name='one'):
        agent_publish.start(name, self.message)
        return self.root / 'worktrees' / f'publish-{name}'

    def test_publishes_one_commit_and_records_it_in_dev(self):
        task = self.prepared()
        self.assertEqual(self.remote_head('main'), self.published)
        self.commit(self.dev, 'later.txt', 'landed during the checks\n')
        git(self.dev, 'push')
        (self.dev / 'app.txt').write_text('unfinished edit\n')
        agent_publish.push(task)
        head = git(task, 'rev-parse', 'HEAD')
        self.assertEqual(self.remote_head('main'), head)
        self.assertEqual(git(self.dev, 'rev-parse', f'{head}^'), self.published)
        self.assertEqual(git(self.dev, 'show', f'{head}:app.txt'), 'two')
        self.assertEqual(self.remote_head('dev'), git(self.dev, 'rev-parse', 'HEAD'))
        git(self.dev, 'merge-base', '--is-ancestor', head, 'dev')
        self.assertEqual((self.dev / 'later.txt').read_text(), 'landed during the checks\n')
        self.assertEqual((self.dev / 'app.txt').read_text(), 'unfinished edit\n')
        (self.dev / 'app.txt').write_text('two\n')
        # The next one starts from it.
        self.assertEqual(git(self.prepared('two'), 'rev-parse', 'HEAD^'), head)

    def test_change_made_only_in_the_publish_is_refused(self):
        task = self.prepared()
        self.commit(task, 'app.txt', 'patched here\n')
        git(task, 'push')
        with self.assertRaisesRegex(RuntimeError, 'not a squash of dev'):
            agent_publish.push(task)
        self.assertEqual(self.remote_head('main'), self.published)

    def test_main_moved_meanwhile_is_not_overwritten(self):
        task = self.prepared()
        git(self.dev, 'push', 'origin', 'dev:refs/heads/main')
        moved = self.remote_head('main')
        with self.assertRaisesRegex(RuntimeError, 'main moved on GitHub'):
            agent_publish.push(task)
        self.assertEqual(self.remote_head('main'), moved)

    def test_unlanded_dev_and_other_worktrees_are_refused(self):
        self.commit(self.dev, 'app.txt', 'only here\n')
        with self.assertRaisesRegex(RuntimeError, 'differ'):
            agent_publish.start('one', self.message)
        with self.assertRaisesRegex(RuntimeError, 'prepare'):
            agent_publish.push(self.dev)
        self.assertEqual(self.remote_head('main'), self.published)


if __name__ == '__main__':
    unittest.main()
