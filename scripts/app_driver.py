#!/usr/bin/env python3
"""Drive the running Chess Auto Prep desktop app from a shell.

    driver.py start [--src DIR] [--worktree] [--visible] [--offline] [--profile] [--target FILE]
                    [--size 1440x900] [--text-scale 1.25]   build + launch (queues on the
                                               two-slot resource runner), daemonised
    driver.py dump [kinds=text,key,tooltip,field]
    driver.py tap text=Play | tooltip=… | key=… | x=10 y=20 [index=N] [count=2]
    driver.py type text="hello" [key=…|text_target=…] [submit=true] [append=true]
    driver.py scroll text=… [dy=300] [dx=0]
    driver.py show text=…                       scroll until a target that is out of sight shows
    driver.py drag x=10 y=20 | text=… [dx=0] [dy=0]   press, move, release
    driver.py press Escape                      one key, or one character, where the focus is
    driver.py resize 1440x900                   the window, up to the display's 3840x2400
    driver.py textscale 1.25                    the desktop's text size, while the app runs
    driver.py ss [name]                         screenshot → SHOTS/<name>.png
    driver.py wait text=… [gone=true]           ms from the last tap (settle=false) or typing to it showing
    driver.py stalls [over=50]                  worst main-thread pauses since the last call, and memory
    driver.py settle | reload | restart | log [n=80] | status | stop

Stdlib only. Talks to `flutter run --machine` over its JSON-RPC stdio, and to
the app through the `ext.chessprep.*` service extensions registered by
lib/debug/agent_driver.dart (only with --dart-define=AGENT_DRIVER=true).

Control state is per checkout; logs, screenshots and snapshots use disk cache.
CHESS_PREP_DRIVER_DIR isolates all driver files in an explicit disk-backed directory.
  app.log      everything flutter/the app printed        state.json  pid, appId…
  driver.sock  unix socket the daemon listens on          shots/      screenshots
"""
from __future__ import annotations

import fcntl
import json
import os
import shlex
import socket
import signal
import subprocess
import sys
import threading
import time
import tempfile
import collections

import agent_job
from pathlib import Path
from typing import Any

REPO = Path(__file__).resolve().parent.parent
STATE_DIR = Path(os.environ.get("CHESS_PREP_DRIVER_DIR", str(agent_job.driver_dir(REPO))))
SOCK = STATE_DIR / "driver.sock"
STATE = STATE_DIR / "state.json"
OUTPUT_DIR = (STATE_DIR if "CHESS_PREP_DRIVER_DIR" in os.environ else
              agent_job.storage_dir() / "drivers" / agent_job.checkout_key(REPO))
APP_LOG = OUTPUT_DIR / "app.log"
SHOTS = OUTPUT_DIR / "shots"
DAEMON_LOG = OUTPUT_DIR / "daemon.out"
START_LOCK = STATE_DIR / "start.lock"
# Its own pointer rests in the middle, which has to be outside the window or it
# hovers whatever is there. The window opens at its own size all the same.
SCREEN = "3840x2400"
BUILD_TIMEOUT = int(os.environ.get("CHESS_PREP_BUILD_TIMEOUT", "900"))


def flutter_bin() -> str:
    env = os.environ.get("FLUTTER")
    if env:
        return env
    home = Path.home() / "sdk/flutter/bin/flutter"
    if home.exists():
        return str(home)
    return "flutter"


def resource_scoped_command(cmd: list[str], visible: bool = False, offline: bool = False) -> list[str]:
    runner = [sys.executable, str(REPO / "scripts/agent_job.py"), "run", "--wait-seconds", str(BUILD_TIMEOUT)]
    if not visible:
        runner += ["--headless", "--screen", SCREEN]
    if offline:
        runner.append("--offline")
    return [*runner, "--", *cmd]


def read_state() -> dict:
    try:
        return json.loads(STATE.read_text())
    except (OSError, ValueError):
        return {}


def prepare_output_dir() -> None:
    OUTPUT_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    agent_job.require_disk_storage(OUTPUT_DIR)


def session_log() -> Path:
    """Old daemons retain their files until stopped; new sessions record theirs."""
    output = read_state().get("outputDir")
    if output:
        return Path(output) / "app.log"
    legacy = STATE_DIR / "app.log"
    return legacy if legacy.exists() else APP_LOG


def write_state(**kw) -> None:
    st = read_state()
    st.update(kw)
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps(st, indent=1))
    tmp.replace(STATE)


