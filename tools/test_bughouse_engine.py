#!/usr/bin/env python3
"""Prove the bundled bughouse engine (Hivemind 3) can actually run on this platform.

Two questions, deliberately separated because only one of them can be answered
on a developer machine or on a CI runner that already has everything:

  deps  -- Static. For every platform's executable that is present, read its
           own headers and require that it needs nothing but the operating
           system: a Linux build links only glibc, and no symbol newer than
           the version the app promises to run on (HivemindInstall.minGlibc);
           a Windows build imports only DLLs every Windows 10/11 has; a macOS
           build links only /usr/lib and /System. A hosted runner cannot
           pretend to be a clean or an old machine -- every image has the
           Visual C++ runtime and a new glibc -- but it can read what a
           binary asks for. Pure Python, so it audits any platform's build on
           any host.

  run   -- Live. Extract this host's engine exactly the way the app does
           (manifest size and SHA-256), start it, and require the whole
           conversation the app has with it: `uciok`, the backend it says it
           runs on, `readyok`, and a two-board search for team A + B that
           reports lines and answers a joint `bestmove (move,pass)`.

    python3 tools/test_bughouse_engine.py            # both, host platform
    python3 tools/test_bughouse_engine.py deps       # static audit only
    python3 tools/test_bughouse_engine.py deps --all # every fetched platform
    python3 tools/test_bughouse_engine.py run        # live launch only

Standard library only, and it reads assets/bughouse/ rather than a build, so
it can run before or without a Flutter build.
"""

from __future__ import annotations

import argparse
import gzip
import hashlib
import json
import os
import re
import struct
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path
from typing import NoReturn

REPO_ROOT = Path(__file__).resolve().parent.parent
ASSETS = REPO_ROOT / "assets" / "bughouse"

sys.path.insert(0, str(REPO_ROOT / "tools"))
from fetch_assets import (  # noqa: E402
    BUGHOUSE_TARGETS as TARGETS,
    bughouse_host_target as host_target,
    manifest_key,
)

# Present on a clean Windows 10/11. The Universal CRT (api-ms-win-crt-*) is
# part of the OS since Windows 10; the MSVC C++ runtime (MSVCP140 etc.),
# MinGW's own DLLs (libstdc++-6, libgcc_s_seh-1, libwinpthread-1) and a
# separate onnxruntime.dll are emphatically not, which is the whole point of
# this check.
WINDOWS_SYSTEM_DLLS = {
    "advapi32.dll", "bcrypt.dll", "cfgmgr32.dll", "combase.dll", "crypt32.dll",
    "dbghelp.dll", "dxgi.dll", "gdi32.dll", "kernel32.dll", "kernelbase.dll",
    "ntdll.dll", "ole32.dll", "oleaut32.dll", "powrprof.dll", "psapi.dll",
    "rpcrt4.dll", "setupapi.dll", "shell32.dll", "shlwapi.dll", "user32.dll",
    "userenv.dll", "version.dll", "winmm.dll", "ws2_32.dll",
}

# What glibc itself is made of. A Linux build that needs anything else
# (libstdc++, libgomp, libonnxruntime) does not start on a machine without it.
GLIBC_LIBRARIES = {
    "ld-linux-x86-64.so.2", "libc.so.6", "libdl.so.2", "libm.so.6",
    "libpthread.so.0", "librt.so.1",
}

# The oldest glibc the app says its Linux build runs on:
# HivemindInstall.minGlibc in lib/engines/hivemind_install.dart.
MIN_GLIBC = (2, 28)

# What each target's binary must be built for, so a mixed-up asset (the
# Intel Mac binary in the Apple Silicon slot) fails here, not on a user's Mac.
ELF_X86_64 = 62
PE_AMD64 = 0x8664
MACHO_CPU = {0x01000007: "x86_64", 0x0100000C: "arm64"}
TARGET_ARCH = {
    "bughouse-linux": "x86_64",
    "bughouse-windows": "x86_64",
    "bughouse-macos-arm64": "arm64",
    "bughouse-macos-x86_64": "x86_64",
}


class Failure(Exception):
    pass


def fail(message: str) -> NoReturn:
    raise Failure(message)


# ------------------------------------------------------------------ binaries

