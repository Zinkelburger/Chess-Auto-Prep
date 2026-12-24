#!/usr/bin/env python3
"""Tests for the engine-tournament MCP tools.

Zero dependencies (unittest only) and no real engines: most of this works on
a fabricated tournament directory, because the chess lives in Dart and is
tested there. What is tested here is what this layer owns — finding the
tournament you meant, reading what is on disk, the request file the app
watches, and the registry write — plus that the Dart tool it shells out to
still compiles and answers `--verify` (skipped without a Dart SDK).

Run:
    python tools/mcp/test_engine_tournament.py
"""

from __future__ import annotations

import errno
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))

from chess_prep import engine_tournament as et  # noqa: E402
from chess_prep.tools import Registry, ToolError  # noqa: E402

FEN = "3r2k1/p4p2/7p/3pB1p1/8/P3P2P/1P3PP1/6K1 b - - 0 1"


def _game(index: int, result: str) -> dict:
    return {
        "gameIndex": index,
        "round": index + 1,
        "whiteIndex": index % 2,
        "blackIndex": 1 - index % 2,
        "whiteName": "Alpha" if index % 2 == 0 else "Beta",
        "blackName": "Beta" if index % 2 == 0 else "Alpha",
        "result": result,
        "termination": "resignAdjudication",
        "detail": "below -900cp for 4 moves",
        "plies": 60 + index,
        "startedAt": f"2026-08-22T12:{index:02d}:00",
        "durationMs": 120000,
    }


def _metadata(name: str, created: str, games: list[dict], status="completed") -> dict:
    return {
        "version": 1,
        "id": name,
        "createdAt": created,
        "status": status,
        "config": {
            "name": name,
            "engines": [
                {"id": "a", "name": "Alpha", "executablePath": "/bin/a"},
                {"id": "b", "name": "Beta", "executablePath": "/bin/b"},
            ],
            "startFen": FEN,
            "openingLabel": "Rook vs bishop",
            "timeControl": {"kind": "movetime", "movetimeMs": 2000},
            "gamesPerPairing": 4,
            "format": "roundRobin",
        },
        "games": games,
    }


PGN = """[Event "Match"]
[Round "1"]
[White "Alpha"]
[Black "Beta"]
[Result "0-1"]

1... Rc8 2. Bc3 0-1

[Event "Match"]
[Round "2"]
[White "Beta"]
[Black "Alpha"]
[Result "1-0"]

1... Rd7 2. Bc7 1-0
"""


class TournamentDirCase(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        os.environ["CHESS_PREP_TOURNAMENTS_DIR"] = str(self.root)
        self.addCleanup(self._tmp.cleanup)
        self.addCleanup(os.environ.pop, "CHESS_PREP_TOURNAMENTS_DIR", None)
        self.registry = Registry()

    def write(
        self,
        name: str,
        created: str = "2026-08-22T12:00:00",
        games: list[dict] | None = None,
        status: str = "completed",
        pgn: str = PGN,
    ) -> Path:
        directory = self.root / name
        directory.mkdir(parents=True, exist_ok=True)
        (directory / et.METADATA_FILE).write_text(
            json.dumps(_metadata(name, created, games or [], status)),
            encoding="utf-8",
        )
        (directory / et.PGN_FILE).write_text(pgn, encoding="utf-8")
        return directory


class Locating(TournamentDirCase):
    def test_no_tournaments_is_a_readable_error(self):
        with self.assertRaises(ToolError) as caught:
            self.registry.call("tournament_status", {})
        self.assertIn("tournament_run", str(caught.exception))

    def test_defaults_to_the_most_recent(self):
        self.write("older", created="2026-08-01T09:00:00")
        self.write("newer", created="2026-08-20T09:00:00")
        self.assertEqual(
            self.registry.call("tournament_status", {})["id"], "newer"
        )

    def test_a_wrong_id_lists_what_exists(self):
        self.write("real-one")
        with self.assertRaises(ToolError) as caught:
            self.registry.call("tournament_status", {"id": "nope"})
        self.assertIn("real-one", str(caught.exception))

    def test_a_directory_without_metadata_is_not_a_tournament(self):
        (self.root / "stray").mkdir()
        self.write("real-one")
        listed = self.registry.call("tournament_list", {})
        self.assertEqual([t["id"] for t in listed["tournaments"]], ["real-one"])

    def test_corrupt_metadata_hides_one_row_not_the_list(self):
        self.write("good")
        bad = self.root / "bad"
        bad.mkdir()
        (bad / et.METADATA_FILE).write_text("{ not json", encoding="utf-8")
        listed = self.registry.call("tournament_list", {})
        self.assertEqual([t["id"] for t in listed["tournaments"]], ["good"])


class Confinement(TournamentDirCase):
    def test_an_id_cannot_reach_outside_the_tournaments_folder(self):
        # resolve_id joined the id onto the root, so "../x" or an absolute
        # path read (and tournament_stop signalled) a run file elsewhere.
        self.write("real-one")
        outside = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, outside)
        (outside / et.METADATA_FILE).write_text(
            json.dumps(_metadata("outside", "2026-08-22T12:00:00", [])),
            encoding="utf-8",
        )
        for wanted in (f"../{outside.name}", str(outside)):
            with self.assertRaises(ToolError, msg=wanted):
                self.registry.call("tournament_status", {"id": wanted})