def pid_alive(pid: int | None) -> bool:
    if not pid:
        return False
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def default_target(src: Path) -> str:
    """The application entry point for the selected checkout."""
    return "lib/main.dart"


# ---------------------------------------------------------------------------
# Daemon: owns the `flutter run --machine` process and the unix socket
# ---------------------------------------------------------------------------
class Daemon:
    def __init__(self, src: Path, visible: bool = False, target: str = "lib/main.dart",
                 offline: bool = False, profile: bool = False):
        self.src = src
        self.visible = visible
        # Launch the app with no network at all, to see what a screen says
        # when a service cannot be reached. The build must already be warm:
        # a cold build inside the namespace cannot fetch packages.
        self.offline = offline
        # As fast as a release, for measuring; no reload and no screenshots.
        self.profile = profile
        self.target = target
        self.proc: subprocess.Popen | None = None
        self.app_id: str | None = None
        self.started = threading.Event()
        self.exited = threading.Event()
        self.next_id = 1
        self.pending: dict[int, dict] = {}
        self.lock = threading.Lock()
        prepare_output_dir()
        self.log = open(APP_LOG, "a", buffering=1)

    def logline(self, s: str) -> None:
        self.log.write(f"[{time.strftime('%H:%M:%S')}] {s.rstrip()}\n")

    # -- flutter daemon protocol -------------------------------------------
    def send(self, method: str, params: dict | None = None, timeout: float = 60) -> Any:
        with self.lock:
            rid = self.next_id
            self.next_id += 1
            slot: dict[str, Any] = {"event": threading.Event()}
            self.pending[rid] = slot
            msg = json.dumps([{"id": rid, "method": method, "params": params or {}}])
            assert self.proc and self.proc.stdin
            self.proc.stdin.write(msg + "\n")
            self.proc.stdin.flush()
        if not slot["event"].wait(timeout):
            self.pending.pop(rid, None)
            raise TimeoutError(f"{method} timed out after {timeout}s")
        if "error" in slot:
            raise RuntimeError(str(slot["error"]))
        return slot.get("result")

    def reader(self) -> None:
        assert self.proc and self.proc.stdout
        for line in self.proc.stdout:
            line = line.rstrip("\n")
            if not (line.startswith("[{") and line.endswith("}]")):
                self.logline(line)
                continue
            try:
                msgs = json.loads(line)
            except ValueError:
                self.logline(line)
                continue
            for m in msgs:
                self.handle(m)
        self.exited.set()
        self.started.set()

    def handle(self, m: dict) -> None:
        if "id" in m:
            slot = self.pending.pop(m["id"], None)
            if slot is not None:
                if "error" in m:
                    slot["error"] = m["error"]
                else:
                    slot["result"] = m.get("result")
                slot["event"].set()
            return
        ev = m.get("event")
        p = m.get("params") or {}
        if ev == "app.start":
            self.app_id = p.get("appId")
            write_state(appId=self.app_id)
        elif ev == "app.debugPort":
            write_state(vmService=p.get("wsUri"))
            self.logline(f"vm service: {p.get('wsUri')}")
        elif ev == "app.started":
            write_state(status="running", startedAt=time.time())
            self.logline("app started")
            self.started.set()
        elif ev == "app.log":
            self.logline(("ERR " if p.get("error") else "") + str(p.get("log", "")))
        elif ev == "app.progress":
            if p.get("finished"):
                self.logline(f"progress: {p.get('message', '')} (done)")
            elif p.get("message"):
                self.logline(f"progress: {p.get('message')}")
        elif ev == "app.stop":
            self.logline("app stopped")
            self.exited.set()
        elif ev == "daemon.logMessage":
            self.logline(f"{p.get('level')}: {p.get('message')}")

    # -- lifecycle ----------------------------------------------------------
    def launch(self) -> None:
        env = dict(os.environ)
        # Keep the run's own Dart/analysis noise out of the interesting log.
        cmd = [
            flutter_bin(), "run", "-d", "linux", "--machine",
            "--dart-define=AGENT_DRIVER=true", "--target", self.target,
            # With no network `pub get` cannot even check the lock file, so an
            # offline launch runs the packages the last online one resolved.
            *(["--no-pub"] if self.offline else []),
            *(["--profile"] if self.profile else []),
        ]
        launch_cmd = resource_scoped_command(cmd, self.visible, self.offline)
        self.logline(f"launch: {shlex.join(cmd)} (cwd {self.src})")
        write_state(status="starting", pid=os.getpid(), token=agent_job.process_token(os.getpid()), src=str(self.src),
                    appId=None, vmService=None, headless=not self.visible, target=self.target,
                    profile=str(agent_job.profile_dir(self.src)), outputDir=str(OUTPUT_DIR))
        self.proc = subprocess.Popen(
            launch_cmd, cwd=self.src, env=env, text=True, bufsize=1,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.log,
        )
        threading.Thread(target=self.reader, daemon=True).start()
        self.started.wait(BUILD_TIMEOUT)
        if self.exited.is_set() or not self.app_id:
            write_state(status="failed")
            raise SystemExit("flutter run exited before the app started — see app.log")

    def ext(self, name: str, params: dict, timeout: float = 30) -> dict:
        # Right after a hot restart main() has not re-registered the
        # extensions yet; give it a few seconds instead of failing.
        for attempt in range(20):
            try:
                return self.send("app.callServiceExtension", {
                    "appId": self.app_id, "methodName": f"ext.chessprep.{name}",
                    "params": params,
                }, timeout=timeout)
            except RuntimeError as e:
                if "method not available" in str(e) and attempt < 19:
                    time.sleep(0.5)
                    continue
                raise
        raise RuntimeError("unreachable")

    def serve(self) -> None:
        if SOCK.exists():
            SOCK.unlink()
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(str(SOCK))
        srv.listen(8)
        srv.settimeout(1.0)
        while not self.exited.is_set():
            try:
                conn, _ = srv.accept()
            except socket.timeout:
                continue
            with conn:
                data = b""
                while not data.endswith(b"\n"):
                    chunk = conn.recv(65536)
                    if not chunk:
                        break
                    data += chunk
                try:
                    req = json.loads(data or b"{}")
                    resp = self.dispatch(req)
                except Exception as e:  # noqa: BLE001 — report to the client
                    resp = {"error": f"{type(e).__name__}: {e}"}
                try:
                    conn.sendall((json.dumps(resp) + "\n").encode())
                except ConnectionError:
                    pass  # The caller was interrupted; the app plays on.
                if req.get("cmd") == "stop":
                    break
        srv.close()
        try:
            SOCK.unlink()
        except OSError:
            pass
        write_state(status="stopped")

    def dispatch(self, req: dict) -> dict:
        cmd = req.get("cmd")
        args = req.get("args", {})
        if cmd == "stop":
            try:
                self.send("app.stop", {"appId": self.app_id}, timeout=15)
            except (TimeoutError, RuntimeError, OSError, ValueError, AssertionError):
                pass
            if self.proc and self.proc.poll() is None:
                try:
                    self.proc.wait(10)
                except subprocess.TimeoutExpired:
                    self.proc.kill()
            self.exited.set()
            return {"ok": True}
        if cmd in ("reload", "restart"):
            r = self.send("app.restart", {
                "appId": self.app_id, "fullRestart": cmd == "restart",
                "reason": "driver", "pause": False,
            }, timeout=120)
            return {"result": r}
        if cmd == "status":
            return {"state": read_state(), "alive": self.proc is not None and self.proc.poll() is None}
        if cmd == "ss":
            SHOTS.mkdir(parents=True, exist_ok=True)
            name = args.get("name") or time.strftime("%H%M%S")
            if Path(name).name != name or name in (".", ".."):
                return {"error": "Screenshot name must be a filename, not a path"}
            path = SHOTS / (name if name.endswith(".png") else f"{name}.png")
            r = self.ext("screenshot", {"path": str(path)})
            return {"result": r}
        if cmd in ("dump", "tap", "type", "scroll", "show", "drag", "press", "resize", "settle", "wait", "stalls", "ping"):
            seconds = int(args.get("timeout", 30_000)) / 1000 + 10
            return {"result": self.ext(cmd, args, timeout=seconds)}
        return {"error": f"unknown command {cmd!r}"}


