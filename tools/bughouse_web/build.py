#!/usr/bin/env python3
"""Rebuild the committed browser Hivemind from its pinned release and the adapters here.

Run through scripts/ci.sh with --. Deployment only runs prepare_assets.py.
"""

import argparse
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
# Hivemind 3.0.3, the release tag v3.0.3.
REVISION = "7a4dbdb8623881abf144d078cd2459b5ca898aaa"
TAG = "v3.0.3"
REPOSITORY = "https://github.com/aminwoo/hivemind.git"
EMSCRIPTEN = "4.0.15"
# What the build reads from the engine's tree, and what the source archive carries.
EXPORTED = ["engine/src", "engine/CMakeLists.txt", "engine/LICENSE", "LICENSE"]
# The adapters and build files whose hashes build.json records.
ADAPTERS = ["CMakeLists.txt", "bridge.cc", "engine_web.cc"]
JOBS = "2"


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="Existing clean checkout of the engine at the pinned revision")
    parser.add_argument("--emsdk", type=Path, default=Path(os.environ.get(
        "EMSDK", str(Path.home() / ".local/share/chess-prep/emsdk"))))
    args = parser.parse_args()
    source = args.source or ROOT / "build/bughouse-web-source"
    if not source.exists():
        source.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["git", "clone", "--no-checkout", "--filter=blob:none", REPOSITORY, str(source)], check=True)
        subprocess.run(["git", "-C", str(source), "checkout", "--detach", REVISION], check=True)
    # The build reads git objects of the pinned commit, never the checkout's
    # files, so a checkout at any revision with that commit will do.
    actual = subprocess.check_output(["git", "-C", str(source), "rev-parse", f"{REVISION}^{{commit}}"], text=True).strip()
    if actual != REVISION:
        raise SystemExit(f"{source} does not hold Hivemind {TAG} ({REVISION}).")
    emcmake = args.emsdk / "upstream/emscripten/emcmake"
    if not emcmake.is_file():
        raise SystemExit(f"Install and activate Emscripten SDK {EMSCRIPTEN}, or set --emsdk/EMSDK.")
    compiler = subprocess.check_output([str(emcmake.parent / "emcc"), "--version"], text=True).splitlines()[0]
    if f" {EMSCRIPTEN} " not in compiler:
        raise SystemExit(f"This browser build pins Emscripten {EMSCRIPTEN}; found {compiler}")
    patches = sorted((HERE / "patches").glob("*.patch"))
    tree = subprocess.check_output(["git", "-C", str(source), "archive", "--format=tar", REVISION, *EXPORTED])
    # The pinned revision plus any patches (patches/*.patch, in name order),
    # exported beside the checkout so the checkout itself is never edited.
    patched = ROOT / "build/bughouse-web-patched"
    shutil.rmtree(patched, ignore_errors=True)
    patched.mkdir(parents=True)
    with tarfile.open(fileobj=io.BytesIO(tree)) as files:
        files.extractall(patched, filter="tar")
    for patch in patches:
        subprocess.run(["patch", "-p1", "--batch", "--forward", "-i", str(patch)], cwd=patched, check=True)
    build = ROOT / "build/bughouse-wasm"
    subprocess.run([str(emcmake), "cmake", "-S", str(HERE), "-B", str(build),
                    f"-DHIVEMIND_SOURCE={patched.resolve()}", "-DCMAKE_BUILD_TYPE=Release"], check=True)
    subprocess.run(["cmake", "--build", str(build), "--parallel", JOBS], check=True)
    public = ROOT / "python/twic-position-finder/frontend/public/bughouse-engine"
    public.mkdir(parents=True, exist_ok=True)
    hashes = {}
    for name in ["hivemind.mjs", "hivemind.wasm"]:
        shutil.copyfile(build / name, public / name)
        hashes[name] = digest((public / name).read_bytes())
    sources = {name: digest((HERE / name).read_bytes()) for name in ADAPTERS}
    sources.update({f"patches/{p.name}": digest(p.read_bytes()) for p in patches})
    # Ship the corresponding source beside the WebAssembly: the exact upstream
    # files at the pinned revision, the adapters and the build instructions.
    # Downloading the running engine's source must not depend on GitHub.
    archive = io.BytesIO(subprocess.check_output([
        "git", "-C", str(source), "archive", "--format=tar", "--prefix=hivemind/", REVISION, *EXPORTED]))
    with tarfile.open(fileobj=archive, mode="a") as bundle:
        def add(name: str, data: bytes):
            entry = tarfile.TarInfo(name)
            entry.size = len(data)
            entry.mode = 0o644
            bundle.addfile(entry, io.BytesIO(data))
        for name in sorted(sources):
            add("browser/" + name, (HERE / name).read_bytes())
        for name in ["HIVEMIND_LICENSE.txt", "FAIRY_STOCKFISH_LICENSE.txt"]:
            add("browser/" + name, (HERE / name).read_bytes())
        add("browser/LICENSE", (ROOT / "LICENSE").read_bytes())
        add("README.txt", (
            f"Hivemind {TAG} ({REVISION}) for the browser\n{REPOSITORY}\n\n"
            f"hivemind/ is the engine's own source at that revision: engine/src, its CMakeLists.txt\n"
            "and licences. browser/ holds the adapters that replace its native ONNX Runtime backend\n"
            "and its stdin loop, and their CMakeLists.txt.\n\n"
            f"Install and activate Emscripten {EMSCRIPTEN}. From this extracted directory, apply\n"
            "browser/patches/*.patch to hivemind/ in name order if there are any\n"
            "(cd hivemind && patch -p1 -i ../browser/patches/NAME), then:\n"
            "emcmake cmake -S browser -B build -DHIVEMIND_SOURCE=\"$PWD/hivemind\" -DCMAKE_BUILD_TYPE=Release\n"
            f"cmake --build build --parallel {JOBS}\n\n"
            "Outputs: build/hivemind.mjs and build/hivemind.wasm.\n"
            "Hivemind is MIT-licensed; its bundled Fairy-Stockfish is GPL-3.0 (browser/*_LICENSE.txt).\n"
            "The browser adapters are part of Chess Auto Prep, under AGPL-3.0 (browser/LICENSE).\n"
        ).encode())
    name = "hivemind-source.tar.gz"
    (public / name).write_bytes(gzip.compress(archive.getvalue(), mtime=0))
    hashes[name] = digest((public / name).read_bytes())
    (public / "build.json").write_text(json.dumps({
        "source": REPOSITORY, "tag": TAG, "revision": REVISION, "emscripten": EMSCRIPTEN,
        "sha256": hashes, "bridge_sha256": sources}, indent=2) + "\n")
    print(f"Rebuilt the browser Hivemind from {TAG} ({REVISION})")


if __name__ == "__main__":
    main()