class FailOpen(TournamentDirCase):
    def test_a_malformed_tournament_is_one_row_not_a_failed_list(self):
        # Valid JSON of the wrong shape crashed _summary and so every list.
        self.write("good")
        bad = self.root / "bad"
        bad.mkdir()
        (bad / et.METADATA_FILE).write_text(
            json.dumps({"config": "not an object", "games": []}), encoding="utf-8"
        )
        rows = {t["id"]: t for t in self.registry.call("tournament_list", {})["tournaments"]}
        self.assertEqual(set(rows), {"good", "bad"})
        self.assertTrue(rows["bad"]["error"])
        self.assertIsNone(rows["good"]["error"])


def _failing_writes(real_open=io.open):
    """io.open whose files opened for writing fail on the first write, as a
    full disk does: shows whether a write could truncate what was there."""

    class Failing:
        def __init__(self, fh):
            self._fh = fh

        def write(self, data):
            raise OSError(errno.ENOSPC, "No space left on device")

        def __enter__(self):
            return self

        def __exit__(self, *exc):
            self._fh.close()

        def __getattr__(self, name):
            return getattr(self._fh, name)

    def opener(file, mode="r", *args, **kwargs):
        fh = real_open(file, mode, *args, **kwargs)
        return Failing(fh) if "w" in mode else fh

    return mock.patch("io.open", opener)


class ProcessIdentity(TournamentDirCase):
    def test_a_reused_pid_is_not_the_tournament(self):
        # After a reboot the recorded pid can belong to anything; stop would
        # have sent it SIGINT. This test process is alive but no runner.
        directory = self.write("match", status="running")
        (directory / et.RUN_FILE).write_text(
            json.dumps({"pid": os.getpid(), "argv": ["dart", "run", "x.dart", "--root", str(self.root)]}),
            encoding="utf-8",
        )
        self.assertFalse(et._run_state(directory)["running"])
        self.assertFalse(self.registry.call("tournament_stop", {"id": "match"})["stopped"])

    def test_a_finished_runner_this_server_started_is_not_running(self):
        # tournament_run is the runner's parent: once the match ends the pid
        # is a zombie until reaped, and kill(pid, 0) still succeeded on it.
        directory = self.write("match", status="completed")
        runner = subprocess.Popen([sys.executable, "-c", "pass", "--root", str(self.root)])
        for _ in range(200):
            stat = Path(f"/proc/{runner.pid}/stat")
            if not stat.exists() or stat.read_text().rpartition(")")[2].split()[0] == "Z":
                break
            time.sleep(0.05)
        self.addCleanup(runner.wait)
        (directory / et.RUN_FILE).write_text(
            json.dumps({"pid": runner.pid, "argv": ["dart", "run", "x.dart", "--root", str(self.root)]}),
            encoding="utf-8",
        )
        self.assertFalse(et._run_state(directory)["running"])

    def test_the_recorded_runner_still_reads_as_running(self):
        directory = self.write("match", status="running")
        runner = subprocess.Popen(
            [sys.executable, "-c", "import time; print(flush=True); time.sleep(60)",
             "--root", str(self.root)],
            stdout=subprocess.PIPE,
        )
        assert runner.stdout is not None
        self.addCleanup(runner.stdout.close)
        self.addCleanup(runner.wait)
        self.addCleanup(runner.kill)
        # Linux shows an empty command line for a moment after the start.
        runner.stdout.readline()
        (directory / et.RUN_FILE).write_text(
            json.dumps({"pid": runner.pid, "argv": ["dart", "run", "x.dart", "--root", str(self.root)]}),
            encoding="utf-8",
        )
        self.assertTrue(et._run_state(directory)["running"])