# ---------------------------------------------------------------------------
# Client
# ---------------------------------------------------------------------------
def _gone(why: str) -> None:
    """The app is not there any more. Say so once, actionably, and stop.

    A preview can vanish mid-command after cancellation or a crash. Without this an agent gets
    a raw ConnectionResetError traceback and usually mistakes a dead app for a
    broken driver.
    """
    st = read_state()
    SOCK.unlink(missing_ok=True)
    sys.exit(
        f"driver not running ({why}); last state={st.get('status') or 'none'} "
        f"src={st.get('src') or '?'}. The preview may have stopped, or it "
        f"crashed — check `driver.py log n=40`, then `driver.py start`."
    )


def client(cmd: str, args: dict) -> dict:
    if not SOCK.exists():
        _gone("no socket")
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(180)
    try:
        s.connect(str(SOCK))
        s.sendall((json.dumps({"cmd": cmd, "args": args}) + "\n").encode())
        buf = b""
        while not buf.endswith(b"\n"):
            chunk = s.recv(65536)
            if not chunk:
                break
            buf += chunk
    except (ConnectionError, FileNotFoundError) as e:
        _gone(f"{type(e).__name__} talking to the daemon")
    except socket.timeout:
        sys.exit(f"timed out after 180s on `{cmd}` — the app is wedged; `driver.py log n=40`")
    finally:
        s.close()
    if not buf:
        _gone("daemon closed the connection without answering")
    return json.loads(buf)


