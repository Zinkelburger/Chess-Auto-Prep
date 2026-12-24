---
name: run-chess-auto-prep
description: Build, run, drive and screenshot Chess Auto Prep on Linux. Uses a private headless display and test data by default; also owns focused local checks through the bounded job runner.
---

# Run Chess Auto Prep

Use `scripts/app_driver.py` from the task's own worktree. The `.agents` and
`.claude` driver entrypoints forward to this one implementation.

```
python3 scripts/app_driver.py start
python3 scripts/app_driver.py dump
python3 scripts/app_driver.py tap tooltip="App settings"
python3 scripts/app_driver.py type text="example" key=field-key
python3 scripts/app_driver.py scroll text="Section" dy=400
python3 scripts/app_driver.py show text="Section"           # until it is in sight
python3 scripts/app_driver.py drag x=540 y=400 dx=-120   # press, move, release
python3 scripts/app_driver.py press Escape
python3 scripts/app_driver.py resize 1440x900
python3 scripts/app_driver.py textscale 1.25             # the desktop's text size
python3 scripts/app_driver.py ss settings
python3 scripts/app_driver.py reload
python3 scripts/app_driver.py status
python3 scripts/app_driver.py stop
```

`start` is headless: a private Xvfb display, a separate session bus and app
instance, and an isolated profile for config, databases, cache and Documents.
The status prints the profile; place any needed PGNs or test fixtures there.
It neither copies nor uses the user's saved accounts and databases. `ss` saves
a PNG from Flutter's layer tree; inspect the returned image after UI changes.
`start --visible` uses a real window only for requested demos or native desktop
behavior that needs testing. It still uses the isolated profile.

The window opens at 1280x720 with text at 100%; `start --size 1440x900
--text-scale 1.25` opens it otherwise. The text size is GNOME's own setting in
the profile, which reaches the app the way a user's does.

To see the whole app rather than one screen, or to look for what a change broke
elsewhere, run the walkthrough. It pictures every mode at five sizes from the
steps in `scripts/app_walkthrough_steps.txt`, on a fresh profile each time, and
writes an index naming every step that failed, logged an error or stalled:

```
python3 scripts/app_walkthrough.py --out build/walkthrough --only "Study,Players"
```

`--only` renews those pictures and keeps the rest of the folder and its index.
It fills the profile from `test/fixtures/walkthrough`, or with `--documents DIR`
and `--support DIR` from copies of those folders; pictures of real data stay out
of the repository. A size takes about six minutes and holds a slot. Add a step
when a change adds a screen; `--here` tries steps on the app already running.

`start --offline` gives the app its own network namespace with loopback only:
the display, the VM service and the session bus still work, nothing else is
reachable. Use it to see what a screen says when a service cannot be answered,
after a normal `start` has warmed the build — a cold build inside the namespace
cannot fetch packages. `unshare` around the driver would not do this: the app
runs in a user-manager unit, not as a child of the caller.

To judge speed, use `start --profile`: a debug build is several times slower.
It has no `ss` and no `reload`. `stalls` prints every pause of the window's
isolate since it was last asked (`over=` milliseconds, 50 by default) and the
memory in use; `wait text="…"` prints the milliseconds from the last tap or
typing until that target is shown (`gone=true` until it is not); `settle=false`
on `tap` or `type` returns at once instead of waiting for the screen to rest.

The default target is the production app, `lib/main.dart`.
`--target` accepts a Dart entrypoint inside the selected source checkout. The
same headless display, isolated profile and bounded runner still apply. Stop the
current preview before changing entrypoints; `status` records the active target.

Driver state is per checkout. Work in your own worktree so another task cannot
navigate or stop your app. `start --src DIR` builds a specific checkout and
`start --worktree` creates a fresh HEAD snapshot; neither resets an existing
worktree. Prefer your own worktree when testing changes. `reload` and `restart`
operate only on that source tree. `log n=40` reads the tail of its log.

Builds, tests and the running test app share the bounded runner: two jobs per
machine, two CPUs and 8 GiB per job, 16 GiB combined. A running preview holds
one slot and its checkout reservation until stopped. Stop it before testing
that same checkout. Old exclusive-lock jobs finish before new jobs enter.

Targets can use exact `text=`, `tooltip=`, `key=`, `field=` or `x= y=`;
`index=N` disambiguates. Use `dump` instead of guessing coordinates. Hidden
routes may briefly appear during an animation; settle and inspect again.
`restart` resets in-memory app state but keeps the isolated profile.

```
scripts/ci.sh analyze lint
scripts/ci.sh test test/path_test.dart
scripts/ci.sh integration                 # real desktop app on private display
scripts/ci.sh with -- COMMAND             # bounded arbitrary heavy command
scripts/ci.sh status
```

GitHub CI runs only for releases, as defined in [the Git guide](../../../docs/agents/git.md).
A full local suite on every commit is not required; choose focused checks and
report their results. If display setup is
missing, run `scripts/setup_agent_display.sh`. Never fall back to a visible
window or an uncapped command to work around a failed launcher.