class Reading(TournamentDirCase):
    def test_status_counts_results_and_endings(self):
        self.write(
            "match",
            games=[_game(0, "blackWins"), _game(1, "blackWins"), _game(2, "draw")],
        )
        status = self.registry.call("tournament_status", {})
        self.assertEqual(status["games_played"], 3)
        self.assertEqual(status["games_total"], 4)
        self.assertEqual(status["results"], {"blackWins": 2, "draw": 1})
        self.assertEqual(status["terminations"], {"resignAdjudication": 3})
        self.assertEqual(status["time_control"], "2 s / move")
        self.assertEqual(status["start_fen"], FEN)
        self.assertFalse(status["running"])

    def test_games_are_numbered_from_one(self):
        self.write("match", games=[_game(0, "blackWins"), _game(1, "whiteWins")])
        games = self.registry.call("tournament_games", {})
        self.assertEqual([g["number"] for g in games["games"]], [1, 2])
        self.assertEqual(games["games"][0]["white"], "Alpha")
        self.assertEqual(games["games"][1]["white"], "Beta")

    def test_one_game_comes_back_whole(self):
        self.write("match")
        pgn = self.registry.call("tournament_game_pgn", {"number": 2})["pgn"]
        self.assertIn('[Round "2"]', pgn)
        self.assertIn("1-0", pgn)
        self.assertNotIn('[Round "1"]', pgn)

    def test_a_game_out_of_range_says_how_many_there_are(self):
        self.write("match")
        with self.assertRaises(ToolError) as caught:
            self.registry.call("tournament_game_pgn", {"number": 9})
        self.assertIn("2", str(caught.exception))

    def test_the_time_label_is_the_one_the_app_wrote(self):
        self.write("match")
        path = self.root / "match" / "tournament.json"
        data = json.loads(path.read_text(encoding="utf-8"))
        data["timeLabel"] = "Bullet · 2 s / move"
        path.write_text(json.dumps(data), encoding="utf-8")
        status = self.registry.call("tournament_status", {})
        self.assertEqual(status["time_control"], "Bullet · 2 s / move")
        listed = self.registry.call("tournament_list", {})
        self.assertEqual(listed["tournaments"][0]["time_control"], "Bullet · 2 s / move")

    def test_time_control_labels_match_the_app(self):
        # For files written before the app kept `timeLabel`; the expectations
        # in test/chess/tournament/time_label_test.dart.
        # The expectations in test/chess/tournament/time_label_test.dart.
        self.assertEqual(et._time_control_label({}), "2 s / move")
        self.assertEqual(
            et._time_control_label({"kind": "movetime", "movetimeMs": 1500}),
            "1.5 s / move",
        )
        self.assertEqual(
            et._time_control_label(
                {"kind": "incremental", "baseMs": 10000, "incrementMs": 100}
            ),
            "10 s + 0.1 s",
        )
        self.assertEqual(
            et._time_control_label(
                {
                    "kind": "incremental",
                    "baseMs": 600000,
                    "incrementMs": 10000,
                    "movesPerSession": 40,
                }
            ),
            "40 moves in 600 s + 10 s",
        )
        self.assertEqual(
            et._time_control_label({"kind": "fixedNodes", "nodes": 1000000}),
            "1M nodes",
        )
        self.assertEqual(
            et._time_control_label({"kind": "fixedDepth", "depth": 12}), "Depth 12"
        )