def parse_args(argv: list[str]) -> tuple[dict, list[str]]:
    kv, rest = {}, []
    for a in argv:
        if "=" in a and not a.startswith("-"):
            k, v = a.split("=", 1)
            kv[k] = v
        else:
            rest.append(a)
    return kv, rest


def print_dump(result: dict) -> None:
    w, h = result.get("size", [0, 0])
    print(
        f"window {w}x{h}; {len(result.get('items', []))} visible items; "
        f"keyboard focus: {result.get('focus', '?')}"
    )
    for it in result.get("items", []):
        x, y, rw, rh = it["rect"]
        print(f"  {it['kind']:<8} {json.dumps(it['value']):<50} @ {x},{y} {rw}x{rh}")


def tail(path: Path, n: int) -> str:
    try:
        with path.open(errors="replace") as log:
            lines = list(collections.deque(log, maxlen=n))
    except OSError:
        return ""
    return "\n".join(lines[-n:])


def parse_size(text: str) -> dict[str, str]:
    width, _, height = text.partition("x")
    if not (width.isdecimal() and height.isdecimal()):
        raise SystemExit(f"a size is WIDTHxHEIGHT, such as 1440x900, not {text!r}")
    return {"width": width, "height": height}


def set_text_scale(factor: str) -> None:
    """Sets the text size the way a desktop does: GNOME's setting, which GTK
    watches and Flutter's Linux embedder hands the app."""
    if not 0.5 <= float(factor) <= 3:
        raise SystemExit("a text scale is between 0.5 and 3")
    profile = read_state().get("profile")
    if not profile:
        raise SystemExit("no profile yet; `driver.py start` first")
    settings = Path(profile) / "config/glib-2.0/settings/keyfile"
    settings.parent.mkdir(parents=True, exist_ok=True)
    tmp = settings.with_suffix(".tmp")
    tmp.write_text(f"[org/gnome/desktop/interface]\ntext-scaling-factor={float(factor)}\n")
    tmp.replace(settings)


def option(rest: list[str], name: str) -> str | None:
    if name not in rest:
        return None
    index = rest.index(name)
    if index + 1 >= len(rest):
        raise SystemExit(f"{name} requires a value")
    return rest[index + 1]


