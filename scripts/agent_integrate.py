#!/usr/bin/env python3
"""Land a tested task on main as one commit, then remove its worktree and branch.

  agent_integrate.py --message FILE   from the task's worktree
  agent_integrate.py --verify         is main the same here and on GitHub?

FILE is the commit message: a title that says what changed for the person using
the app, a blank line, then why. The task's own commits stay out of main.
Analyze and lint run first; the tests the change needs are the task's to run.
"""
import argparse
from contextlib import contextmanager
import fcntl
import os
from pathlib import Path
import re
import subprocess

from agent_worktree import (
    MAIN, branch_name, fetch_main, git_text, is_ancestor, main_checkout, push_branch,
    verify_handoff,
)

TITLE_LIMIT = 100
# What a checkpoint is called, not what a change is.
CHECKPOINT = re.compile(r'^(merge|wip|checkpoint|squash|fixup|update|fix(es)?|changes)\b[\s!:.]*$'
                        r'|^(merge (branch|remote)|wip\b|checkpoint\b|squash!|fixup!)', re.I)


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


def checked_message(text: str) -> str:
    """[text] as a commit message, or why main should not have it."""
    lines = text.strip().splitlines()
    title = lines[0].strip() if lines else ''
    if len(title.split()) < 3 or CHECKPOINT.search(title):
        raise RuntimeError(f'“{title}” does not say what changed; main has one commit a task')
    if len(title) > TITLE_LIMIT:
        raise RuntimeError(f'The title is {len(title)} characters; {TITLE_LIMIT} at most, '
                           'the rest goes below a blank line')
    if len(lines) > 1 and lines[1].strip():
        raise RuntimeError('Leave a blank line between the title and the rest')
    return text.strip() + '\n'


def verify_main(checkout: Path) -> None:
    if branch_name(checkout) != MAIN:
        raise RuntimeError(f'{checkout} is no longer on {MAIN}')
    head = git_text(checkout, 'rev-parse', 'HEAD')
    remote = git_text(
        checkout, 'ls-remote', '--exit-code', 'origin', f'refs/heads/{MAIN}',
    ).split()[0]
    if remote != head:
        raise RuntimeError(
            f'{MAIN} here ({head[:8]}) and on GitHub ({remote[:8]}) differ; '
            'git pull, or land the task again')
    print(f'{MAIN} is at {head[:8]} here and on GitHub: {checkout}')
    dirty = git_text(checkout, 'status', '--porcelain')
    if dirty:
        print(f'Uncommitted edits in {checkout} stay as they are; they are not on GitHub:')
        print(dirty)


def check(task: Path) -> None:
    """main always analyzes and lints clean, so nothing lands without both."""
    script = task / 'scripts/ci.sh'
    if not script.is_file():
        return
    env = {**os.environ, 'CHESS_PREP_JOB_WAIT': os.environ.get('CHESS_PREP_JOB_WAIT', '1800')}
    if subprocess.run([str(script), 'analyze', 'lint'], cwd=task, env=env).returncode != 0:
        raise RuntimeError('Analyze or lint failed, or no job slot came free; nothing landed')


def landed_as(checkout: Path, head: str) -> str | None:
    """The commit of main that holds exactly the files of the task at [head]."""
    base = git_text(checkout, 'merge-base', MAIN, head)
    tree = git_text(checkout, 'rev-parse', f'{head}^{{tree}}')
    if head == base or tree == git_text(checkout, 'rev-parse', f'{base}^{{tree}}'):
        raise RuntimeError('The task changes nothing; there is nothing to land')
    for line in git_text(checkout, 'log', '--format=%H %T', f'{base}..{MAIN}').splitlines():
        commit, its_tree = line.split()
        if its_tree == tree:
            return commit
    return None


