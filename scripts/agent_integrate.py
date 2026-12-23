#!/usr/bin/env python3
"""Land a tested task on dev, here and on GitHub, then remove its worktree and branch.

main, the published version, is never touched here: see agent_publish.py.
"""
import argparse
from contextlib import contextmanager
import fcntl
from pathlib import Path
import subprocess

from agent_worktree import (
    DEV, branch_name, dev_checkout, fetch_dev, git_text, is_ancestor, verify_handoff,
)


def run(checkout: Path, *args: str) -> None:
    subprocess.run(['git', *args], cwd=checkout, check=True)


@contextmanager
def integration_lock(checkout: Path):
    common = Path(git_text(checkout, 'rev-parse', '--path-format=absolute', '--git-common-dir'))
    with (common / 'agent-integration.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise RuntimeError('Another integration is running; retry after it finishes') from exc
        yield


def verify_dev(checkout: Path) -> None:
    if branch_name(checkout) != DEV:
        raise RuntimeError(f'{checkout} is no longer on {DEV}')
    head = git_text(checkout, 'rev-parse', 'HEAD')
    remote = git_text(
        checkout, 'ls-remote', '--exit-code', 'origin', f'refs/heads/{DEV}',
    ).split()[0]
    if remote != head:
        raise RuntimeError(
            f'{DEV} here ({head[:8]}) and on GitHub ({remote[:8]}) differ; '
            'git pull, or land the task again')
    print(f'{DEV} is at {head[:8]} here and on GitHub: {checkout}')
    dirty = git_text(checkout, 'status', '--porcelain')
    if dirty:
        print(f'Uncommitted edits in {checkout} stay as they are; they are not on GitHub:')
        print(dirty)


def remove_task(checkout: Path, task: Path, branch: str) -> None:
    """Delete the landed task's worktree and branches; dev already holds its commits."""
    steps = (
        ('worktree', 'remove', str(task)),
        ('branch', '-d', branch),
        ('push', 'origin', '--delete', branch),
    )
    for step in steps:
        result = subprocess.run(['git', *step], cwd=checkout, capture_output=True, text=True)
        if result.returncode != 0:
            print(f'Task is on {DEV}, but cleanup stopped at `git {" ".join(step)}`: '
                  f'{result.stderr.strip()}')
            return
    print(f'Removed task worktree {task} and branch {branch} (here and on GitHub)')


def advance(checkout: Path, head: str) -> None:
    """Move dev to [head] here and on GitHub, or change nothing and say why."""
    remote = fetch_dev(checkout)
    current = git_text(checkout, 'rev-parse', 'HEAD')
    # Both are looked at before either moves: another machine pushes here too.
    for name, commit in ((f'origin/{DEV}', remote), (DEV, current)):
        if commit is not None and not is_ancestor(checkout, commit, head):
            if name == DEV and is_ancestor(checkout, head, commit):
                continue
            raise RuntimeError(
                f'{name} has commits this task does not. Merge {name} into the task '
                'worktree, resolve there, rerun relevant checks, commit/push, then retry')
    if is_ancestor(checkout, head, current):
        print(f'Task is already on {DEV}; checking GitHub')
    else:
        # Git refuses overlapping worktree/index changes. Never stash, reset,
        # or overwrite ignored files to make a merge succeed.
        run(checkout, 'merge', '--ff-only', '--no-autostash',
            '--no-overwrite-ignore', '--no-edit', head)
    try:
        run(checkout, 'push', 'origin', f'HEAD:refs/heads/{DEV}')
    except subprocess.CalledProcessError as exc:
        raise RuntimeError(
            f'Task is on {DEV} here but could not be pushed to GitHub. '
            'Keep both worktrees and retry; do not force-push or undo it',
        ) from exc
    verify_dev(checkout)


def integrate(task: Path, keep: bool = False) -> None:
    task = task.resolve()
    branch = branch_name(task)
    if branch is None or not branch.startswith('codex/'):
        raise RuntimeError('Run from a clean, pushed codex/* task worktree')
    verify_handoff(task)
    head = git_text(task, 'rev-parse', 'HEAD')
    checkout = dev_checkout(task)
    with integration_lock(checkout):
        if branch_name(checkout) != DEV:
            raise RuntimeError(f'The {DEV} checkout changed branches; retry after checking it')
        advance(checkout, head)
        if not keep:
            remove_task(checkout, task, branch)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--verify', action='store_true',
                        help=f'only check that {DEV} is the same here and on GitHub')
    parser.add_argument('--keep', action='store_true',
                        help='keep the task worktree and branch after landing')
    args = parser.parse_args()
    task = Path.cwd()
    if args.verify:
        checkout = dev_checkout(task)
        with integration_lock(checkout):
            verify_dev(checkout)
    else:
        integrate(task, keep=args.keep)


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError) as exc:
        raise SystemExit(f'agent-integrate: {exc}') from exc