def _pe_sections(data: bytes) -> tuple[int, list[tuple[int, int, int]]]:
    """(offset of the data directories, [(vaddr, size, raw offset)])."""
    if data[:2] != b"MZ":
        fail("not a PE file")
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if data[pe:pe + 4] != b"PE\0\0":
        fail("not a PE file")
    nsec = struct.unpack_from("<H", data, pe + 6)[0]
    opt = pe + 24
    magic = struct.unpack_from("<H", data, opt)[0]
    dirs = opt + (112 if magic == 0x20B else 96)
    sections = []
    sec_off = opt + struct.unpack_from("<H", data, pe + 20)[0]
    for i in range(nsec):
        o = sec_off + 40 * i
        vsize, vaddr, rsize, raddr = struct.unpack_from("<IIII", data, o + 8)
        sections.append((vaddr, max(vsize, rsize), raddr))
    return dirs, sections


def _pe_names(data: bytes, directory: int, entry_size: int, name_at: int) -> list[str]:
    dirs, sections = _pe_sections(data)
    rva = struct.unpack_from("<I", data, dirs + 8 * directory)[0]
    if rva == 0:
        return []

    def offset(rva: int) -> int:
        for vaddr, size, raddr in sections:
            if vaddr <= rva < vaddr + size:
                return raddr + (rva - vaddr)
        fail(f"unmapped RVA {rva:#x}")

    names, entry = [], offset(rva)
    while True:
        chunk = data[entry:entry + entry_size]
        if len(chunk) < entry_size or chunk == b"\0" * entry_size:
            break
        name_rva = struct.unpack_from("<I", chunk, name_at)[0]
        if name_rva == 0:
            break
        at = offset(name_rva)
        names.append(data[at:data.index(b"\0", at)].decode())
        entry += entry_size
    return names


def pe_imports(data: bytes) -> list[str]:
    """DLL names in a PE file's import directory."""
    return _pe_names(data, directory=1, entry_size=20, name_at=12)


def pe_delay_imports(data: bytes) -> list[str]:
    """DLL names in a PE file's delay-load import directory."""
    return _pe_names(data, directory=13, entry_size=32, name_at=4)


def pe_machine(data: bytes) -> int:
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    return struct.unpack_from("<H", data, pe + 4)[0]


def elf_dependencies(data: bytes) -> tuple[int, str | None, list[str]]:
    """(e_machine, PT_INTERP path or None, DT_NEEDED names) of a 64-bit ELF."""
    if data[:4] != b"\x7fELF":
        fail("not an ELF file")
    if data[4] != 2 or data[5] != 1:
        fail("not a 64-bit little-endian ELF file")
    machine = struct.unpack_from("<H", data, 18)[0]
    phoff = struct.unpack_from("<Q", data, 32)[0]
    phentsize, phnum = struct.unpack_from("<HH", data, 54)
    interp, dynamic, loads = None, None, []
    for i in range(phnum):
        p_type, _flags, p_offset, p_vaddr, _paddr, p_filesz = struct.unpack_from(
            "<IIQQQQ", data, phoff + i * phentsize)
        if p_type == 3:  # PT_INTERP
            interp = data[p_offset:p_offset + p_filesz].rstrip(b"\0").decode()
        elif p_type == 2:  # PT_DYNAMIC
            dynamic = (p_offset, p_filesz)
        elif p_type == 1:  # PT_LOAD
            loads.append((p_vaddr, p_filesz, p_offset))
    needed: list[int] = []
    strtab = None
    if dynamic is not None:
        offset, size = dynamic
        for at in range(offset, offset + size, 16):
            tag, value = struct.unpack_from("<qQ", data, at)
            if tag == 0:
                break
            if tag == 1:  # DT_NEEDED
                needed.append(value)
            elif tag == 5:  # DT_STRTAB
                strtab = value
    names = []
    for index in needed:
        file_at = None
        if strtab is not None:
            for vaddr, size, offset in loads:
                if vaddr <= strtab < vaddr + size:
                    file_at = offset + (strtab - vaddr) + index
        names.append(
            data[file_at:data.index(b"\0", file_at)].decode() if file_at is not None
            else f"<library #{index}>"
        )
    return machine, interp, names


MACHO_DYLIB_COMMANDS = {
    0x0C: "LC_LOAD_DYLIB",
    0x20: "LC_LAZY_LOAD_DYLIB",
    0x80000018: "LC_LOAD_WEAK_DYLIB",
    0x8000001F: "LC_REEXPORT_DYLIB",
    0x80000023: "LC_LOAD_UPWARD_DYLIB",
}


