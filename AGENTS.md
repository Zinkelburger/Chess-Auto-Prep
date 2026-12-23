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
- Debug from evidence: reproduce the failure and find its cause before
  changing code. A change that only hides the symptom is not a fix.

## Branches: dev is the work, main is what is published

Two names, meaning the same on every machine and on GitHub:

- `dev`: all finished work. The owner's own checkout is on it.
- `main`: the published version. It moves only when the owner asks to publish.

1. **Start**: `python3 scripts/agent_worktree.py <task-name>` gives the task its
   own worktree and `codex/*` branch from the newest `dev`.
2. **Land**: `python3 scripts/agent_integrate.py` from that worktree puts tested,
   pushed work on `dev` here and on GitHub, then deletes the worktree and branch
   (`--keep` when more work there is planned). No PR or approval is needed. Work
   on a task branch alone is not finished: report when it is on `dev`.
3. **Publish**, only when asked: `python3 scripts/agent_publish.py`.

Read [Start, land, publish](docs/agents/git.md) before landing or publishing.

## Work safely

- Use one worktree per editing task:
  `python3 scripts/agent_worktree.py <task-name>`.
  It pushes the task branch before work.
- Prepare an existing agent-created worktree with
  `python3 scripts/agent_worktree.py --prepare . --assets-from /path/to/main-checkout`.
- Keep all worktrees and detached snapshots on disk, including tests, previews
  and bisects. Never build in `/tmp` or another RAM-backed filesystem; the
  bounded runner rejects RAM-backed checkouts and temporary build storage.
- Never reset another checkout, change another agent's unfinished edits, or
  kill its jobs. If the environment is unfamiliar or a command fails, run
  `scripts/doctor.sh --quiet` and address findings relevant to your task.
- Run heavy commands through `scripts/ci.sh` or `scripts/ci.sh with -- COMMAND`.
  If queued, do independent work; use `scripts/ci.sh status` to inspect jobs.
  Do not bypass failed containment or submit duplicate jobs.
- App checks use `python3 scripts/app_driver.py start` with headless display
  and disposable data. Keep fixtures in the profile reported by the driver;
  never use the user's real databases for automatic checks.
  Use `--visible` only for an explicit demo or necessary native desktop check.
  Missing Xvfb: run `scripts/setup_agent_display.sh`, never fall back to visible.

## Verify and hand off

- Choose checks that exercise the change. For code changes, run
  `scripts/ci.sh analyze lint` and relevant tests before committing;
  e.g. `scripts/ci.sh test test/path_test.dart`. Format only changed Dart files.
  For instructions/docs-only changes, run `scripts/ci.sh lint` and check links.
- For visible changes, use the `run-chess-auto-prep` skill and inspect a
  screenshot from the headless app. Stop your preview before testing its tree.
- GitHub CI runs only for `v*` release tags; see [git.md](docs/agents/git.md).
  Use focused local checks; a full local suite before each commit is not required.
- Before stopping, waiting for later or reporting completion, commit all
  intended files and push. Push checkpoint commits during long tasks.
- Keep useful commits; never rewrite `dev` or `main`, and never commit on
  either directly. A version change is a commit of its own on `dev`.
- Before handing off, run `python3 scripts/agent_worktree.py --verify .`.
  It must confirm a clean tree and the exact HEAD on the remote. Report the
  branch, commit SHA, checks (including failures/skips) and branch dependencies.
- When `dev` moved, merge it into the task branch, resolve there and retest.
  Never stash or reset someone else's edits, and never force-push. Check with
  `python3 scripts/agent_integrate.py --verify` that `dev` is the same here and
  on GitHub. If unfinished edits in the owner's checkout block landing, name the
  paths, keep the task pushed and say it is not on `dev` yet.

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
