# Start and land

| Name | What it is | What moves it |
|---|---|---|
| `main` | All finished work, the same on every machine and on GitHub: one commit a task | `scripts/agent_integrate.py` |
| `codex/<task>` | One task, in a worktree of its own | its own commits |
| `v*` tags | What people download | the owner's request for a release |

The owner's checkout is on `main`, so what lands is what they open. Do not open
PRs unless asked. `git pull` on `main` brings in another machine's work.

## Start

`python3 scripts/agent_worktree.py <task-name>` fetches `main` from GitHub and
branches from it, or from `main` here when that is ahead or GitHub cannot be
reached. If each has commits the other lacks it says so: merge `origin/main`
into `main` first.

A worktree made some other way (`claude -w`) is made ready with
`python3 scripts/agent_worktree.py --prepare . --assets-from /path/to/main-checkout`.

## Land

1. Run the tests the change calls for in the task worktree, commit and push.
2. Write the commit message to a file outside the worktree. The title says what
   changed for the person using the app, in at most 100 characters; below a
   blank line, why, and what a later reader could not tell from the change.
   End it with your client's attribution line, if it has one.
3. Run `python3 scripts/agent_integrate.py --message FILE` there. It runs
   analyze and lint, then takes one landing at a time, looks at `main` on GitHub
   and here, and moves neither when either has commits the task lacks. Otherwise
   it adds the task to both as one commit with exactly the files you tested,
   and deletes the worktree and branch here and on GitHub. `--keep` retains
   them, ready for the next landing. Nothing is deleted when landing or the push
   fails; run it again.
4. When it reports that `main` moved, merge the branch it names into the task,
   resolve there, rerun the affected checks and push before retrying.
5. Unfinished edits in the owner's checkout are carried through when they do
   not overlap. When they do, git refuses: do not stash, commit, discard or
   overwrite them. Name the paths and leave the task pushed.
6. A running desktop app does not change with its source: say that it must be
   rebuilt. Only launch a visible preview when asked.

`python3 scripts/agent_integrate.py --verify` checks at any time that `main` is
the same here and on GitHub. Never rewrite `main` or force-push it.
GitHub refuses a force-push, a merge commit or a deletion on `main`, and any
push to `dev`. An agent told so has old scripts: pull `main` and land from there;
do not change the rules on GitHub to get past them.

Until Dec 2026 work landed on a branch `dev` and was published to `main` in
batches. Its history is the tag `archive/dev-2026-12`. A machine still on `dev`
is moved with `git fetch && git switch main && git pull`.

## Release, only when the owner asks

1. Land the version in `pubspec.yaml` as a task of its own.
2. In a worktree at that commit of `main`, run `scripts/ci.sh tools preflight`
   using the SDK in `.fvmrc`. Fix a failure as another task and start again.
3. Tag it `v<version in pubspec.yaml>` and push the tag, which runs the complete
   platform pipeline. See [release checks](../../README.md#development-and-release-checks).

GitHub release CI runs for `v*` tag pushes only. Development branches and PRs do
not trigger it. The tag workflow runs all builds,
tests and artifact checks before publishing in the same run. Do not add a
separate rehearsal branch or require a rehearsal before releasing. Releases
require passing tests, offline-tool, integration and engine gates. The
`windows-check` branch is a focused Windows setup diagnostic on Server 2022 and
2025 and publishes nothing.

Tests gate releases on behavior, not a line-coverage percentage. Coverage is
optional diagnostic output (`scripts/ci.sh test --coverage`); there is no floor.
Release Dart gates retain SDK, formatting, analysis and expanded test logs
in `flutter-quality-results`, with a first-failure summary.

## Leftovers

Landing cleans up its own task. Remove another worktree only when it is clean,
unused and its files are on `main`; delete its branch on GitHub last.
