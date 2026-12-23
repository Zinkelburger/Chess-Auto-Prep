# Start, land, publish

| Branch | What it is | What moves it |
|---|---|---|
| `dev` | All finished work, the same on every machine and on GitHub | `scripts/agent_integrate.py` |
| `codex/<task>` | One task, in a worktree of its own | its own commits |
| `main` | What is published: one squashed commit per publish | `scripts/agent_publish.py`, when the owner asks |

The owner's checkout is on `dev`, so what lands is what they open. Do not open
PRs unless asked. `git pull` on `dev` brings in another machine's work.

## Start

`python3 scripts/agent_worktree.py <task-name>` fetches `dev` from GitHub and
branches from it, or from `dev` here when that is ahead or GitHub cannot be
reached. If each has commits the other lacks it says so: merge `origin/dev`
into `dev` first.

## Land

1. Run the checks the change calls for in the task worktree, commit and push.
   Checkpoint commits are fine. Landing runs no tests for you.
2. Run `python3 scripts/agent_integrate.py` there. It takes one landing at a
   time, looks at `dev` on GitHub and here, and moves neither when either has
   commits the task lacks. Otherwise it fast-forwards both, checks they agree,
   and deletes the worktree and branch here and on GitHub. `--keep` retains
   them. Nothing is deleted when landing or the push fails; run it again.
3. When it reports that `dev` moved, merge the branch it names into the task,
   resolve there, rerun the affected checks and push before retrying.
4. Unfinished edits in the owner's checkout are carried through when they do
   not overlap. When they do, git refuses: do not stash, commit, discard or
   overwrite them. Name the paths and leave the task pushed.
5. Report the commit, the checks and where to see the change. A running desktop
   app does not change with its source: it must be rebuilt. Only launch a
   visible preview when asked.

`python3 scripts/agent_integrate.py --verify` checks at any time that `dev` is
the same here and on GitHub. Never force-push `dev` to hide a difference.

A machine whose working branch is still called `main` is moved once, keeping
its commits and unfinished edits:

```sh
git branch -m main dev && git fetch && git branch -u origin/dev && git pull
```

## Publish, only when the owner asks

`main` gets one squashed commit per publish; the owner does not want the
development history in it. Never rewrite what is already published.

1. Land everything first, a version change included, as a commit of its own.
2. Write the commit message to a file: what players get, in plain words. Then
   `python3 scripts/agent_publish.py prepare <name> --message <file>` squashes
   `dev` onto `main` in the worktree `publish-<name>` and pushes that branch.
3. There, run `scripts/ci.sh tools preflight` on that exact commit (the release
   workflow runs both). Fix a failure on `dev` and prepare again; a publish
   changed by hand is refused.
4. `python3 scripts/agent_publish.py push` from that worktree moves `main` on
   GitHub and records the publish in `dev`. Work may land on `dev` meanwhile;
   it waits for the next publish.

Publishing makes no download. A release is the tag `v<version in pubspec.yaml>`
on the published commit, pushed only when the owner asks for a release.

## Checks and releases

GitHub release CI runs for `v*` tag pushes only. Development
branches, backups and PRs do not trigger it. The tag workflow runs all builds,
tests and artifact checks before publishing in the same run. Do not add a
separate rehearsal branch or require a rehearsal before releasing. Releases
require passing tests, offline-tool, integration and engine gates. The
`windows-check` branch is a focused Windows setup diagnostic on Server 2022 and
2025 and publishes nothing. Use focused local checks for routine development.

Tests gate releases on behavior, not a line-coverage percentage. Coverage is
optional diagnostic output (`scripts/ci.sh test --coverage`); there is no floor.
Release Dart gates retain SDK, formatting, analysis and expanded test logs
in `flutter-quality-results`, with a first-failure summary. Before tagging the
final committed candidate, run `scripts/ci.sh preflight` in its clean checkout
using the SDK in `.fvmrc`; the tag push runs the complete platform pipeline
automatically. See [release checks](../../README.md#development-and-release-checks).

## Leftovers

Landing cleans up its own task. Remove other worktrees only when they are clean,
unused and their branch is already in `dev` on GitHub; use `git branch -d`, and
delete the branch on GitHub last.