class OpeningTheApp(TournamentDirCase):
    def test_writes_a_request_the_app_can_read(self):
        self.write("match")
        result = self.registry.call(
            "tournament_open", {"launch": "never"}
        )
        self.assertFalse(result["launched"])
        payload = json.loads(
            (self.root / et.OPEN_REQUEST_FILE).read_text(encoding="utf-8")
        )
        self.assertEqual(payload["tournamentId"], "match")
        self.assertIn("requestedAt", payload)

    def test_never_launches_when_told_not_to(self):
        self.write("match")
        result = self.registry.call("tournament_open", {"launch": "never"})
        self.assertFalse(result["launched"])

    def test_an_unknown_launch_mode_is_refused(self):
        self.write("match")
        with self.assertRaises(ToolError):
            self.registry.call("tournament_open", {"launch": "maybe"})


class Engines(TournamentDirCase):
    def test_the_bundled_engine_is_always_listed(self):
        listed = self.registry.call("tournament_engines", {})
        self.assertEqual(
            [e["name"] for e in listed["engines"]], ["Stockfish (bundled)"]
        )

    def test_added_engines_follow_the_bundled_one(self):
        (self.root / et.ENGINES_FILE).write_text(
            json.dumps(
                [
                    {
                        "id": "x",
                        "name": "Xiphos",
                        "executablePath": "/bin/xiphos",
                        "hashMb": 256,
                        "threads": 2,
                    }
                ]
            ),
            encoding="utf-8",
        )
        listed = self.registry.call("tournament_engines", {})
        self.assertEqual(
            [e["name"] for e in listed["engines"]],
            ["Stockfish (bundled)", "Xiphos"],
        )
        self.assertEqual(listed["engines"][1]["threads"], 2)

    def test_add_engine_needs_a_path(self):
        with self.assertRaises(ToolError):
            self.registry.call("tournament_add_engine", {})

    def test_a_rejected_binary_is_not_written_to_the_registry(self):
        calls: list[list[str]] = []

        def fake(argv, timeout):  # noqa: ANN001 - test double
            calls.append(argv)
            return {"ok": False, "message": "not a UCI engine", "transcript": []}

        original = et._dart_json
        et._dart_json = fake
        try:
            result = self.registry.call(
                "tournament_add_engine", {"path": "/bin/echo"}
            )
        finally:
            et._dart_json = original

        self.assertFalse(result["added"])
        self.assertIn("not a UCI engine", result["reason"])
        self.assertFalse((self.root / et.ENGINES_FILE).exists())
        self.assertEqual(calls[0][:2], ["--verify", "/bin/echo"])

    def test_a_verified_binary_is_added_once(self):
        def fake(argv, timeout):  # noqa: ANN001 - test double
            return {"ok": True, "name": "Toy 1.0", "sampleMove": "e4"}

        original = et._dart_json
        et._dart_json = fake
        try:
            first = self.registry.call(
                "tournament_add_engine", {"path": "/bin/toy"}
            )
            self.registry.call("tournament_add_engine", {"path": "/bin/toy"})
        finally:
            et._dart_json = original

        self.assertTrue(first["added"])
        self.assertEqual(first["name"], "Toy 1.0")
        entries = json.loads(
            (self.root / et.ENGINES_FILE).read_text(encoding="utf-8")
        )
        self.assertEqual(len(entries), 1)
        self.assertEqual(entries[0]["executablePath"], "/bin/toy")


class EngineRegistrySafety(TournamentDirCase):
    """engines.json is the app's file: an add must never lose what is in it."""

    def _add(self, path: str = "/bin/toy") -> dict:
        original = et._dart_json
        et._dart_json = lambda argv, timeout: {"ok": True, "name": "Toy 1.0"}
        try:
            return self.registry.call("tournament_add_engine", {"path": path})
        finally:
            et._dart_json = original

    def test_an_unreadable_registry_is_set_aside_not_overwritten(self):
        registry = self.root / et.ENGINES_FILE
        registry.write_text('[{"id": "x", "name": "Xiphos", ', encoding="utf-8")
        result = self._add()
        self.assertTrue(result["added"])
        kept = Path(result["unreadable_registry_set_aside_as"])
        self.assertEqual(kept.read_text(encoding="utf-8"), '[{"id": "x", "name": "Xiphos", ')
        entries = json.loads(registry.read_text(encoding="utf-8"))
        self.assertEqual([e["executablePath"] for e in entries], ["/bin/toy"])

    def test_rows_it_does_not_understand_are_kept(self):
        registry = self.root / et.ENGINES_FILE
        registry.write_text(json.dumps(["future-row", {"id": "x", "executablePath": "/bin/x"}]), encoding="utf-8")
        self._add()
        entries = json.loads(registry.read_text(encoding="utf-8"))
        self.assertEqual(entries[0], "future-row")
        self.assertEqual(len(entries), 3)

    def test_a_failed_write_leaves_the_old_registry_whole(self):
        registry = self.root / et.ENGINES_FILE
        before = json.dumps([{"id": "x", "name": "Xiphos", "executablePath": "/bin/x"}])
        registry.write_text(before, encoding="utf-8")
        with _failing_writes(), self.assertRaises(OSError):
            self._add()
        self.assertEqual(registry.read_text(encoding="utf-8"), before)
        self.assertEqual(sorted(p.name for p in self.root.iterdir()), [et.ENGINES_FILE])