def macho_slices(data: bytes) -> list[tuple[str, list[str]]]:
    """[(architecture, linked dylib paths)] for a thin or universal Mach-O."""
    magic = struct.unpack_from(">I", data, 0)[0]
    if magic in (0xCAFEBABE, 0xCAFEBABF):
        count = struct.unpack_from(">I", data, 4)[0]
        wide = magic == 0xCAFEBABF
        slices = []
        for i in range(count):
            if wide:
                _cpu, _sub, offset, size, _align, _res = struct.unpack_from(">IIQQII", data, 8 + 32 * i)
            else:
                _cpu, _sub, offset, size, _align = struct.unpack_from(">IIIII", data, 8 + 20 * i)
            slices += macho_slices(data[offset:offset + size])
        return slices
    if struct.unpack_from("<I", data, 0)[0] != 0xFEEDFACF:
        fail("not a 64-bit Mach-O file")
    cpu, _sub, _filetype, ncmds, _sizeofcmds = struct.unpack_from("<iiIII", data, 4)
    arch = MACHO_CPU.get(cpu & 0xFFFFFFFF, f"cpu {cpu:#x}")
    dylibs, at = [], 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, at)
        if cmd in MACHO_DYLIB_COMMANDS:
            name_offset = struct.unpack_from("<I", data, at + 8)[0]
            start = at + name_offset
            dylibs.append(data[start:data.index(b"\0", start)].decode())
        at += cmdsize
    return [(arch, dylibs)]


# --------------------------------------------------------------------- deps

def newest_glibc(data: bytes) -> tuple[int, ...] | None:
    """The newest `GLIBC_x.y` symbol version the binary asks its loader for."""
    found = {
        tuple(int(part) for part in version.split(b"."))
        for version in re.findall(rb"(?<=\x00)GLIBC_(\d+(?:\.\d+)+)(?=\x00)", data)
    }
    return max(found) if found else None


def audit_binary(name: str, data: bytes) -> list[str]:
    """Check one platform's engine needs only the OS. Returns notes."""
    want = TARGET_ARCH[name]
    if name == "bughouse-windows":
        if pe_machine(data) != PE_AMD64:
            fail(f"not an x86-64 Windows binary (machine {pe_machine(data):#x})")
        dlls = pe_imports(data) + pe_delay_imports(data)
        for dll in dlls:
            low = dll.lower()
            if low.startswith("api-ms-win-") or low in WINDOWS_SYSTEM_DLLS:
                continue
            fail(
                f"imports {dll}, which is not part of Windows. A machine without "
                "it sees the engine start and never answer."
            )
        return ["imports only Windows' own DLLs: " + ", ".join(sorted(dlls, key=str.lower))]

    if name.startswith("bughouse-macos"):
        slices = macho_slices(data)
        archs = [arch for arch, _ in slices]
        if want not in archs:
            other = next((t for t, a in TARGET_ARCH.items()
                          if t.startswith("bughouse-macos") and a in archs), None)
            if other:
                return [f"skipped: {TARGETS[name]['dest']} holds the {other} build"]
            fail(f"has no {want} code (has {', '.join(archs)})")
        notes = []
        for arch, dylibs in slices:
            for dylib in dylibs:
                if not dylib.startswith(("/usr/lib/", "/System/Library/")):
                    fail(f"{arch} slice links {dylib}, which is not part of macOS")
            notes.append(f"{arch}: links only " + ", ".join(dylibs))
        return notes

    machine, _interp, needed = elf_dependencies(data)
    if machine != ELF_X86_64:
        fail(f"not an x86-64 Linux binary (e_machine {machine})")
    foreign = [lib for lib in needed if lib not in GLIBC_LIBRARIES]
    if foreign:
        fail(f"needs shared libraries that are not glibc: {', '.join(foreign)}")
    newest = newest_glibc(data)
    if newest is not None and newest > MIN_GLIBC:
        fail(
            f"needs glibc {'.'.join(map(str, newest))}; the app promises "
            f"{'.'.join(map(str, MIN_GLIBC))} (HivemindInstall.minGlibc)"
        )
    if not needed:
        return ["static: no loader, no shared libraries"]
    return [
        "links only glibc: " + ", ".join(sorted(needed)),
        "newest glibc symbol: "
        + ("none" if newest is None else ".".join(map(str, newest)))
        + f" (the app promises {'.'.join(map(str, MIN_GLIBC))})",
    ]


