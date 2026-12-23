#!/usr/bin/env python3
"""Publish dev to main as one squashed commit. Only when the owner asks.

  agent_publish.py prepare NAME --message FILE   squash dev in a worktree of its own
  agent_publish.py push                          from that worktree, once its checks pass

`push` moves main on GitHub to the tested commit and records it in dev, so the
next publish starts from it. It makes no release: a v* tag does that.
"""
import argparse
from pathlib import Path
import re
import subprocess

from agent_integrate import advance, integration_lock, run
from agent_worktree import (
    DEV, ROOT, WORKTREES, branch_name, dev_checkout, fetch_dev, git_text, is_ancestor,
    prepare, push_branch, verify_handoff,
)

MAIN = 'refs/heads/main'


def published(checkout: Path) -> str:
    run(checkout, 'fetch', '--quiet', 'origin', '+refs/heads/main:refs/remotes/origin/main')
    return git_text(checkout, 'rev-parse', '--verify', 'refs/remotes/origin/main')


def start(name: str, message: Path) -> None:
    if not re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9_-]*', name):
        raise RuntimeError('Give the publish a simple name, such as jan-04')
    checkout = dev_checkout(ROOT)
    snapshot = git_text(checkout, 'rev-parse', 'HEAD')
    if fetch_dev(checkout) != snapshot:
        raise RuntimeError(f'{DEV} here and on GitHub differ; git pull or land first')
    base = published(checkout)
    if not is_ancestor(checkout, base, snapshot):
        raise RuntimeError(f'main has commits {DEV} does not; merge origin/main in a task first')
    target = WORKTREES / f'publish-{name}'
    branch = f'codex/publish-{name}'
    run(checkout, 'worktree', 'add', '-b', branch, str(target), base)
    # main is an ancestor of dev, so the squash is dev's files exactly.
    run(target, 'merge', '--squash', '--quiet', snapshot)
    run(target, 'commit', '--quiet', '-F', str(message.resolve()))
    push_branch(target, branch)
    prepare(target, checkout)
    print(f'Next, in {target}: scripts/ci.sh tools preflight, then '
          'python3 scripts/agent_publish.py push')


def snapshot_of(checkout: Path, head: str) -> str:
    """The commit of dev whose files are exactly those of [head]."""
    tree = git_text(checkout, 'rev-parse', f'{head}^{{tree}}')
    for line in git_text(checkout, 'log', '--format=%H %T', f'refs/heads/{DEV}').splitlines():
        commit, its_tree = line.split()
        if its_tree == tree:
            return commit
    raise RuntimeError(f'This commit is not a squash of {DEV}: land the change on {DEV} first')


def push(task: Path) -> None:
    branch = branch_name(task)
    if branch is None or not branch.startswith('codex/publish-'):
        raise RuntimeError('Run from the worktree `agent_publish.py prepare` made')
    verify_handoff(task)
    head = git_text(task, 'rev-parse', 'HEAD')
    checkout = dev_checkout(task)
    with integration_lock(checkout):
        snapshot_of(checkout, head)
        if not is_ancestor(checkout, published(checkout), head):
            raise RuntimeError('main moved on GitHub; prepare the publish again')
        run(checkout, 'push', 'origin', f'{head}:{MAIN}')
        print(f'Published {head[:8]} as main')
        current = git_text(checkout, 'rev-parse', 'HEAD')
        if is_ancestor(checkout, head, current):
            advance(checkout, current)
            return
        # dev already holds every change in it, so only the history is joined.
        merged = git_text(checkout, 'commit-tree', f'{current}^{{tree}}', '-p', current,
                          '-p', head, '-m', f'Record the publish {head[:8]}')
        advance(checkout, merged)


def main():
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    steps = parser.add_subparsers(dest='step', required=True)
    first = steps.add_parser('prepare')
    first.add_argument('name')
    first.add_argument('--message', type=Path, required=True, help='file with the commit message')
    steps.add_parser('push')
    args = parser.parse_args()
    if args.step == 'prepare':
        start(args.name, args.message)
    else:
        push(Path(git_text(Path.cwd(), 'rev-parse', '--show-toplevel')))


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError) as exc:
        raise SystemExit(f'agent-publish: {exc}') from exc