_FAKE_ENGINE = """#!/bin/sh
while read line; do
  case "$line" in
    uci) echo "id name Fake 1.0"; echo uciok;;
    isready) echo readyok;;
    go*) echo "bestmove e2e4";;
    quit) exit 0;;
  esac
done
"""


class TheDartTool(unittest.TestCase):
    """The tool every tournament tool shells out to, run for real: it once
    stopped compiling when the app's launcher changed, and nothing here
    noticed because every other test fakes `_dart_json`."""

    def setUp(self) -> None:
        try:
            self.dart = et.dart_executable()
        except ToolError:
            self.skipTest("no Dart SDK")
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.dir = Path(self._tmp.name)

    def test_the_tool_has_no_analysis_errors(self):
        completed = subprocess.run(
            [self.dart, "analyze", str(et.runner_script())],
            capture_output=True,
            text=True,
            timeout=600,
            cwd=str(et.REPO_ROOT),
        )
        self.assertEqual(completed.returncode, 0, completed.stdout + completed.stderr)

    @unittest.skipIf(os.name == "nt", "the fake engines are shell scripts")
    def test_verify_accepts_an_engine_and_rejects_a_program_that_is_not(self):
        def engine(name: str, text: str) -> str:
            path = self.dir / name
            path.write_text(text, encoding="utf-8")
            path.chmod(0o755)
            return str(path)

        good = et._dart_json(
            ["--verify", engine("good", _FAKE_ENGINE)], timeout=600
        )
        self.assertTrue(good["ok"], good)
        self.assertEqual(good["name"], "Fake 1.0")
        self.assertEqual(good["sampleMove"], "e2e4")

        bad = et._dart_json(
            ["--verify", engine("bad", "#!/bin/sh\necho 'usage: bad'\nexit 3\n")],
            timeout=600,
        )
        self.assertFalse(bad["ok"])
        self.assertIn("crashed while starting", bad["message"])
        self.assertEqual(bad["transcript"], ["usage: bad"])


class Stopping(TournamentDirCase):
    def test_stopping_something_that_is_not_running_says_so(self):
        self.write("match")
        result = self.registry.call("tournament_stop", {})
        self.assertFalse(result["stopped"])

    def test_descriptions_match_what_the_runner_does(self):
        # The runner cuts the games in flight short and saves them unfinished,
        # and never sets annotateMoves, so its PGNs hold no eval comments.
        stop = self.registry.tools["tournament_stop"]["description"]
        self.assertIn("saved unfinished", stop)
        self.assertNotIn("finishes the game", stop)
        pgn = self.registry.tools["tournament_game_pgn"]["description"]
        self.assertIn("no evaluations", pgn)

    def test_a_dead_pid_does_not_read_as_running(self):
        directory = self.write("match", status="running")
        # A pid that cannot exist: the file outlived the process.
        (directory / et.RUN_FILE).write_text(
            json.dumps({"pid": 2**30, "log": "/tmp/x.log"}), encoding="utf-8"
        )
        self.assertFalse(et._run_state(directory)["running"])
        self.assertFalse(self.registry.call("tournament_status", {})["running"])


class Splitting(unittest.TestCase):
    def test_a_collection_splits_on_each_event_tag(self):
        self.assertEqual(len(et._split_games(PGN)), 2)

    def test_an_empty_file_has_no_games(self):
        self.assertEqual(et._split_games(""), [])
        self.assertEqual(et._split_games("\n\n"), [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