def audit_target(name: str) -> list[str]:
    gz = REPO_ROOT / TARGETS[name]["dest"]
    if not gz.exists():
        return [f"skipped: {gz.relative_to(REPO_ROOT)} not fetched"]
    return audit_binary(name, gzip.decompress(gz.read_bytes()))


def cmd_deps(args) -> int:
    """Without --all the host's platform is asked for, and a binary that is
    not there, or is another architecture's, fails: it was not proven. With
    --all, platforms not fetched are passed over, but at least one must be
    checked."""
    names = sorted(TARGETS) if args.all else [host_target()]
    problems = 0
    checked = 0
    for name in names:
        print(f"[deps] {name}")
        try:
            notes = audit_target(name)
            for note in notes:
                print(f"       {note}")
            if any(n.startswith("skipped") for n in notes):
                if not args.all:
                    raise Failure("the binary for this platform could not be checked")
            else:
                checked += 1
                print("       ok — needs nothing but the operating system")
        except Failure as exc:
            print(f"  FAIL {name}: {exc}", file=sys.stderr)
            problems += 1
    if not problems and not checked:
        print("  FAIL: no platform's binary was fetched to check", file=sys.stderr)
        problems += 1
    return 1 if problems else 0


# ---------------------------------------------------------------------- run

def install_like_the_app(target: Path) -> Path:
    """Extract the host engine the way HivemindInstall does.

    Same file, same name, same size and SHA-256 check against manifest.json,
    so a manifest that does not describe what actually ships fails here
    rather than on a user's machine.
    """
    dest = TARGETS[host_target()]["dest"]
    manifest = json.loads((ASSETS / "manifest.json").read_text())
    target.mkdir(parents=True, exist_ok=True)

    gz = REPO_ROOT / dest
    if not gz.exists():
        fail(f"{dest} is missing — run: python3 tools/fetch_assets.py --only bughouse")
    engine = target / manifest_key(dest)
    payload = gzip.decompress(gz.read_bytes())
    record = manifest.get(engine.name)
    if not isinstance(record, dict):
        fail(f"manifest.json does not describe {engine.name}")
    if record.get("bytes") != len(payload):
        fail(
            f"{engine.name} is {len(payload)} bytes, manifest.json says {record.get('bytes')}. "
            "The app deletes and re-extracts on every launch when these differ."
        )
    actual_hash = hashlib.sha256(payload).hexdigest()
    if record.get("sha256") != actual_hash:
        fail(f"{engine.name} SHA-256 is {actual_hash}, manifest.json says {record.get('sha256')}")
    tmp = engine.with_name(engine.name + ".part")
    tmp.write_bytes(payload)
    tmp.replace(engine)
    if os.name != "nt":
        engine.chmod(0o755)
    return engine


START_FEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR[] w KQkq - 0 1"
START_DUAL_FEN = f"{START_FEN}|{START_FEN}"


def joint(text: str) -> tuple[str, str] | None:
    """`(e2e4,pass)` as its two halves, or None when it is not a joint move."""
    match = re.fullmatch(r"\(([^,()\s]+),([^,()\s]+)\)", text)
    return (match[1], match[2]) if match else None


