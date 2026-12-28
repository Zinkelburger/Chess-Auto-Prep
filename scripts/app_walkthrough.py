#!/usr/bin/env python3
"""Walk the headless app through every mode and picture each state.

    app_walkthrough.py --out DIR [--documents DIR] [--support DIR]
                       [--sizes 1280x720,1440x900@1.5] [--only Study,Players]

The steps are app_walkthrough_steps.txt. Each size starts on a fresh profile:
the committed fixtures and, over them, copies of the named Documents and
Support folders, which are only ever read. The app runs without a network. DIR
gets a folder of pictures per size and an INDEX.md: each picture, how it was
reached, and the steps that failed, logged an error or held the window up.
`--here` walks the app already running as it stands, to try out steps.
"""
from __future__ import annotations

import argparse
import csv
import datetime
import json
import re
import shlex
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path

import agent_job
import app_driver as driver

STEPS = Path(__file__).with_name("app_walkthrough_steps.txt")
FIXTURES = driver.REPO / "test/fixtures"
# What a run copies out of --documents, and nothing else.
DOCUMENTS = ("repertoires", "studies", "pgn_collections", "opponents",
             "tactics_sets", "engine_tournaments", "games_library")
SIZES = "1280x720,1440x900,1920x1080,1440x900@1.25,1440x900@1.5"
STALL_MS = 300
ENTRY = re.compile(r"^\d{4}-\d\d-\d\dT[\d:.]+ ([IWE]) ")


class Missed(Exception):
    """A command found nothing on screen to act on."""


def call(cmd: str, **args: object) -> dict:
    answer = driver.client(cmd, {k: str(v) for k, v in args.items()})
    if "error" in answer:
        raise Missed(answer["error"].split("\n")[-1])
    return answer.get("result", answer)


@dataclass
class Step:
    section: str
    name: str
    number: int
    when: str = ""
    do: list[str] = field(default_factory=list)
    then: list[str] = field(default_factory=list)


def read_steps(text: str) -> list[Step]:
    steps: list[Step] = []
    section = ""
    for line in text.splitlines():
        words = line.strip()
        if not words or words.startswith("#"):
            continue
        if words.startswith("["):
            section = words.strip("[]")
        elif not line.startswith(" "):
            steps.append(Step(section, words, len(steps) + 1))
        elif words.startswith("when "):
            steps[-1].when = words.removeprefix("when ")
        elif words.startswith("then "):
            steps[-1].then.append(words.removeprefix("then "))
        else:
            steps[-1].do.append(words)
    return steps


def reach(cmd: str, args: dict) -> bool:
    """Does [cmd] to its target; true when that had to be scrolled to first."""
    try:
        call(cmd, **args)
        return False
    except Missed as why:
        if "no visible" not in str(why) or cmd not in ("tap", "type"):
            raise
        target = {k: v for k, v in args.items() if k in ("tooltip", "key", "field", "index") or cmd == "tap"}
        try:
            call("show", **target)
        except Missed:
            raise why from None
    call(cmd, **args)
    return True


def perform(line: str) -> bool:
    """One command of a step; true when its target was scrolled out of sight."""
    cmd, *words = shlex.split(line)
    args, plain = driver.parse_args(words)
    if cmd == "try":
        # What `type` types is its text=, not where.
        kind, value = next((k, v) for k, v in args.items()
                           if k in ("tooltip", "key", "field") or k == "text" and plain != ["type"])
        if any(i["kind"] == kind and i["value"] == value for i in call("dump")["items"]):
            return perform(line.removeprefix("try "))
    elif cmd == "mode":
        # The button after Back and Forward, whatever mode it names.
        call("tap", x=110, y=20)
        # The menu's rows, not a tab or a heading that says the same: they
        # start where its first one does.
        items = [i for i in call("dump")["items"] if i["kind"] == "text"]
        edge = next((i["rect"][0] for i in items if i["value"] == "Find a mode"), None)
        rows = [i["rect"] for i in items if i["value"] == " ".join(plain) and i["rect"][0] == edge]
        if not rows:
            raise Missed(f"no mode {plain}")
        call("tap", x=rows[-1][0], y=rows[-1][1] + rows[-1][3] / 2)
    elif cmd == "row":
        # What a list has, not the tab over it that says the same.
        rows = [i["rect"] for i in call("dump")["items"]
                if i["kind"] == "text" and i["value"] == " ".join(plain) and i["rect"][1] > 76]
        if not rows:
            raise Missed(f"no row {plain}")
        call("tap", x=rows[0][0] + 4, y=rows[0][1] + rows[0][3] / 2)
    elif cmd == "menu":
        return reach("tap", {"button": "secondary", **args})
    elif cmd == "pause":
        time.sleep(float(plain[0]))
    elif cmd == "press":
        call("press", name=plain[0])
    elif cmd == "move":
        # Typed as a player does, on whatever has the keys.
        for letter in plain[0]:
            call("press", name=letter, settle="false")
        if args.get("settle") != "false":
            call("settle")
    else:
        return reach(cmd, args)
    return False