def cmd_start(argv: list[str]) -> None:
    kv, rest = parse_args(argv)
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    start_lock_fd = os.open(START_LOCK, os.O_WRONLY | os.O_CREAT, 0o644)
    fcntl.flock(start_lock_fd, fcntl.LOCK_EX)
    try:
        st = read_state()
        if SOCK.exists() and pid_alive(st.get("pid")):
            print(
                f"already running (pid {st['pid']}, src {st.get('src')}); "
                "use it or `driver.py stop`"
            )
            return
        size = option(rest, "--size")
        window = parse_size(size) if size else None
        src = REPO
        if "--src" in rest:
            src = Path(rest[rest.index("--src") + 1]).resolve()
        elif "--worktree" in rest:
            # Build from a clean snapshot of HEAD plus the driver files, so a
            # half-edited shared working tree cannot break the launch.
            src = make_worktree()
        target = default_target(src)
        if '--target' in rest:
            index = rest.index('--target')
            if index + 1 >= len(rest):
                raise SystemExit('--target requires a Dart entrypoint')
            candidate = (src / rest[index + 1]).resolve()
            if not candidate.is_relative_to(src) or candidate.suffix != '.dart' or not candidate.is_file():
                raise SystemExit('--target must name a Dart file inside the source checkout')
            target = candidate.relative_to(src).as_posix()
        prepare_output_dir()
        for f in (SOCK, STATE):
            try:
                f.unlink()
            except OSError:
                pass
        APP_LOG.write_text("")
        write_state(outputDir=str(OUTPUT_DIR), profile=str(agent_job.profile_dir(src)))
        # A profile keeps its settings, so an earlier run's text size goes.
        set_text_scale(option(rest, "--text-scale") or "1")
        with DAEMON_LOG.open("w") as daemon_log:
            child = subprocess.Popen(
                [sys.executable, str(Path(__file__).resolve()), "_serve", str(src), "--target", target,
                 *(["--visible"] if "--visible" in rest else []),
                 *(["--offline"] if "--offline" in rest else []),
                 *(["--profile"] if "--profile" in rest else [])],
                start_new_session=True,
                stdin=subprocess.DEVNULL,
                stdout=daemon_log,
                stderr=subprocess.STDOUT,
            )
        print(
            f"building + launching from {src} (daemon pid {child.pid}); "
            f"log: {APP_LOG}"
        )
        deadline = time.time() + BUILD_TIMEOUT
        last = ""
        while time.time() < deadline:
            st = read_state()
            status = st.get("status")
            if status != last:
                print(f"  {status}")
                last = status or ""
            if status == "running" and SOCK.exists():
                if window:
                    client("resize", window)
                print(f"ready: appId={st.get('appId')} vm={st.get('vmService')}")
                return
            if status in ("failed", "stopped") or child.poll() is not None:
                print(tail(APP_LOG, 40))
                print(tail(DAEMON_LOG, 20))
                sys.exit("launch failed — see above")
            time.sleep(1)
        sys.exit(f"gave up after {BUILD_TIMEOUT}s; see {APP_LOG}")
    finally:
        fcntl.flock(start_lock_fd, fcntl.LOCK_UN)
        os.close(start_lock_fd)


def make_worktree() -> Path:
    # A fresh snapshot per invocation; never reset another agent's checkout.
    snapshots = agent_job.storage_dir() / "snapshots"
    snapshots.mkdir(mode=0o700, parents=True, exist_ok=True)
    agent_job.require_disk_storage(snapshots)
    wt = Path(tempfile.mkdtemp(prefix="chess-prep-preview-", dir=snapshots))
    subprocess.run(["git", "-C", str(REPO), "worktree", "add", "--detach", str(wt), "HEAD"], check=True)
    prepare = [sys.executable, str(REPO / "scripts/agent_worktree.py"),
               "--prepare", str(wt), "--assets-from", str(REPO)]
    subprocess.run(resource_scoped_command(prepare, visible=True), cwd=wt, check=True)
    return wt


def main(argv: list[str]) -> None:
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return
    cmd, rest = argv[0], argv[1:]
    if cmd == "stop" and not SOCK.exists():
        state = read_state()
        pid = state.get("pid")
        if pid and state.get("token") and agent_job.process_token(pid) == state["token"]:
            os.kill(pid, signal.SIGTERM)
            write_state(status="stopped")
        print(json.dumps({"ok": True}))
        return
    if cmd == "_serve":
        src = Path(rest[0])
        target = rest[rest.index("--target") + 1] if "--target" in rest else default_target(src)
        d = Daemon(src, visible="--visible" in rest, target=target,
                   offline="--offline" in rest, profile="--profile" in rest)
        d.launch()
        d.serve()
        return
    if cmd == "start":
        cmd_start(rest)
        return
    if cmd == "log":
        kv, _ = parse_args(rest)
        print(tail(session_log(), int(kv.get("n", "80"))))
        return
    if cmd == "status":
        st = read_state()
        alive = pid_alive(st.get("pid"))
        # Trust the pid, not the state file: a daemon killed mid-run leaves
        # `status: running` behind, and an agent that believes it waits forever.
        print(json.dumps({
            "state": st,
            "alive": alive,
            "socket": SOCK.exists(),
            "usable": alive and SOCK.exists(),
        }, indent=1))
        return
    kv, positional = parse_args(rest)
    if cmd == "ss" and positional:
        kv["name"] = positional[0]
    if cmd == "textscale":
        set_text_scale(*positional[:1] or ["1"])
        cmd, kv = "settle", {}
    if cmd == "press" and positional:
        kv["name"] = positional[0]
    if cmd == "resize" and positional:
        kv |= parse_size(positional[0])
    resp = client(cmd, kv)
    if "error" in resp:
        sys.exit(f"error: {resp['error']}")
    result = resp.get("result", resp)
    if cmd == "dump":
        print_dump(result)
    else:
        print(json.dumps(result, indent=1) if isinstance(result, (dict, list)) else result)


if __name__ == "__main__":
    main(sys.argv[1:])
