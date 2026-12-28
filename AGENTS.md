# Chess Auto Prep

Flutter desktop app for Linux, Windows and macOS: chess preparation,
repertoires, training, player analysis and studies.

`lib/main.dart` boots the one app; production code is under `lib/`, tests
under `test/`. What each mode does is in
[the mode specs](docs/features/README.md). An older app was deleted on
2026-09-30; do not restore its code or treat its behaviour as a requirement.

## Working with the owner

- Once the owner says what they want, choose sensible details and build. Ask
  at most one question, and only when it truly blocks; never send a quiz.
- Put new capability inside the mode or panel already used for that kind of
  work; do not add a mode or top-level page unless asked. Data crunching and
  agent-driven research belong in Python/MCP tooling under `tools/`.
- [DESIGN.md](DESIGN.md) is the visual and copy specification; read it before
  changing anything the player sees.
- Fail open: a broken file or record affects only itself. Move unreadable user
  data aside and log it; never delete it and never lock the app or other work.
- Never compute expectimax or similar search values while the player browses.
  Show stored values; a missing one says so and offers a run on request.

## Work well

- Find the cause before changing anything: reproduce the failure, read the code
  and tests around it. A change that only hides the symptom is not a fix. When
  one approach has failed twice, stop and find out why.
- Do all of what was asked and nothing beside it; report what else you notice.
- Decide what would prove the change before making it: a failing test for a bug,
  a screenshot for something visible. Run the cheap check first (`analyze`
  finds in seconds what a test run finds in minutes).
- Read a check's own result, not a wrapper's exit code. Say "passes" only of the
  code as it now is. Run a failure you think is not yours on plain `main`.
- A rule that must always hold becomes a check in `scripts/`, not a paragraph.
- Use one agent, one task at a time, unless the owner asks for more.

## One branch: main

`main` is all finished work, here and on GitHub, one commit a task. What people
download is a `v*` tag, made only when the owner asks for a release.

1. **Start**: `python3 scripts/agent_worktree.py <task-name>` gives the task its
   own worktree and `codex/*` branch from the newest `main`. Commit and push
   there as often as you like; none of it shows on `main`.
2. **Land**: `python3 scripts/agent_integrate.py --message FILE` from there runs
   analyze and lint, puts the task on `main` as one commit, pushes, and deletes
   the worktree and branch. No PR or approval is needed. A task is finished when
   it is on `main`, not before.

The title in FILE says what changed for the person using the app: `F-pawn moves
can be typed`, not `Fix key handling`. Land one coherent change at a time, the
same day when you can. Read [Start and land](docs/agents/git.md) first.

## Work safely

- Keep worktrees on disk: never build in `/tmp` or another RAM-backed filesystem.
- Never commit on `main` directly, rewrite it or force-push. Never reset, stash
  or change another checkout's unfinished edits, or kill another agent's jobs.
- Run heavy commands through `scripts/ci.sh` or `scripts/ci.sh with -- COMMAND`.
  All agents share three job slots (`scripts/ci.sh status`): run long checks in
  the background with `CHESS_PREP_JOB_WAIT=1800` and do other work meanwhile.
  Do not bypass containment. If a command fails oddly, `scripts/doctor.sh --quiet`.
- App checks use `python3 scripts/app_driver.py start`: headless, with disposable
  data. Never use the user's real databases. `--visible` is only for a demo the
  owner asked for or a necessary native desktop check.

## Verify and hand off

- For code, run `scripts/ci.sh analyze lint` and the tests that exercise the
  change, e.g. `scripts/ci.sh test test/path_test.dart`; a full suite is not
  required. Format only changed Dart files. For docs only, run `scripts/ci.sh lint`.
- For visible changes, use the `run-chess-auto-prep` skill and look at a
  screenshot. Stop your preview before testing its tree.
- Before stopping, commit and push everything. If it did not land, say so and
  why; if the owner's unfinished edits block it, name the paths.
- Report what changed for the player, the commit on `main`, the checks run with
  any failure or skip, and what is left undone. Short, in plain words.

## Load only guidance relevant to the task

These are conditional reading instructions, not a request to load every link.
Before changing the matching area, read its guide if it is not already loaded.
Paths below are relative to the repository root; they also apply when a task
starts at the root and later edits a subdirectory.

| Task | Guide |
|---|---|
| Dart code (`**/*.dart`) | [Dart conventions](docs/agents/dart.md) |
| Widgets, screens, theme or UI tests | [UI conventions](docs/agents/ui.md) |
| Tools, engines, MCP, packaging or the separate web service | [Tooling map](docs/agents/tooling.md), then only the relevant skill/README |
| Changing what a mode does | Its spec under [docs/features/](docs/features/README.md) |
| Storage, recovery, ownership or cross-mode wiring | [Architecture](docs/ARCHITECTURE.md) |
| Documenting behavior/API/layout changes | [Documentation](docs/agents/documentation.md) |
| Changing agent rules, skills or their loading | [Rule maintenance](docs/agents/README.md) |

Use `chess-prep-mcp` for chess data, expectimax, tournaments and roster work;
use `bughouse-mcp` for bughouse positions or its MCP server. Their skill
instructions own the commands; do not copy tool catalogs into this file.