# ---------------------------------------------------------------------------
# The profile
# ---------------------------------------------------------------------------
def fill_profile(profile: Path, documents: Path | None, support: Path | None) -> None:
    """Empties [profile] and fills it for one walk.

    `config` stays: it is where a running app reads that its Documents are the
    profile's. Without it they would be the user's own.
    """
    for folder in ("data", "state", "Documents", "Downloads"):
        shutil.rmtree(profile / folder, ignore_errors=True)
    docs, data = profile / "Documents", profile / "data/com.example.chess_auto_prep"
    data.mkdir(parents=True)

    def lay(source: Path, target: Path) -> None:
        if source.exists():
            target.mkdir(parents=True, exist_ok=True)
            subprocess.run(["cp", "-a", "--reflink=auto", f"{source}/.", str(target)], check=True)

    lay(FIXTURES / "two_game_modes_2.0.8/Documents", docs)
    players = FIXTURES / "two_player_modes_2.0.8"
    (docs / "opponents/tournaments").mkdir(parents=True)
    shutil.copyfile(players / "people.json", docs / "opponents/people.json")
    shutil.copyfile(players / "group.json", docs / "opponents/tournaments/hpbq5xix3w-1cq09ta.json")
    preferences: dict[str, object] = {"flutter.lichess_username": "me"}
    if documents:
        for name in DOCUMENTS:
            lay(documents / name, docs / name)
        for file in documents.glob("repertoire_*.csv"):
            shutil.copyfile(file, docs / file.name)
        saved = sorted((docs / "games_library").glob("chesscom_*.pgn"))
        if saved:
            preferences = {"flutter.chesscom_username": saved[0].stem.removeprefix("chesscom_")}
    # Last, so that what the steps name is always there.
    lay(FIXTURES / "walkthrough/Documents", docs)
    make_due(docs)
    # The file dialog is the desktop's, so the viewer opens its recent files.
    preferences["flutter.pgn_viewer_recent_files"] = [
        str(f) for f in sorted((docs / "pgn_collections").glob("*.pgn"))]
    if support and (support / "master_games.db").exists():
        subprocess.run(["cp", "--reflink=auto", str(support / "master_games.db"), str(data)], check=True)
    # Half of this machine's cores, the default, are more than the job may use.
    (data / "settings.json").write_text(json.dumps({"engineCores": 2}))
    (data / "shared_preferences.json").write_text(json.dumps(preferences))


def make_due(docs: Path) -> None:
    """Makes two lines learned and due, so there is something to review."""
    rows = docs / "repertoire_reviews.csv"
    names = ("repertoire_id,line_id,line_name,difficulty,interval_days,due_utc,"
             "last_rating,last_reviewed_utc,pass_count,fail_count,excluded")
    header: list[str] = [*names.split(",")]
    kept: list[dict[str, str]] = []
    if rows.exists():
        with rows.open(newline="") as f:
            kept = list(csv.DictReader(f))
    now = datetime.datetime.now(datetime.timezone.utc)

    def stamp(days: int) -> str:
        return (now + datetime.timedelta(days=days)).strftime("%Y-%m-%dT%H:%M:%S.000Z")

    chapter = str(docs / "repertoires/Petroff/Main.pgn")
    for line, name in (("petroff_nc3", "Main line"), ("petroff_d4", "8...Bg4")):
        kept.append(dict(zip(header, (chapter, line, name, "2.50", "3.00", stamp(-1), "good",
                                      stamp(-4), "2", "0", "false"))))
    with rows.open("w", newline="") as f:
        writer = csv.DictWriter(f, header, lineterminator="\n")
        writer.writeheader()
        writer.writerows(kept)


# ---------------------------------------------------------------------------
# The walk
# ---------------------------------------------------------------------------
class Log:
    """What the app has written to its own log since the last look."""

    def __init__(self, profile: Path):
        self.path = profile / "data/com.example.chess_auto_prep/logs/app.log"
        self.at = 0

    def troubles(self) -> list[str]:
        """Warnings and errors, each with the lines that belong to it."""
        if not self.path.exists():
            return []
        with self.path.open(errors="replace") as f:
            f.seek(self.at)
            text = f.read()
            self.at = f.tell()
        entries: list[list[str]] = []
        for line in text.splitlines():
            if ENTRY.match(line) or not entries:
                entries.append([line])
            else:
                entries[-1].append(line)
        return ["\n".join(e[:4]) for e in entries
                if (m := ENTRY.match(e[0])) and m.group(1) != "I"]