def squash(checkout: Path, head: str, message: str) -> str:
    """One commit on main with the files of [head]. Nothing moves yet."""
    remote = fetch_main(checkout)
    current = git_text(checkout, 'rev-parse', 'HEAD')
    # Both are looked at before either moves: another machine pushes here too.
    for name, commit in ((f'origin/{MAIN}', remote), (MAIN, current)):
        if commit is not None and not is_ancestor(checkout, commit, head):
            raise RuntimeError(
                f'{name} has commits this task does not. Merge {name} into the task '
                'worktree, resolve there, rerun relevant checks, commit/push, then retry')
    if remote is not None and is_ancestor(checkout, current, remote):
        current = remote
    return subprocess.run(
        ['git', 'commit-tree', f'{head}^{{tree}}', '-p', current, '-F', '-'],
        cwd=checkout, input=message, text=True, capture_output=True, check=True,
    ).stdout.strip()


def advance(checkout: Path, commit: str) -> None:
    """Move main to [commit] here and on GitHub."""
    if not is_ancestor(checkout, commit, git_text(checkout, 'rev-parse', 'HEAD')):
        # Git refuses overlapping worktree/index changes. Never stash, reset,
        # or overwrite ignored files to make a merge succeed.
        run(checkout, 'merge', '--quiet', '--ff-only', '--no-autostash',
            '--no-overwrite-ignore', commit)
    try:
        run(checkout, 'push', '--quiet', 'origin', f'HEAD:refs/heads/{MAIN}')
    except subprocess.CalledProcessError as exc:
        raise RuntimeError(
            f'Task is on {MAIN} here but could not be pushed to GitHub. '
            'Keep both worktrees and retry; do not force-push or undo it',
        ) from exc
    verify_main(checkout)


def remove_task(checkout: Path, task: Path, branch: str) -> None:
    """Delete the landed task's worktree and branches; main holds all its files."""
    steps = (
        ('worktree', 'remove', str(task)),
        # -D: git cannot tell that the one commit on main holds these.
        ('branch', '-D', branch),
        ('push', '--quiet', 'origin', '--delete', branch),
    )
    for step in steps:
        result = subprocess.run(['git', *step], cwd=checkout, capture_output=True, text=True)
        if result.returncode != 0:
            print(f'Task is on {MAIN}, but cleanup stopped at `git {" ".join(step)}`: '
                  f'{result.stderr.strip()}')
            return
    print(f'Removed task worktree {task} and branch {branch} (here and on GitHub)')


def integrate(task: Path, message: str, keep: bool = False) -> None:
    task = task.resolve()
    message = checked_message(message)
    branch = branch_name(task)
    if branch is None or not branch.startswith('codex/'):
        raise RuntimeError('Run from a clean, pushed codex/* task worktree')
    verify_handoff(task)
    head = git_text(task, 'rev-parse', 'HEAD')
    checkout = main_checkout(task)
    if landed_as(checkout, head) is None:
        check(task)
    with integration_lock(checkout):
        if branch_name(checkout) != MAIN:
            raise RuntimeError(f'The {MAIN} checkout changed branches; retry after checking it')
        verify_handoff(task)
        if git_text(task, 'rev-parse', 'HEAD') != head:
            raise RuntimeError('The task changed during its checks; land it again')
        # A landing whose push failed is there already.
        commit = landed_as(checkout, head) or squash(checkout, head, message)
        advance(checkout, commit)
        print(f'Landed as {git_text(checkout, "log", "-1", "--format=%h %s", commit)}')
        if keep:
            # The next landing starts after this one.
            run(task, 'merge', '--quiet', '--no-edit', commit)
            push_branch(task, branch)
        else:
            remove_task(checkout, task, branch)


def main():
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--message', type=Path, metavar='FILE',
                        help='file with the commit message main gets')
    parser.add_argument('--verify', action='store_true',
                        help=f'only check that {MAIN} is the same here and on GitHub')
    parser.add_argument('--keep', action='store_true',
                        help='keep the task worktree and branch after landing')
    args = parser.parse_args()
    task = Path.cwd()
    if args.verify:
        checkout = main_checkout(task)
        with integration_lock(checkout):
            verify_main(checkout)
    elif args.message is None:
        parser.error('--message FILE is needed: what changed, for the person using the app')
    else:
        integrate(task, args.message.read_text(), keep=args.keep)


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, OSError, subprocess.CalledProcessError) as exc:
        raise SystemExit(f'agent-integrate: {exc}') from exc