def cmd_run(args) -> int:
    # `--install-to` leaves the extraction behind so a later step can drive the
    # same file through the app's own Dart client, which is the only thing
    # that proves the *app* works on this platform rather than the engine.
    with tempfile.TemporaryDirectory() as td:
        work = Path(args.install_to).resolve() if args.install_to else Path(td) / "bughouse"
        try:
            engine = install_like_the_app(work)
        except Failure as exc:
            print(f"  FAIL {exc}", file=sys.stderr)
            return 1
        print(f"[run]  {engine.name} in {work}")

        started = time.time()
        proc = subprocess.Popen(
            [str(engine)],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, bufsize=1, cwd=work,
        )

        lines: list[str] = []
        errors: list[str] = []

        def pump(stream, sink):
            for line in stream:
                sink.append(line.rstrip())

        threading.Thread(target=pump, args=(proc.stdout, lines), daemon=True).start()
        threading.Thread(target=pump, args=(proc.stderr, errors), daemon=True).start()

        def send(text: str) -> None:
            assert proc.stdin is not None
            proc.stdin.write(text + "\n")
            proc.stdin.flush()

        def tail() -> str:
            shown = [l for l in lines if not l.startswith("option ")][-8:] + errors[-4:]
            return ("\n  " + "\n  ".join(shown)) if shown else "\n  the engine printed nothing at all"

        def wait_for(token: str, seconds: float, what: str, start: int = 0) -> str:
            deadline = time.time() + seconds
            while time.time() < deadline:
                hit = next((l for l in lines[start:] if l.startswith(token)), None)
                if hit is not None:
                    return hit
                if proc.poll() is not None:
                    time.sleep(0.2)  # let the readers drain what it printed
                    fail(f"engine exited ({proc.returncode}) before {what}" + tail())
                time.sleep(0.05)
            fail(f"no {what} within {seconds:.0f}s" + tail())

        try:
            send("uci")
            wait_for("uciok", args.timeout, "uciok")
            print(f"       uciok after {time.time() - started:.1f}s")
            banner = next((l for l in lines if l.startswith("id name")), "")
            if "hivemind" not in banner.lower():
                fail(f"not Hivemind: {banner or 'no id name'}")
            if not any(l.startswith("option name Team ") for l in lines):
                fail("the engine does not offer the Team option: not a Hivemind 3 build")
            backend = next((l for l in lines if l.startswith("info string backend ")), None)
            if backend is None:
                fail("the engine never said what it runs its network on" + tail())
            print(f"       {backend}")

            # The app's own conversation: the team, level clocks, readiness
            # (which comes once the network has loaded), then both boards.
            send("setoption name Team value white")
            send("setoption name TimeLeadMs value 0")
            send("isready")
            wait_for("readyok", args.timeout, "readyok")
            start = len(lines)
            send("position fen " + START_DUAL_FEN)
            send(f"go nodes {args.nodes}")
            best = wait_for("bestmove", args.search_timeout, "bestmove", start)
            print(f"       {best}")
            words = best.split()
            answer = joint(words[1]) if len(words) > 1 else None
            if answer is None:
                fail(f"bestmove is not a joint answer: {best}")
            if answer[1] != "pass" or answer[0] == "pass":
                fail(f"team A + B should move on board A and pass on B: {best}")
            reports = [l for l in lines[start:] if l.startswith("info depth") and " pv " in l]
            if not reports:
                fail("the search reported no line, so the app would show nothing" + tail())
            last = reports[-1].split()
            nodes = int(last[last.index("nodes") + 1]) if "nodes" in last[:-1] else 0
            if nodes <= 1:
                fail(f"the search reported {nodes} nodes, so nothing was evaluated")
            first = last[last.index("pv") + 1]
            if joint(first) is None:
                fail(f"the line does not start with a joint move: {reports[-1]}")
            print(f"       {reports[-1][:110]}")
        except Failure as exc:
            print(f"  FAIL {exc}", file=sys.stderr)
            return 1
        finally:
            try:
                send("quit")
                proc.wait(timeout=10)
            except (OSError, ValueError, subprocess.TimeoutExpired):
                proc.kill()
                proc.wait()

    print("\nThe bughouse engine loads its network and searches both boards on this platform.")
    if args.install_to:
        print(f"HIVEMIND_BIN={engine}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    sub = ap.add_subparsers(dest="command")

    deps = sub.add_parser("deps", help="static dependency audit")
    deps.add_argument("--all", action="store_true",
                      help="audit every platform whose binary is fetched")
    deps.set_defaults(func=cmd_deps)

    run = sub.add_parser("run", help="extract and drive the host engine")
    run.add_argument("--timeout", type=float, default=120.0)
    run.add_argument("--search-timeout", type=float, default=120.0)
    run.add_argument("--nodes", type=int, default=400)
    run.add_argument("--install-to", metavar="DIR",
                     help="extract into DIR and keep it, instead of a temp dir")
    run.set_defaults(func=cmd_run)

    args = ap.parse_args()
    if args.command:
        return args.func(args)

    rc = cmd_deps(ap.parse_args(["deps"]))
    if rc:
        return rc
    print()
    return cmd_run(ap.parse_args(["run"]))


if __name__ == "__main__":
    raise SystemExit(main())