def walk(steps: list[Step], out: Path, profile: Path) -> dict[int, list[str]]:
    """Does the steps and pictures them; returns what went wrong at each."""
    log, odd = Log(profile), {}
    out.mkdir(parents=True, exist_ok=True)
    call("stalls")
    for step in steps:
        if step.when and not (profile / "Documents" / step.when).exists():
            continue
        found = []
        line = ""
        try:
            for line in step.do:
                if perform(line):
                    found.append(f"scrolled out of sight until reached: `{line}`")
            # Off whatever was clicked last, so its tooltip is not in the picture.
            call("scroll", x=1, y=1, dy=0)
            shot = call("ss", name="walkthrough")
            shutil.copyfile(shot["path"], out / f"{step.number:03}-{step.name}.png")
            for line in step.then:
                perform(line)
        except Missed as why:
            found.append(f"FAILED at `{line}`: {why}")
            for _ in range(3):
                call("press", name="Escape")
        found += [f"logged: {t}" for t in log.troubles()]
        stalls = call("stalls", over=STALL_MS)["stalls"]
        if stalls:
            found.append("window held up for " + ", ".join(f"{ms} ms" for ms in stalls))
        if found:
            odd[step.number] = found
        print(f"  {step.number:03} {step.name}" + "".join(f"\n     {f}" for f in found), flush=True)
    return odd


def read_odd(folder: Path) -> dict[str, list[str]]:
    """What went wrong at each step the last time it was walked."""
    file = folder / "odd.json"
    return json.loads(file.read_text()) if file.exists() else {}


def write_index(out: Path, steps: list[Step], sizes: list[str]) -> None:
    """The index of every size walked into [out], in this run or before it."""
    walks = {size: read_odd(out / size) for size in sizes}
    lines = ["# Walkthrough", "", "Each picture is `<size>/<name>.png`; a debug build, so stalls run long.", ""]
    for step in steps:
        name = f"{step.number:03}-{step.name}"
        seen = [size for size in walks if (out / size / f"{name}.png").exists()]
        lines += [f"## {name}", "", f"{step.section} · " + (", ".join(seen) or "no picture"), "",
                  *(f"    {line}" for line in step.do), ""]
        for size, odd in walks.items():
            lines += [f"- {size}: {found}".replace("\n", "\n      ") for found in odd.get(str(step.number), [])]
        lines.append("")
    (out / "INDEX.md").write_text("\n".join(lines))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--documents", type=Path)
    parser.add_argument("--support", type=Path)
    parser.add_argument("--sizes", default=SIZES, help="WIDTHxHEIGHT, with @SCALE for the text size")
    parser.add_argument("--only", default="", help="sections, comma-separated")
    parser.add_argument("--here", action="store_true")
    args = parser.parse_args()
    every = read_steps(STEPS.read_text())
    steps = [s for s in every if not args.only or s.section in args.only.split(",")]
    profile = agent_job.profile_dir(driver.REPO)
    app = [sys.executable, driver.__file__]
    if args.here:
        return 1 if walk(steps, args.out / "here", profile) else 0
    # Offline, a cold build cannot fetch its packages; this one may.
    if not (driver.REPO / "build/linux/x64/debug/bundle").is_dir():
        subprocess.run([*app, "start"], check=True)
    subprocess.run([*app, "stop"], check=True, stdout=subprocess.DEVNULL)
    clean = True
    first = True
    for size in args.sizes.split(","):
        window, _, scale = size.partition("@")
        fill_profile(profile, args.documents, args.support)
        if first:
            subprocess.run([*app, "start", "--offline"], check=True)
        else:
            # The same process, so its place among the machine's jobs is kept.
            if str(profile) not in (profile / "config/user-dirs.dirs").read_text():
                raise SystemExit("the profile no longer names its own Documents")
            call("restart")
        first = False
        driver.set_text_scale(scale or "1")
        call("resize", **driver.parse_size(window))
        print(size, flush=True)
        odd = walk(steps, args.out / size, profile)
        clean = clean and not odd
        kept = {k: v for k, v in read_odd(args.out / size).items()
                if int(k) not in {s.number for s in steps}}
        (args.out / size / "odd.json").write_text(json.dumps(kept | odd))
        write_index(args.out, every, [s for s in SIZES.split(",") if (args.out / s).is_dir()]
                    + [s for s in args.sizes.split(",") if s not in SIZES.split(",")])
    subprocess.run([*app, "stop"], check=True, stdout=subprocess.DEVNULL)
    return 0 if clean else 1


if __name__ == "__main__":
    sys.exit(main())
